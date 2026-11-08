import ArgumentParser
import Foundation
import PerchCore

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

// MARK: - Interactive Mode (REPL)

private final class QuestionCoordinator: @unchecked Sendable {
  weak var session: InteractiveSession?

  func ask(question: String, options: [String], isMultiSelect: Bool) async throws -> String {
    guard let session, session.isInteractive else {
      let chosen =
        options.first(where: { $0.lowercased().contains("(recommended)") })
        ?? (options.first ?? "")
      return chosen
    }
    return try await session.openQuestionScreen(
      question: question,
      options: options,
      isMultiSelect: isMultiSelect
    )
  }
}

struct InteractiveCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "interactive",
    abstract: "Start interactive agent conversation in terminal."
  )

  @OptionGroup var common: CommonOptions

  func run() async throws {
    setlocale(LC_ALL, "")

    let workspaceURL = URL(fileURLWithPath: common.workspace)
      .standardizedFileURL.resolvingSymlinksInPath()
    let isInteractive = TerminalWindow.isTTY
    let settings = AgentSettings.load(workspaceURL: workspaceURL)

    let isTracing = common.tracing || (settings.enableTracing == true)
    let isDebugLog = common.tracing || (settings.enableDebugLog == true)
    let showTokens = common.tokens || (settings.showTokenUsage == true)
    let useSandboxedBash = settings.enableSandboxedBash != false
    let activeModel = common.model ?? settings.defaultModel ?? "mock-local"
    let activeReasoning = common.reasoning ?? settings.reasoningTier ?? "standard"

    let debugLogger = DebugLogger(workspaceURL: workspaceURL, isEnabled: isDebugLog)
    let skillRegistry = SkillRegistry(workspaceURL: workspaceURL)
    let questionCoordinator = QuestionCoordinator()
    let context: ToolContext
    do {
      context = try ToolContext(
        workspaceURL: workspaceURL,
        useSandboxedBash: useSandboxedBash,
        debugLogger: debugLogger,
        skillRegistry: skillRegistry,
        questionHandler: { question, options, isMulti in
          try await questionCoordinator.ask(
            question: question,
            options: options,
            isMultiSelect: isMulti
          )
        }
      )
    } catch {
      PerchTheme.printError("Failed to initialize workspace: \(error)")
      return
    }

    let session = InteractiveSession(
      context: context,
      model: activeModel,
      reasoning: activeReasoning,
      tracing: isTracing,
      debugLog: isDebugLog,
      tokens: showTokens,
      contextWindow: 128_000,
      isInteractive: isInteractive,
      settings: settings,
      language: settings.language
    )
    questionCoordinator.session = session

    let client = ModelRegistry.shared.createClient(
      named: activeModel,
      traceHandler: session.traceLogger.makeTraceHandler()
    )
    session.currentContextWindow = client.contextWindow

    // Populate dynamic model autocomplete items
    let modelItems = ModelRegistry.shared.availableModelSummaries.map { summary in
      PerchCommandItem(
        name: "/model \(summary.id)",
        description: "\(summary.name) (\(summary.contextWindow.formatTokenCount) ctx)",
        insertText: "/model \(summary.id)"
      )
    }
    session.commandMenu.addCommands(modelItems)

    // Load MCP configurations & interactive workspace trust verification
    var mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
    if isInteractive && !mcpResolution.untrustedWorkspaceConfigs.isEmpty {
      var didTrustAny = false
      for pending in mcpResolution.untrustedWorkspaceConfigs {
        let serverSummaries = pending.servers.map { (name, cfg) in
          let argsStr = cfg.args.joined(separator: " ")
          return "\(name): \(cfg.command)\(argsStr.isEmpty ? "" : " " + argsStr)"
        }.joined(separator: ", ")
        print(
          "  ⚠️  Workspace MCP config detected: \(pending.configFileURL.path)".yellow
        )
        print("     Servers: [\(serverSummaries)]".dim)
        print("     Trust and load this workspace MCP config? [y/N]: ".yellow, terminator: "")
        fflush(stdout)
        if let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          answer == "y" || answer == "yes"
        {
          try? MCPTrustStore.trust(config: pending, workspaceURL: workspaceURL)
          didTrustAny = true
        }
      }
      if didTrustAny {
        mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      }
    }

    let mcpManager = MCPManager()
    let mcpTools = await mcpManager.startServers(
      servers: mcpResolution.trustedServers,
      debugLogger: session.debugLogger
    )
    var mcpStatuses = await mcpManager.serverStatuses

    // Load AGENTS.md, Skills, and Settings language preference
    let agentsLoader = AgentsContextLoader(workspaceURL: workspaceURL)
    let agentsContext = agentsLoader.loadContext()

    let basePrompts = InteractiveSession.buildBaseSystemPrompts(
      agentsContext: agentsContext,
      skillRegistry: skillRegistry,
      mcpTools: mcpTools
    )

    var systemPrompts: [String] = basePrompts
    if let langPrompt = settings.languageInstruction {
      systemPrompts.append(langPrompt)
    }
    let combinedSystemPrompt = systemPrompts.isEmpty ? nil : systemPrompts.joined(separator: "\n\n")

    let skillItems = skillRegistry.skillIndices.map { index in
      PerchCommandItem(
        name: "/skill \(index.name)",
        description: index.description,
        insertText: "/skill \(index.name)"
      )
    }
    session.commandMenu.addCommands(skillItems)

    let mcpMenuItems = mcpStatuses.map { status in
      let cmdSummary = ([status.config.command] + status.config.args).joined(separator: " ")
      return PerchCommandItem(
        name: "/mcp \(status.serverName)",
        description: "Inspect MCP server '\(status.serverName)' (\(cmdSummary))",
        insertText: "/mcp \(status.serverName)"
      )
    }
    session.commandMenu.addCommands(mcpMenuItems)

    // 初始化 @ 檔案附加自動補完清單
    session.refreshFileAttachments()

    let registry = ToolRegistry.createDefault(
      additionalTools: ToolRegistry.defaultInteractiveTools + mcpTools)
    let initialLoop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      debugLogger: session.debugLogger,
      systemPrompt: combinedSystemPrompt
    )
    let runner = AgentRunner(client: client, registry: registry, loop: initialLoop)

    var didResumeAtStartup = false
    if common.resume || common.sessionId != nil {
      let targetId: String?
      if let sid = common.sessionId, !sid.isEmpty {
        targetId = sid
      } else {
        targetId = session.sessionDatabase.latestSession(workspacePath: workspaceURL.path)?.id
      }

      if let sId = targetId,
        let (record, loadedMessages) = session.sessionDatabase.loadSession(id: sId)
      {
        await SlashCommandDispatcher.restoreSession(
          record: record,
          loadedMessages: loadedMessages,
          session: session,
          runner: runner,
          basePrompts: basePrompts
        )
        didResumeAtStartup = true
      } else {
        let isEn = (settings.language?.lowercased().hasPrefix("en") == true)
        print(
          isEn
            ? "  ⚠ No session found to resume.".yellow
            : "  ⚠ 找不到可恢復的 Session。".yellow
        )
      }
    }

    if !didResumeAtStartup {
      InteractiveSession.printWelcomeBanner(
        workspacePath: context.workspaceURL.path,
        sandboxName: context.sandboxProvider.name,
        agentsContext: agentsContext,
        skillCount: skillRegistry.skillIndices.count,
        mcpStatuses: mcpStatuses,
        untrustedWorkspaceCount: mcpResolution.untrustedWorkspaceConfigs.count,
        language: settings.language,
        padForInteractive: isInteractive,
        promptState: &session.promptState
      )
    }

    let rawMode = TerminalRawMode()
    if isInteractive {
      rawMode.enable()
    }
    defer {
      if isInteractive {
        rawMode.disable()
      }
    }

    if isInteractive && !didResumeAtStartup {
      session.renderPrompt()
    }

    let onTickHandler: (@Sendable (String) -> Void)? =
      isInteractive
      ? { @Sendable [weak session] tickStr in
        session?.updateExecutionStatus(tickStr)
      } : nil

    let spinner = TerminalSpinner(
      message: "Thinking...",
      onTick: onTickHandler
    )

    @Sendable func executeTurn(
      prompt: String,
      displayPrompt: String? = nil,
      attachments: [Attachment] = [],
      isReadOnly: Bool = false
    ) {
      var readOnlyMode = isReadOnly
      var turnPrompt = prompt
      if turnPrompt.hasPrefix("/ask ") {
        readOnlyMode = true
        turnPrompt = String(turnPrompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      } else if turnPrompt.contains("\n使用者提示：\n/ask ") {
        readOnlyMode = true
        turnPrompt = turnPrompt.replacingOccurrences(
          of: "\n使用者提示：\n/ask ", with: "\n使用者提示：\n")
      } else if turnPrompt == "/ask" {
        session.printSubmittedPrompt(displayPrompt ?? prompt, attachments: attachments)
        session.printAbovePrompt(
          "  Usage: /ask <question> - Ask a question about the workspace without modifying any files (read-only mode)."
        )
        return
      }

      session.printSubmittedPrompt(displayPrompt ?? prompt, attachments: attachments)

      session.isExecuting = true
      let isTodoPlanning = prompt.contains("【TODO PLANNING")
      let initialStatus: String
      if isTodoPlanning {
        initialStatus = "Planning task..."
      } else if readOnlyMode {
        initialStatus = "Reading workspace (/ask)..."
      } else {
        initialStatus = "Thinking..."
      }
      session.executionStatus = initialStatus
      session.renderPrompt()
      spinner.start(message: initialStatus)

      let activeReadOnlyMode = readOnlyMode
      let activePrompt = turnPrompt
      runner.currentTurnTask = Task {
        do {
          _ = try await runner.loop.runTurn(
            prompt: activePrompt, isReadOnly: activeReadOnlyMode,
            attachments: attachments
          ) { event in
            switch event {
            case .modelThinkingStarted:
              let msg = activeReadOnlyMode ? "Reading workspace (/ask)..." : "Thinking..."
              spinner.updateMessage(msg)

            case .modelThinkingFinished:
              break

            case .usageRecorded(let usage):
              session.currentContextTokens = usage.totalTokens
              session.cumulativeTokens = session.cumulativeTokens + usage
              if session.isTokensEnabled {
                if session.pendingAssistantMessage {
                  // 純文字回覆（step 結束）：token 緊接在訊息下方立即顯示
                  session.pendingAssistantMessage = false
                  let cols = TerminalWindow.size().cols
                  session.printAbovePrompt(
                    PerchTheme.tokenAndCompletionString(usage, completionMs: nil, maxCols: cols))
                } else {
                  // 工具調用後的 token：暫存，等待最後一個 toolCallFinished 與 ✔ completed 合併
                  session.pendingTokenUsage = usage
                }
              }

            case .toolCallStarted(let name, let summary):
              spinner.updateMessage("Running \(name)...")
              let s = PerchTheme.toolInvocationString(name: name, argumentSummary: summary)
              session.printAbovePrompt(s)

            case .toolCallFinished(
              let name, let success, let output, let durationMs, let isFullRead):
              let statusLine =
                success
                ? PerchTheme.successString(elapsedMs: durationMs)
                : PerchTheme.errorString("Blocked or failed")

              session.recordToolOutput(name: name, fullOutput: output, durationMs: durationMs)

              // 若此前有暫存的 token 使用量（非 assistant 訊息後的即時 token），
              // 將 token 與 completed 耗時合併成單一行輸出
              if session.isTokensEnabled, let pending = session.pendingTokenUsage {
                session.pendingTokenUsage = nil
                let cols = TerminalWindow.size().cols
                session.printAbovePrompt(
                  PerchTheme.tokenAndCompletionString(
                    pending, completionMs: success ? durationMs : nil, maxCols: cols))
              }

              if (name == "read" || name == "view_file") && isFullRead && success {
                let lineCount = output.components(separatedBy: "\n").count
                let summaryNotice = "  [Read complete file (\(lineCount) lines)]".dim
                let toolBlock = summaryNotice + "\n" + statusLine
                session.printAbovePrompt(toolBlock)
              } else {
                let displayOutput = name == "edit" ? PerchTheme.formatEditOutput(output) : output
                let displayedOutput = TextTruncator.truncateForDisplay(displayOutput, maxLines: 10)

                let toolBlock: String
                if !displayedOutput.isEmpty {
                  toolBlock = displayedOutput + "\n" + statusLine
                } else {
                  toolBlock = statusLine
                }
                session.printAbovePrompt(toolBlock)
              }
              spinner.updateMessage("Thinking...")

            case .assistantMessagePendingTokens:
              session.pendingAssistantMessage = true

            case .assistantMessage(let message):
              spinner.stop()
              session.executionStatus = nil
              let rendered = MarkdownRenderer.render(message)
              session.printAbovePrompt("\n" + rendered)

            case .modelRetry(let attempt, let maxRetries, let reason):
              session.traceLogger.logRetry(
                model: session.currentModelName,
                attempt: attempt,
                maxRetries: maxRetries,
                reason: reason
              )
              spinner.updateMessage("\(reason), retrying (\(attempt)/\(maxRetries))...")

            case .taskCompleted:
              if session.settings.enableTaskCompletionSound == true {
                SoundPlayer.play()
              }
            }
          }
        } catch {
          spinner.stop()
          session.isExecuting = false
          session.executionStatus = nil
          // 使用者主動中斷（ESC / Ctrl+C）：key handler 已印出「Task interrupted by user」，
          // 此處不得再顯示「網路連線異常：cancelled」等重複錯誤。
          let isUserCancellation =
            error is CancellationError
            || (error as? URLError)?.code == .cancelled
          if !isUserCancellation {
            let friendly = FriendlyErrorFormatter.format(error)
            session.printAbovePrompt(PerchTheme.errorString(friendly))
          }
        }

        let currentMessages = await runner.loop.messages
        session.autoSaveSession(messages: currentMessages)

        runner.currentTurnTask = nil
        spinner.stop()
        session.isExecuting = false
        session.executionStatus = nil
        session.renderPrompt()

        if let queued = session.popQueuedPrompt() {
          let trimmed = queued.trimmingCharacters(in: .whitespacesAndNewlines)
          if trimmed.hasPrefix("!!") {
            let cmd = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cmd.isEmpty {
              _ = try? await runner.registry.execute(
                toolName: "bash",
                arguments: ["command": cmd],
                context: session.context
              )
            }
          } else if trimmed.hasPrefix("!") {
            let cmd = String(trimmed.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cmd.isEmpty {
              do {
                let res = try await runner.registry.execute(
                  toolName: "bash",
                  arguments: ["command": cmd],
                  context: session.context
                )
                session.addPendingBashOutput(
                  command: cmd,
                  output: res.output,
                  exitCode: res.success ? 0 : 1
                )
              } catch {
                session.addPendingBashOutput(
                  command: cmd,
                  output: error.localizedDescription,
                  exitCode: 1
                )
              }
            }
          } else {
            let finalPrompt = session.buildPromptWithAttachments(queued)
            let displayPrompt = session.buildPromptWithAttachments(queued, forDisplay: true)
            let turnAttachments = session.attachedAttachments
            session.clearAttachedFiles()
            session.clearPendingBashOutputs()
            executeTurn(
              prompt: finalPrompt, displayPrompt: displayPrompt, attachments: turnAttachments)
          }
        }
      }
    }

    if isInteractive {
      let (keyStream, keyContinuation) = AsyncStream<TerminalKey>.makeStream()
      let readerThread = Thread {
        let reader = TerminalKeyReader()
        while true {
          let key = reader.readKey()
          keyContinuation.yield(key)
          if key == .ctrlD { break }
        }
      }
      readerThread.name = "perch.input.reader"
      readerThread.start()

      replLoop: for await key in keyStream {
        // MARK: - Settings TUI 互動操作處理
        if let screen = session.settingsScreen {
          let action = screen.handleKey(key)
          switch action {
          case .continueRunning:
            session.renderSettingsScreen()
          case .saveAndExit(let newSettings):
            session.settings = newSettings
            session.clearSettingsScreen()
            session.settingsScreen = nil
            do {
              let savedURL = try session.settings.save(workspaceURL: session.context.workspaceURL)
              let isEn = (newSettings.language?.lowercased().hasPrefix("en") == true)
              let msg =
                isEn
                ? "  ✔ Settings saved to \(savedURL.lastPathComponent)"
                : "  ✔ 設定已儲存至 \(savedURL.lastPathComponent)"
              session.printAbovePrompt(msg.green)
            } catch {
              session.printAbovePrompt("  ✖ 儲存設定失敗：\(error.localizedDescription)".red)
            }
            if let tracing = session.settings.enableTracing {
              session.isTracingEnabled = tracing
              session.isDebugLogEnabled = tracing
            }
            if let tokens = session.settings.showTokenUsage { session.isTokensEnabled = tokens }

            // 立即更新語言環境 (CommandMenu、runner 系統提示詞、語言偏好)
            await session.updateLanguage(
              newSettings.language, runner: runner, basePrompts: basePrompts)

            session.renderPrompt()
          case .discardAndExit:
            session.clearSettingsScreen()
            session.settingsScreen = nil
            let isEn = (session.language?.lowercased().hasPrefix("en") == true)
            let msg = isEn ? "  [Changes discarded, settings not saved]" : "  [已捨棄變更，未儲存設定]"
            session.printAbovePrompt(msg.dim)
            session.renderPrompt()
          }
          continue
        }

        // MARK: - Session Select TUI 互動操作處理
        if let screen = session.sessionSelectScreen {
          let action = screen.handleKey(key)
          switch action {
          case .continueRunning:
            session.renderSessionSelectScreen()
          case .resumeSession(let targetId):
            session.closeSessionSelectScreen()
            if let (record, loadedMessages) = session.sessionDatabase.loadSession(id: targetId) {
              await SlashCommandDispatcher.restoreSession(
                record: record,
                loadedMessages: loadedMessages,
                session: session,
                runner: runner,
                basePrompts: basePrompts
              )
            }
          case .dismiss:
            session.closeSessionSelectScreen()
          }
          continue
        }

        // MARK: - Todo List TUI 互動操作處理
        if let screen = session.todoListScreen {
          let action = screen.handleKey(key)
          switch action {
          case .continueRunning:
            session.renderTodoListScreen()
          case .printPrompt(let name, let prompt):
            session.clearTodoListScreen()
            let isEn = (session.language?.lowercased().hasPrefix("en") == true)
            let header =
              isEn
              ? "── Prompt for [\(name)] ──"
              : "── 待辦任務 [\(name)] 完整提示詞 ──"
            session.printAbovePrompt("\(header)\n\(prompt)".white)
            session.renderTodoListScreen()
          case .runTask(let name, let prompt):
            session.closeTodoListScreen()
            // 開啟全新 Session 執行任務（同 /new 般清空舊歷程並重設 Session）
            await runner.loop.resetConversation()
            session.resetSessionState()
            let isEn = (session.language?.lowercased().hasPrefix("en") == true)
            session.printAbovePrompt(
              isEn
                ? "  [✔ Started fresh session for Todo task: \(name)]".green
                : "  [✔ 已開啟全新 Session 執行 Todo 任務：\(name)]".green
            )
            executeTurn(prompt: prompt, displayPrompt: "/todo run \(name)", isReadOnly: false)
          case .dismiss:
            session.closeTodoListScreen()
          }
          continue
        }

        // MARK: - Question TUI 互動操作處理
        if let screen = session.questionScreen {
          let action = screen.handleKey(key)
          switch action {
          case .continueRunning:
            session.renderQuestionScreen()
          case .answered(let answer):
            session.closeQuestionScreen(answer: answer)
          case .dismiss:
            session.closeQuestionScreen()
          }
          continue
        }

        switch key {
        case .char(let ch):
          session.textInput.insertCharacter(ch)
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
            if session.commandMenu.activeTrigger == .file {
              session.refreshFileAttachments()
            }
          }
          session.renderPrompt()

        case .paste(let text):
          if let imagePaths = DroppedMediaDetector.extractImagePaths(
            from: text, workspaceURL: session.context.workspaceURL),
            !imagePaths.isEmpty
          {
            for path in imagePaths {
              session.attachDroppedImage(path)
            }
            session.renderPrompt()
          } else {
            session.textInput.insertText(text)
            if !session.isExecuting {
              session.commandMenu.update(
                query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
              if session.commandMenu.activeTrigger == .file {
                session.refreshFileAttachments()
              }
            }
            session.renderPrompt()
          }

        case .newline:
          session.textInput.insertNewline()
          session.renderPrompt()

        case .backspace:
          if session.textInput.isEmpty, !session.attachedAttachments.isEmpty {
            session.removeLastMediaAttachment()
            session.renderPrompt()
          } else {
            session.textInput.deleteBackward()
            if !session.isExecuting {
              session.commandMenu.update(
                query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
            }
            session.renderPrompt()
          }

        case .tab:
          if !session.isExecuting, session.commandMenu.isVisible,
            let selected = session.commandMenu.selectedCommand
          {
            let (newLine, newCol) = session.commandMenu.applyCompletion(
              selected: selected,
              currentLine: session.textInput.currentLine,
              cursorCol: session.textInput.cursorCol
            )
            session.textInput.replaceCurrentLine(newLine, cursorOffset: newCol)
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
            session.renderPrompt()
          }

        case .up:
          if !session.isExecuting, session.commandMenu.isVisible {
            session.commandMenu.selectPrevious()
            session.renderPrompt()
          } else if session.textInput.cursorLine == 0 {
            if let prevCommand = session.historyPrevious(currentDraft: session.textInput.fullText) {
              session.textInput.setLine(prevCommand)
              session.renderPrompt()
            }
          } else {
            session.textInput.moveCursorUp()
            session.renderPrompt()
          }

        case .down:
          if !session.isExecuting, session.commandMenu.isVisible {
            session.commandMenu.selectNext()
            session.renderPrompt()
          } else if session.textInput.cursorLine == session.textInput.lineCount - 1 {
            if let nextCommand = session.historyNext() {
              session.textInput.setLine(nextCommand)
              session.renderPrompt()
            }
          } else {
            session.textInput.moveCursorDown()
            session.renderPrompt()
          }

        case .left:
          session.textInput.moveCursorLeft()
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
          }
          session.renderPrompt()

        case .right:
          session.textInput.moveCursorRight()
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
          }
          session.renderPrompt()

        case .home:
          session.textInput.moveCursorHome()
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
          }
          session.renderPrompt()

        case .end:
          session.textInput.moveCursorEnd()
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
          }
          session.renderPrompt()

        case .escape:
          if session.commandMenu.isVisible {
            session.commandMenu.hide()
            session.renderPrompt()
          } else if session.isExecuting {
            runner.cancel()
            spinner.stop()
            session.isExecuting = false
            session.executionStatus = nil
            session.printAbovePrompt("✖ Task interrupted by user".red)
          } else if session.textInput.isEmpty, !session.attachedAttachments.isEmpty {
            session.clearAttachedFiles()
            session.renderPrompt()
          }

        case .ctrlC:
          if session.isExecuting {
            runner.cancel()
            spinner.stop()
            session.isExecuting = false
            session.executionStatus = nil
            session.printAbovePrompt("✖ Task interrupted by user".red)
          } else if !session.textInput.isEmpty {
            session.textInput.clear()
            session.commandMenu.hide()
            session.renderPrompt()
          } else {
            session.clearPrompt()
            break replLoop
          }

        case .ctrlD:
          if !session.isExecuting && session.textInput.isEmpty {
            session.clearPrompt()
            break replLoop
          }

        case .ctrlU:
          session.textInput.deleteCurrentLine()
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
          }
          session.renderPrompt()

        case .ctrlW:
          session.textInput.deleteWordBackward()
          if !session.isExecuting {
            session.commandMenu.update(
              query: session.textInput.currentLine, cursorCol: session.textInput.cursorCol)
          }
          session.renderPrompt()

        case .ctrlA:
          session.textInput.moveCursorHome()
          session.renderPrompt()

        case .ctrlE:
          session.textInput.moveCursorEnd()
          session.renderPrompt()

        case .ctrlP:
          if !session.isExecuting {
            await session.cycleNextModel(runner: runner)
          }

        case .ctrlO:
          if !session.attachedAttachments.isEmpty {
            session.toggleMediaExpansion()
          } else {
            session.toggleLastOutputExpansion()
          }

        case .enter:
          if session.textInput.currentLine.hasSuffix("\\") {
            session.textInput.deleteBackward()
            session.textInput.insertNewline()
            session.renderPrompt()
            continue
          }

          var submitted = session.textInput.fullText.trimmingCharacters(
            in: .whitespacesAndNewlines)
          if submitted.isEmpty, !session.attachedAttachments.isEmpty {
            submitted = "請分析或描述此附加圖片"
          } else if submitted.isEmpty, !session.pendingBashOutputs.isEmpty {
            submitted = "請分析上述指令執行結果"
          }
          guard !submitted.isEmpty else { continue }

          if session.isExecuting {
            session.recordInput(submitted)
            session.queuedPrompt = submitted
            session.textInput.clear()
            session.printAbovePrompt("  [Queued next prompt: \(submitted)]".dim.cyan)
            continue
          }

          if session.commandMenu.isVisible, let selected = session.commandMenu.selectedCommand {
            if submitted == "/" || submitted == "/model" || submitted == "/tracing"
              || submitted == "/tokens" || submitted == "/reasoning"
              || submitted == "/settings"
              || submitted.hasPrefix("/model ")
            {
              submitted = selected.insertText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
          }

          session.recordInput(submitted)
          session.textInput.clear()
          session.commandMenu.hide()

          // 處理 @ 檔案附加：掃描整段輸入文字中所有的 @路徑 標記，
          // 將對應檔案加入附加清單（按 Tab 補完路徑後，連同文字一起送出即可）
          let atPaths = session.extractAttachedFilePaths(from: submitted)
          var newlyAttached: [String] = []
          for relPath in atPaths {
            if !session.attachedFiles.contains(relPath)
              && !session.attachedAttachments.contains(where: { $0.relativePath == relPath })
            {
              session.attachFile(relPath)
              newlyAttached.append(relPath)
            }
          }
          if !newlyAttached.isEmpty {
            session.printAbovePrompt(
              "  [附加檔案：\(newlyAttached.joined(separator: ", "))]".cyan)
            session.renderPrompt()
          }

          let dispatchResult = await SlashCommandDispatcher.dispatch(
            submitted,
            session: session,
            runner: runner,
            workspaceURL: workspaceURL,
            skillRegistry: skillRegistry,
            agentsContext: agentsContext,
            basePrompts: basePrompts,
            mcpManager: mcpManager,
            mcpResolution: &mcpResolution,
            mcpStatuses: &mcpStatuses
          )
          switch dispatchResult {
          case .handled:
            continue
          case .exit:
            break replLoop
          case .notCommand:
            break
          case .executePrompt(let prompt, let displayPrompt, let isReadOnly):
            session.clearAttachedFiles()
            session.clearPendingBashOutputs()
            executeTurn(
              prompt: prompt, displayPrompt: displayPrompt, attachments: [], isReadOnly: isReadOnly)
            continue
          }

          // 檢查模型視覺能力：若有圖片附件但模型不支援視覺，提示圖片被略過
          let hasImageAttachments = !session.attachedAttachments.filter { $0.isImage }.isEmpty
          if hasImageAttachments, !runner.client.capabilities.supportsVision {
            let imageNames = session.attachedAttachments
              .filter { $0.isImage }
              .map { $0.relativePath }
              .joined(separator: ", ")
            session.printAbovePrompt(
              "  ⚠ 目前模型「\(session.currentModelName)」不支援視覺能力，圖片附件將被略過：\(imageNames)".yellow)
          }

          let finalPrompt = session.buildPromptWithAttachments(submitted)
          let displayPrompt = session.buildPromptWithAttachments(submitted, forDisplay: true)
          let turnAttachments = session.attachedAttachments
          session.clearAttachedFiles()
          session.clearPendingBashOutputs()
          executeTurn(
            prompt: finalPrompt, displayPrompt: displayPrompt, attachments: turnAttachments)

        case .unknown:
          break
        }
      }
    } else {
      while let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) {
        guard !line.isEmpty else { continue }
        if line == "exit" || line == "quit" { break }
        if line.hasPrefix("!!") {
          let command = String(line.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
          guard !command.isEmpty else { continue }
          _ = try? await runner.registry.execute(
            toolName: "bash",
            arguments: ["command": command],
            context: session.context
          )
          continue
        }
        if line.hasPrefix("!") {
          let command = String(line.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
          guard !command.isEmpty else { continue }
          do {
            let res = try await runner.registry.execute(
              toolName: "bash",
              arguments: ["command": command],
              context: session.context
            )
            session.addPendingBashOutput(
              command: command,
              output: res.output,
              exitCode: res.success ? 0 : 1
            )
          } catch {
            session.addPendingBashOutput(
              command: command,
              output: error.localizedDescription,
              exitCode: 1
            )
          }
          continue
        }
        if line == "/mcp" || line == "/mcp list" || line == "/mcps" {
          let mcpList = MCPManager.formatMCPStatusList(
            statuses: mcpStatuses,
            untrustedWorkspaceConfigs: mcpResolution.untrustedWorkspaceConfigs
          )
          session.printAbovePrompt(TextTruncator.truncateForDisplay(mcpList, maxLines: 10))
          continue
        }
        if line == "/settings" || line.hasPrefix("/settings ") {
          let settingsURL = AgentSettings.settingsFileURL(
            workspaceURL: session.context.workspaceURL)
          if line == "/settings" {
            let menuText = SettingsMenuFormatter.formatMenu(
              settings: session.settings,
              filePath: settingsURL.path
            )
            session.printAbovePrompt(TextTruncator.truncateForDisplay(menuText, maxLines: 10))
          } else {
            let arg = String(line.dropFirst(10)).trimmingCharacters(
              in: .whitespacesAndNewlines)
            let result = SettingsMenuFormatter.handleInput(arg, settings: &session.settings)
            if case .updated(let key, let displayValue) = result {
              _ = try? session.settings.save(workspaceURL: session.context.workspaceURL)
              if let displayValue {
                print("Updated \(key) = \(displayValue)")
              } else {
                print("Unset \(key)")
              }
            }
          }
          continue
        }
        if line.hasPrefix("/todo") {
          let dispatchResult = await SlashCommandDispatcher.dispatch(
            line,
            session: session,
            runner: runner,
            workspaceURL: workspaceURL,
            skillRegistry: skillRegistry,
            agentsContext: agentsContext,
            basePrompts: basePrompts,
            mcpManager: mcpManager,
            mcpResolution: &mcpResolution,
            mcpStatuses: &mcpStatuses
          )
          switch dispatchResult {
          case .handled:
            continue
          case .exit:
            break
          case .notCommand:
            break
          case .executePrompt(let prompt, let displayPrompt, let isReadOnly):
            session.clearPendingBashOutputs()
            executeTurn(
              prompt: prompt, displayPrompt: displayPrompt, attachments: [], isReadOnly: isReadOnly)
            await runner.currentTurnTask?.value
            continue
          }
        }
        let finalPrompt = session.buildPromptWithAttachments(line)
        let displayPrompt = session.buildPromptWithAttachments(line, forDisplay: true)
        session.clearPendingBashOutputs()
        executeTurn(prompt: finalPrompt, displayPrompt: displayPrompt)
        await runner.currentTurnTask?.value
      }
    }
    await mcpManager.shutdownAll()
  }
}
