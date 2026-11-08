import Foundation
import PerchCore

/// 互動式 REPL 中單次指令派發的處理結果。
enum SlashCommandResult: Equatable, Sendable {
  /// 已作為內建指令（或 `!` / `!!` 快捷指令）處理完畢，繼續下一輪輸入
  case handled
  /// 使用者輸入 `exit` / `quit` 結束 REPL
  case exit
  /// 非內建斜線或快捷指令，應交由 AgentLoop 作為對話提示詞執行
  case notCommand
  /// 執行指定提示詞的對話輪次（例如 /todo 或 /todo run）
  case executePrompt(prompt: String, displayPrompt: String, isReadOnly: Bool = false)
}

/// 負責在互動式 REPL 與非 TTY 管線模式中解析並執行 `/slash` 與 `!` / `!!` 指令。
enum SlashCommandDispatcher {
  private static let todoDateFormatter: DateFormatter = {
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm"
    return df
  }()

  static func dispatch(
    _ submitted: String,
    session: InteractiveSession,
    runner: AgentRunner,
    workspaceURL: URL,
    skillRegistry: SkillRegistry,
    agentsContext: String?,
    basePrompts: [String],
    mcpManager: MCPManager,
    mcpResolution: inout MCPConfigurationResolution,
    mcpStatuses: inout [MCPServerStatus]
  ) async -> SlashCommandResult {
    // MARK: - ! 與 !! Bash 快捷指令
    // ! 會將執行結果放入 context 帶到下一輪對話
    // !! 則是單純執行指令，不帶入對話
    if submitted.hasPrefix("!!") {
      let command = String(submitted.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !command.isEmpty else {
        session.printAbovePrompt("  ⚠ 請在 !! 後輸入要執行的 shell 指令".yellow)
        return .handled
      }
      session.printAbovePrompt("  [!! 執行指令（不帶入對話）：\(command)]".dim)
      do {
        let result = try await runner.registry.execute(
          toolName: "bash",
          arguments: ["command": command],
          context: session.context
        )
        if result.success {
          session.printAbovePrompt("  ✔ 結束代碼 0".green)
          if !result.output.isEmpty {
            let truncatedOutput = TextTruncator.truncateForDisplay(result.output, maxLines: 10)
            session.printAbovePrompt(truncatedOutput)
          }
        } else {
          let truncatedError = TextTruncator.truncateForDisplay(result.output, maxLines: 10)
          session.printAbovePrompt("  ⚠ 執行失敗：\(truncatedError)".red)
        }
      } catch {
        let truncatedError = TextTruncator.truncateForDisplay(
          error.localizedDescription, maxLines: 10)
        session.printAbovePrompt("  ⚠ 執行錯誤：\(truncatedError)".red)
      }
      return .handled
    }

    if submitted.hasPrefix("!") {
      let command = String(submitted.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !command.isEmpty else {
        session.printAbovePrompt("  ⚠ 請在 ! 後輸入要執行的 shell 指令".yellow)
        return .handled
      }
      session.printAbovePrompt("  [! 執行指令並帶入對話：\(command)]".dim)
      do {
        let result = try await runner.registry.execute(
          toolName: "bash",
          arguments: ["command": command],
          context: session.context
        )
        if result.success {
          session.printAbovePrompt("  ✔ 結束代碼 0".green)
          if !result.output.isEmpty {
            let truncatedOutput = TextTruncator.truncateForDisplay(result.output, maxLines: 10)
            session.printAbovePrompt(truncatedOutput)
          }
          session.addPendingBashOutput(
            command: command,
            output: result.output,
            exitCode: 0
          )
        } else {
          let truncatedError = TextTruncator.truncateForDisplay(result.output, maxLines: 10)
          session.printAbovePrompt("  ⚠ 執行失敗：\(truncatedError)".red)
          session.addPendingBashOutput(
            command: command,
            output: result.output,
            exitCode: 1
          )
        }
      } catch {
        let truncatedError = TextTruncator.truncateForDisplay(
          error.localizedDescription, maxLines: 10)
        session.printAbovePrompt("  ⚠ 執行錯誤：\(truncatedError)".red)
        session.addPendingBashOutput(
          command: command,
          output: error.localizedDescription,
          exitCode: 1
        )
      }
      return .handled
    }

    if submitted == "exit" || submitted == "quit" || submitted == "/exit" || submitted == "/quit" {
      session.clearPrompt()
      return .exit
    }

    if submitted == "/detach" {
      if !session.attachedAttachments.isEmpty || !session.attachedFiles.isEmpty {
        session.clearAttachedFiles()
        session.printAbovePrompt("  [已清除所有附加檔案與媒體]".dim)
        session.renderPrompt()
      } else {
        session.printAbovePrompt("  目前無任何附加檔案。".dim)
      }
      return .handled
    }

    if submitted == "/clear" || submitted == "clear" {
      print("\u{001B}[2J\u{001B}[H", terminator: "")
      // 重設渲染狀態，避免清除畫面後 renderPrompt 根據舊的 previousHeight 錯誤移動游標
      session.promptState = PromptRenderState()
      InteractiveSession.printWelcomeBanner(
        workspacePath: session.context.workspaceURL.path,
        sandboxName: session.context.sandboxProvider.name,
        agentsContext: agentsContext,
        skillCount: skillRegistry.skillIndices.count,
        mcpStatuses: mcpStatuses,
        untrustedWorkspaceCount: mcpResolution.untrustedWorkspaceConfigs.count,
        language: session.settings.language,
        padForInteractive: session.isInteractive,
        promptState: &session.promptState
      )
      session.renderPrompt()
      return .handled
    }

    if submitted == "/new" {
      print("\u{001B}[2J\u{001B}[H", terminator: "")
      // 重設渲染狀態，避免清除畫面後 renderPrompt 根據舊的 previousHeight 錯誤移動游標
      session.promptState = PromptRenderState()
      await runner.loop.resetConversation()
      session.resetSessionState()
      InteractiveSession.printWelcomeBanner(
        workspacePath: session.context.workspaceURL.path,
        sandboxName: session.context.sandboxProvider.name,
        agentsContext: agentsContext,
        skillCount: skillRegistry.skillIndices.count,
        mcpStatuses: mcpStatuses,
        untrustedWorkspaceCount: mcpResolution.untrustedWorkspaceConfigs.count,
        language: session.settings.language,
        padForInteractive: session.isInteractive,
        promptState: &session.promptState
      )
      session.renderPrompt()
      session.printAbovePrompt("  [✔ 已開啟全新對話，對話歷史已重置]".green)
      return .handled
    }

    if submitted == "/resume" || submitted == "/resume " || submitted.hasPrefix("/resume ") {
      let arg = submitted.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
      if arg.isEmpty {
        session.openSessionSelectScreen()
        return .handled
      }

      let targetId: String?
      if arg == "latest" {
        targetId =
          session.sessionDatabase.latestSession(
            workspacePath: session.context.workspaceURL.path
          )?.id
        if targetId == nil {
          let isEn = (session.language?.lowercased().hasPrefix("en") == true)
          session.printAbovePrompt(
            isEn
              ? "  ⚠ No previous sessions found in this workspace.".yellow
              : "  ⚠ 此工作區尚無任何歷史 Session。".yellow
          )
          session.renderPrompt()
          return .handled
        }
      } else {
        targetId = arg
      }

      guard let sId = targetId,
        let (record, loadedMessages) = session.sessionDatabase.loadSession(id: sId)
      else {
        let isEn = (session.language?.lowercased().hasPrefix("en") == true)
        session.printAbovePrompt(
          isEn
            ? "  ⚠ Session not found: \(arg)".yellow
            : "  ⚠ 找不到指定的 Session：\(arg)".yellow
        )
        session.renderPrompt()
        return .handled
      }

      await restoreSession(
        record: record,
        loadedMessages: loadedMessages,
        session: session,
        runner: runner,
        basePrompts: basePrompts
      )
      return .handled
    }

    if submitted == "/settings" {
      session.openSettingsScreen()
      return .handled
    }

    if submitted.hasPrefix("/settings ") {
      let arg = String(submitted.dropFirst(10)).trimmingCharacters(in: .whitespacesAndNewlines)
      let result = SettingsMenuFormatter.handleInput(arg, settings: &session.settings)
      switch result {
      case .updated(let key, let displayValue):
        do {
          let savedURL = try session.settings.save(workspaceURL: session.context.workspaceURL)
          if let displayValue {
            session.printAbovePrompt(
              "  ✔ 已更新 \(key) = \(displayValue) (已存入 \(savedURL.lastPathComponent))".green)
          } else {
            session.printAbovePrompt(
              "  ✔ 已清除 \(key) 設定 (已存入 \(savedURL.lastPathComponent))".green)
          }
        } catch {
          session.printAbovePrompt("  ✖ 儲存設定失敗：\(error.localizedDescription)".red)
        }
        if let tracing = session.settings.enableTracing {
          session.isTracingEnabled = tracing
          session.isDebugLogEnabled = tracing
        }
        if let tokens = session.settings.showTokenUsage { session.isTokensEnabled = tokens }
        await session.updateLanguage(
          session.settings.language, runner: runner, basePrompts: basePrompts)

      case .promptValue:
        session.openSettingsScreen()

      case .exit:
        session.printAbovePrompt("  [目前不在設定選單中]".dim)

      case .invalid(let message):
        session.printAbovePrompt("  ⚠ \(message)".yellow)
      }
      session.renderPrompt()
      return .handled
    }

    if submitted.hasPrefix("/model ") {
      let newModel = String(submitted.dropFirst(7)).trimmingCharacters(in: .whitespaces)
      if !newModel.isEmpty {
        session.currentModelName = newModel
        let newClient = ModelRegistry.shared.createClient(
          named: newModel,
          traceHandler: session.traceLogger.makeTraceHandler()
        )
        runner.client = newClient
        session.currentContextWindow = newClient.contextWindow
        await runner.loop.updateClient(newClient)
        session.renderPrompt()
        return .handled
      }
    }

    if submitted.hasPrefix("/reasoning ") || submitted.hasPrefix("/tier ") {
      let prefixLen = submitted.hasPrefix("/reasoning ") ? 11 : 6
      let newTier = String(submitted.dropFirst(prefixLen)).trimmingCharacters(in: .whitespaces)
      if !newTier.isEmpty {
        session.reasoningTier = newTier
        session.renderPrompt()
        return .handled
      }
    }

    if submitted == "/tracing on" || submitted == "/trace on" {
      session.isTracingEnabled = true
      session.isDebugLogEnabled = true
      session.renderPrompt()
      return .handled
    }

    if submitted == "/tracing off" || submitted == "/trace off" {
      session.isTracingEnabled = false
      session.isDebugLogEnabled = false
      session.renderPrompt()
      return .handled
    }

    if submitted == "/tokens on" || submitted == "/usage on" {
      session.isTokensEnabled = true
      session.renderPrompt()
      return .handled
    }

    if submitted == "/tokens off" || submitted == "/usage off" {
      session.isTokensEnabled = false
      session.renderPrompt()
      return .handled
    }

    if submitted == "/skills" || submitted == "/skills list" {
      session.printAbovePrompt(SkillRegistry.formatSkillsList(skillRegistry.skillIndices))
      return .handled
    }

    if submitted.hasPrefix("/skill ") {
      let skillName = String(submitted.dropFirst(7)).trimmingCharacters(in: .whitespaces)
      if let match = skillRegistry.loadSkill(named: skillName) {
        let scope = match.isProjectScope ? "project" : "global"
        let skillText =
          "── Skill: \(match.name) [\(scope)] ──\n"
          + MarkdownRenderer.render(match.content)
        session.printAbovePrompt(skillText)
      } else {
        session.printAbovePrompt(
          "  Skill '\(skillName)' not found. Use /skills to view loaded skills.".red)
      }
      return .handled
    }

    if submitted == "/mcp" || submitted == "/mcp list" || submitted == "/mcps" {
      let mcpList = MCPManager.formatMCPStatusList(
        statuses: mcpStatuses,
        untrustedWorkspaceConfigs: mcpResolution.untrustedWorkspaceConfigs
      )
      session.printAbovePrompt(mcpList)
      return .handled
    }

    if submitted == "/mcp reload" {
      mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      let reloadedTools = await mcpManager.startServers(
        servers: mcpResolution.trustedServers,
        debugLogger: session.debugLogger
      )
      mcpStatuses = await mcpManager.serverStatuses
      let newRegistry = ToolRegistry.createDefault(
        additionalTools: ToolRegistry.defaultInteractiveTools + reloadedTools)
      runner.registry = newRegistry
      await runner.loop.updateRegistry(newRegistry)

      var dynamicMCPItems: [PerchCommandItem] = []
      for st in mcpStatuses {
        let cmdSummary = ([st.config.command] + st.config.args).joined(separator: " ")
        dynamicMCPItems.append(
          PerchCommandItem(
            name: "/mcp \(st.serverName)",
            description: "Inspect MCP server '\(st.serverName)' (\(cmdSummary))",
            insertText: "/mcp \(st.serverName)"
          ))
      }
      session.commandMenu.addCommands(dynamicMCPItems)

      let connectedCount = mcpStatuses.filter(\.isConnected).count
      session.printAbovePrompt(
        "  ✔ Reloaded MCP configuration (\(connectedCount)/\(mcpStatuses.count) server(s) connected, \(reloadedTools.count) tool(s))."
          .green)
      return .handled
    }

    if submitted == "/mcp trust" {
      mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      if mcpResolution.untrustedWorkspaceConfigs.isEmpty {
        session.printAbovePrompt("  No pending untrusted workspace MCP configurations found.".dim)
        return .handled
      }
      for pending in mcpResolution.untrustedWorkspaceConfigs {
        try? MCPTrustStore.trust(config: pending, workspaceURL: workspaceURL)
      }
      mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      let reloadedTools = await mcpManager.startServers(
        servers: mcpResolution.trustedServers,
        debugLogger: session.debugLogger
      )
      mcpStatuses = await mcpManager.serverStatuses
      let newRegistry = ToolRegistry.createDefault(
        additionalTools: ToolRegistry.defaultInteractiveTools + reloadedTools)
      runner.registry = newRegistry
      await runner.loop.updateRegistry(newRegistry)

      let connectedCount = mcpStatuses.filter(\.isConnected).count
      session.printAbovePrompt(
        "  ✔ Trusted workspace MCP configuration and loaded \(connectedCount) server(s) (\(reloadedTools.count) tool(s))."
          .green)
      return .handled
    }

    if submitted.hasPrefix("/mcp ") {
      var targetServer = String(submitted.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      if targetServer.lowercased().hasPrefix("info ") {
        targetServer = String(targetServer.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      }
      if let detail = MCPManager.formatServerDetail(named: targetServer, statuses: mcpStatuses) {
        let truncatedDetail = TextTruncator.truncateForDisplay(detail, maxLines: 10)
        session.printAbovePrompt(truncatedDetail)
      } else {
        session.printAbovePrompt(
          "  MCP server '\(targetServer)' not found. Use /mcp to view loaded servers.".red)
      }
      return .handled
    }

    if submitted == "/tokens" || submitted == "/usage" {
      let usageText = """
          Token Tracking: \(session.isTokensEnabled ? "ON".bold.green : "OFF".bold.red)
          Cumulative Session Usage:
            Input Tokens:      \(session.cumulativeTokens.promptTokens)
            Cached Tokens:     \(session.cumulativeTokens.cachedTokens) (\(String(format: "%.1f", session.cumulativeTokens.cacheHitRate))% hit rate)
            Output Tokens:     \(session.cumulativeTokens.completionTokens)
            Total Tokens:      \(session.cumulativeTokens.totalTokens)
          Use '/tokens on' or '/tokens off' to toggle turn summaries.
        """
      session.printAbovePrompt(usageText)
      return .handled
    }

    if submitted == "/tracing clear" || submitted == "/trace clear" {
      do {
        try session.traceLogger.clearAllLogs()
        try session.debugLogger.clearAllLogs()
        session.printAbovePrompt(
          "✔ 已清除所有追蹤與除錯日誌（\(session.traceLogger.relativeLatestLogPath) / \(session.debugLogger.relativeLatestLogPath)）"
            .green)
      } catch {
        session.printAbovePrompt("✖ 清除日誌失敗：\(error.localizedDescription)".red)
      }
      return .handled
    }

    if submitted == "/tracing" || submitted == "/trace" {
      let tracingStatus = session.isTracingEnabled ? "ON".bold.green : "OFF".bold.red
      let debugStatus = session.isDebugLogEnabled ? "ON".bold.green : "OFF".bold.red
      let traceText = """
          Tracing:        \(tracingStatus)
          Debug Log:      \(debugStatus)
          Trace Log:      \(session.traceLogger.relativeLatestLogPath.bold.cyan)
          Debug Log File: \(session.debugLogger.relativeLatestLogPath.bold.cyan)
          Session Log:    \(session.traceLogger.sessionLogURL.lastPathComponent.dim)
          Logged Events:  \(session.traceLogger.entryCount)
          Use '/tracing on' or '/tracing off' to toggle tracing and debug log.
          Use '/tracing clear' to remove all tracing and debug logs.
          Use '/tracing view' to generate and open a human-readable HTML tracing view.
        """
      session.printAbovePrompt(traceText)
      return .handled
    }

    if submitted == "/tracing view" || submitted == "/trace view" {
      do {
        let renderer = TraceViewRenderer(workspaceURL: session.context.workspaceURL)
        let htmlURL = try renderer.renderHTML()
        session.printAbovePrompt("✔ 已產生追蹤 HTML 檢視：\(htmlURL.path.bold.cyan)".green)
      } catch TraceViewRendererError.logsDirectoryMissing {
        session.printAbovePrompt(
          "✖ 找不到追蹤日誌目錄（\(session.traceLogger.logsDirectoryURL.path)）。請先開啟 tracing 並執行至少一輪對話。"
            .red)
      } catch TraceViewRendererError.traceJSONLNotFound {
        session.printAbovePrompt("✖ 找不到追蹤 JSONL 檔案（latest.jsonl）。".red)
      } catch TraceViewRendererError.htmlRenderingFailed(let msg) {
        session.printAbovePrompt("✖ 產生 HTML 失敗：\(msg)".red)
      } catch {
        session.printAbovePrompt("✖ 產生追蹤 HTML 檢視失敗：\(error.localizedDescription)".red)
      }
      return .handled
    }

    if submitted == "/model" {
      var modelText =
        "  Current Model: \(session.currentModelName) (\(session.currentContextWindow.formatTokenCount) ctx)\n  Available Models:\n"
      for m in ModelRegistry.shared.availableModelSummaries {
        let marker = (m.id == session.currentModelName) ? "● " : "  "
        modelText += "    \(marker)\(m.id) (\(m.name), \(m.contextWindow.formatTokenCount) ctx)\n"
      }
      session.printAbovePrompt(modelText.trimmingCharacters(in: .whitespacesAndNewlines))
      return .handled
    }

    // MARK: - /todo 待辦事項管理與 grill-me 拷問規劃
    if submitted == "/tode" || submitted.hasPrefix("/tode ") || submitted == "/tod"
      || submitted.hasPrefix("/tod ") || submitted == "/todos" || submitted.hasPrefix("/todos ")
    {
      let isEn = (session.language?.lowercased().hasPrefix("en") == true)
      session.printAbovePrompt(
        isEn
          ? "  💡 Did you mean '/todo'? Usage: /todo <task description> or /todo list.".yellow
          : "  💡 你是指「/todo」嗎？使用方式：/todo [要做的事項] 或 /todo list。".yellow
      )
      return .handled
    }

    if submitted == "/todo" || submitted == "/todo " || submitted == "/todo list" {
      if session.isInteractive {
        session.openTodoListScreen()
        return .handled
      }

      let todos = TodoDatabase.shared.listTodos(workspacePath: session.context.workspaceURL.path)
      let isEn = (session.language?.lowercased().hasPrefix("en") == true)
      if todos.isEmpty {
        session.printAbovePrompt(
          isEn
            ? "  No todo tasks found. Use '/todo <task>' to plan a new task with grill-me."
              .dim
            : "  目前尚無待辦任務。使用「/todo [要做的事項]」透過需求拷問規劃新任務。"
              .dim
        )
      } else {
        var text =
          isEn
          ? "── Todo Tasks (\(todos.count)) ──\n"
          : "── 待辦任務清單 (\(todos.count)) ──\n"
        for todo in todos {
          let statusMarker =
            todo.isCompleted
            ? (isEn ? "✔ [Done]".green : "✔ [已完成]".green)
            : (isEn ? "● [Pending]".yellow : "● [待處理]".yellow)
          let dateStr = todoDateFormatter.string(
            from: Date(timeIntervalSince1970: todo.createdAt))
          text += "  \(statusMarker) \(todo.name.bold) (\(dateStr))\n"
          let promptSnippet =
            todo.prompt.count > 60
            ? String(todo.prompt.prefix(57)).replacingOccurrences(of: "\n", with: " ") + "..."
            : todo.prompt.replacingOccurrences(of: "\n", with: " ")
          text += "    \(isEn ? "Prompt" : "提示詞"): \(promptSnippet.dim)\n"
          text += "    \(isEn ? "Run with" : "執行指令"): \("/todo run \(todo.name)".cyan)\n"
        }
        session.printAbovePrompt(text.trimmingCharacters(in: .newlines))
      }
      return .handled
    }

    if submitted.hasPrefix("/todo delete ") || submitted.hasPrefix("/todo remove ") {
      let prefixLen = submitted.hasPrefix("/todo delete ") ? 13 : 13
      let taskName = String(submitted.dropFirst(prefixLen)).trimmingCharacters(
        in: .whitespacesAndNewlines)
      let isEn = (session.language?.lowercased().hasPrefix("en") == true)
      guard !taskName.isEmpty else {
        session.printAbovePrompt(
          isEn ? "  ⚠ Please specify a task name to delete.".yellow : "  ⚠ 請指定要刪除的任務名稱。".yellow)
        return .handled
      }
      let deleted = TodoDatabase.shared.deleteTodo(
        name: taskName, workspacePath: session.context.workspaceURL.path)
      if deleted {
        session.printAbovePrompt(
          isEn
            ? "  ✔ Deleted todo task: \(taskName)".green
            : "  ✔ 已刪除待辦任務：\(taskName)".green)
      } else {
        session.printAbovePrompt(
          isEn
            ? "  ⚠ Todo task not found: \(taskName)".yellow
            : "  ⚠ 找不到待辦任務：\(taskName)".yellow)
      }
      return .handled
    }

    if submitted == "/todo run" || submitted == "/todo run " {
      let isEn = (session.language?.lowercased().hasPrefix("en") == true)
      let todos = TodoDatabase.shared.listTodos(workspacePath: session.context.workspaceURL.path)
      var text =
        isEn
        ? "  ⚠ Please specify a task name to run. Usage: /todo run <task-name>\n"
        : "  ⚠ 請指定要執行的任務名稱。使用方式：/todo run [任務名稱]\n"
      if !todos.isEmpty {
        text += isEn ? "  Available tasks:\n" : "  現有待辦任務：\n"
        for t in todos {
          text += "    - \(t.name)\n"
        }
      }
      session.printAbovePrompt(text.trimmingCharacters(in: .newlines).yellow)
      return .handled
    }

    if submitted.hasPrefix("/todo run ") {
      let taskName = String(submitted.dropFirst(10)).trimmingCharacters(
        in: .whitespacesAndNewlines)
      let isEn = (session.language?.lowercased().hasPrefix("en") == true)
      guard !taskName.isEmpty else {
        session.printAbovePrompt(
          isEn ? "  ⚠ Please specify a task name to run.".yellow : "  ⚠ 請指定要執行的任務名稱。".yellow)
        return .handled
      }

      let todo =
        TodoDatabase.shared.getTodo(
          name: taskName, workspacePath: session.context.workspaceURL.path)
        ?? TodoDatabase.shared.listTodos(workspacePath: session.context.workspaceURL.path).first(
          where: {
            $0.name.lowercased() == taskName.lowercased() || $0.name.contains(taskName)
          })

      guard let matchedTodo = todo else {
        session.printAbovePrompt(
          isEn
            ? "  ⚠ Todo task '\(taskName)' not found. Use '/todo' to view all tasks.".yellow
            : "  ⚠ 找不到名稱為「\(taskName)」的待辦任務。使用 /todo 查看所有任務。".yellow
        )
        return .handled
      }

      // 開啟全新 Session 執行任務（同 /new 般清空舊歷程並重設 Session）
      await runner.loop.resetConversation()
      session.resetSessionState()

      session.printAbovePrompt(
        isEn
          ? "  [✔ Started fresh session for Todo task: \(matchedTodo.name)]".green
          : "  [✔ 已開啟全新 Session 執行 Todo 任務：\(matchedTodo.name)]".green
      )
      return .executePrompt(
        prompt: matchedTodo.prompt, displayPrompt: "/todo run \(matchedTodo.name)",
        isReadOnly: false)
    }

    if submitted.hasPrefix("/todo ") {
      let taskGoal = String(submitted.dropFirst(6)).trimmingCharacters(
        in: .whitespacesAndNewlines)
      let isEn = (session.language?.lowercased().hasPrefix("en") == true)
      guard !taskGoal.isEmpty else {
        session.printAbovePrompt(
          isEn
            ? "  Usage: /todo <task description> - Start grill-me requirement interview to plan a new task."
            : "  使用方式：/todo [要做的事項] - 啟動需求拷問 (grill-me) 流程以規劃新任務。"
        )
        return .handled
      }

      // 檢查目前是否已有先前的對話歷史
      let existingMessages = await runner.loop.messages
      let hasPriorConversation = existingMessages.contains { $0.role != .system }

      var previousSummary: String? = nil
      if hasPriorConversation {
        session.printAbovePrompt(
          isEn
            ? "  [Summarizing previous conversation to start fresh Todo planning...]".dim.cyan
            : "  [正在總結前次對話脈絡以啟動全新 Todo 規劃...]".dim.cyan
        )

        do {
          if let summary = try await runner.loop.summarizeConversation(isEnglish: isEn),
            !summary.isEmpty
          {
            previousSummary = summary
          }
        } catch {
          session.printAbovePrompt(
            isEn
              ? "  ⚠ Unable to summarize previous conversation due to model error, proceeding with task goal."
                .yellow
              : "  ⚠ 總結前次對話時發生異常，將直接以任務目標開啟全新規劃。".yellow
          )
        }

        // 開啟全新對話，清空過往對話歷史以防污染 Todo 拷問流程
        await runner.loop.resetConversation()
        session.resetSessionState()

        session.printAbovePrompt(
          isEn
            ? "  [✔ Previous conversation summarized and fresh Todo planning session started]".green
            : "  [✔ 已總結前次對話並開啟全新 Todo 規劃 Session]".green
        )
      }

      let summarySection: String
      if let previousSummary, !previousSummary.isEmpty {
        summarySection =
          isEn
          ? """


          【PREVIOUS CONVERSATION CONTEXT SUMMARY】
          \(previousSummary)
          """
          : """


          【前次對話背景脈絡摘要】
          \(previousSummary)
          """
      } else {
        summarySection = ""
      }

      let grillPrompt =
        isEn
        ? """
        【TODO PLANNING MODE】
        The user wants to plan the following task:
        "\(taskGoal)"\(summarySection)

        YOUR OBJECTIVE:
        Conduct an interactive requirement & architecture clarification interview to produce a high-quality execution plan.
        NOTE: This is a built-in Perch harness feature. You DO NOT need to read or load any external skill (such as skill://grill-me).

        RULES:
        1. NO FILE MODIFICATIONS: File modification tools (write, edit, bash) are disabled in this mode.
        2. INSPECTING WORKSPACE: You MAY use `read` tool if you need to check existing codebase files to ask informed questions.
        3. ASKING QUESTIONS: You MUST use the `ask_question` tool to present clarification questions with 2~4 structured options.
           - Mark your recommended choice with "(Recommended)".
           - Focus on architecture decisions, scope boundaries, error handling, and implementation steps.
        4. COMPLETING THE PLAN (MANDATORY):
           - Once requirements and design decisions are settled (typically 1~3 question rounds), you MUST call the `save_todo` tool with:
             * `name`: A concise, descriptive task name.
             * `prompt`: A complete, self-contained implementation specification ready for autonomous execution.
           - DO NOT just answer with text without calling `save_todo`. Calling `save_todo` is MANDATORY to save the task.
        5. AFTER SAVING: Briefly summarize the plan and notify the user they can run it anytime with `/todo run <name>`.

        Begin now by reviewing the goal (using `read` if necessary) and calling `ask_question` with your first question and options.
        """
        : """
        【TODO PLANNING MODE】
        使用者希望規劃以下待辦任務：
        「\(taskGoal)」\(summarySection)

        你的目標：
        透過互動問答深入探詢並釐清需求細節、架構設計決策、邊界條件與實作規範，產出高品質的任務規格。
        注意：本流程為 Perch 內建任務規劃機制，完全「不需且不應」讀取或載入任何外部 skill（例如 skill://grill-me）。

        核心規則：
        1. 禁止修改檔案：本模式已自動關閉寫入工具（write、edit、bash 等均不提供）。
        2. 檢視程式碼：若需要了解專案現有架構或檔案結構以提出精準問題，你可以使用 `read` 工具檢視相關檔案。
        3. 提出問題：你「必須」呼叫 `ask_question` 工具將問題與 2~4 個具體選項提供給使用者選擇（推薦選項標記為 (Recommended)）。
        4. 完成規劃並存檔（強制要求）：
           - 當關鍵問題釐清完畢、架構與規範確認後，你「必須」呼叫 `save_todo` 工具：
             * `name`：簡明具體的任務名稱。
             * `prompt`：完整、自足且可直接交付自主執行的實作提示詞（包含涉及檔案、實作步驟與驗收標準）。
           - 嚴禁只以純文字回覆結束對話！呼叫 `save_todo` 是完成本輪規劃的唯一必要方式。
        5. 存入後回覆：簡短總結規劃內容，並告知使用者後續可隨時透過 `/todo run <任務名稱>` 開始執行。

        現在請先分析任務目標（若需要可先 read 相關檔案），並呼叫 `ask_question` 提出第一輪核心問題與具體選項。
        """

      return .executePrompt(
        prompt: grillPrompt, displayPrompt: "/todo \(taskGoal)", isReadOnly: true)
    }

    if submitted == "help" || submitted == "/help" {
      let helpText = localizedHelpText(language: session.language)
      session.printAbovePrompt(helpText)
      return .handled
    }

    return .notCommand
  }

  /// 根據使用者語言設定回傳對應語系的 `/help` 訊息。
  /// 使用 Foundation Bundle 本地化 (`.strings`) 而非硬碼三元運算子。
  static func localizedHelpText(language: String?) -> String {
    let title = LocalizedString.localized("perch.title", language: language)
    let intro = LocalizedString.localized("perch.intro", language: language)
    let commandsHeader = LocalizedString.localized("perch.commands.header", language: language)

    let askDesc = LocalizedString.localized("perch.command.ask", language: language)
    let todoDesc = LocalizedString.localized("perch.command.todo", language: language)
    let todoRunDesc = LocalizedString.localized("perch.command.todoRun", language: language)
    let modelDesc = LocalizedString.localized("perch.command.model", language: language)
    let reasoningDesc = LocalizedString.localized("perch.command.reasoning", language: language)
    let skillsDesc = LocalizedString.localized("perch.command.skills", language: language)
    let skillDesc = LocalizedString.localized("perch.command.skill", language: language)
    let mcpDesc = LocalizedString.localized("perch.command.mcp", language: language)
    let tokensDesc = LocalizedString.localized("perch.command.tokens", language: language)
    let tracingDesc = LocalizedString.localized("perch.command.tracing", language: language)
    let clearDesc = LocalizedString.localized("perch.command.clear", language: language)
    let newDesc = LocalizedString.localized("perch.command.new", language: language)
    let resumeDesc = LocalizedString.localized("perch.command.resume", language: language)
    let settingsDesc = LocalizedString.localized("perch.command.settings", language: language)
    let helpDesc = LocalizedString.localized("perch.command.help", language: language)
    let exitDesc = LocalizedString.localized("perch.command.exit", language: language)

    let shortcutsHeader = LocalizedString.localized("perch.shortcuts.header", language: language)
    let ctrlA = LocalizedString.localized("perch.shortcut.ctrlA", language: language)
    let ctrlE = LocalizedString.localized("perch.shortcut.ctrlE", language: language)
    let ctrlP = LocalizedString.localized("perch.shortcut.ctrlP", language: language)
    let ctrlU = LocalizedString.localized("perch.shortcut.ctrlU", language: language)
    let ctrlO = LocalizedString.localized("perch.shortcut.ctrlO", language: language)
    let ctrlCD = LocalizedString.localized("perch.shortcut.ctrlCD", language: language)
    let ctrlW = LocalizedString.localized("perch.shortcut.ctrlW", language: language)

    let attachmentsHeader = LocalizedString.localized(
      "perch.attachments.header", language: language)
    let atFileDesc = LocalizedString.localized("perch.attachments.atFile", language: language)

    let bangDesc = LocalizedString.localized("perch.command.bang", language: language)
    let doubleBangDesc = LocalizedString.localized("perch.command.doubleBang", language: language)

    return """
        \(title)
          \(intro)
        \(commandsHeader):
          /ask <question>         - \(askDesc)
          /todo [task]            - \(todoDesc)
          /todo run <name>        - \(todoRunDesc)
          /model [name]           - \(modelDesc)
          /reasoning [tier]       - \(reasoningDesc)
          /skills                 - \(skillsDesc)
          /skill <name>           - \(skillDesc)
          /mcp [name/reload/trust] - \(mcpDesc)
          /tokens [on/off]        - \(tokensDesc)
          /tracing [on/off/clear/view] - \(tracingDesc)
          /clear                  - \(clearDesc)
          /new                    - \(newDesc)
          /resume [latest/<id>]   - \(resumeDesc)
          /settings               - \(settingsDesc)
          /help                   - \(helpDesc)
          exit                    - \(exitDesc)
          !<command>              - \(bangDesc)
          !!<command>             - \(doubleBangDesc)
        \(shortcutsHeader):
          Ctrl+A                  - \(ctrlA)
          Ctrl+E                  - \(ctrlE)
          Ctrl+P                  - \(ctrlP)
          Ctrl+U                  - \(ctrlU)
          Ctrl+W                  - \(ctrlW)
          Ctrl+O                  - \(ctrlO)
          Ctrl+C / Ctrl+D         - \(ctrlCD)
        \(attachmentsHeader):
          @<file>                 - \(atFileDesc)
      """
  }

  /// 恢復指定 Session 的歷史對話並重繪畫面
  public static func restoreSession(
    record: SessionRecord,
    loadedMessages: [ChatMessage],
    session: InteractiveSession,
    runner: AgentRunner,
    basePrompts: [String]
  ) async {
    // 組合最新 System Prompt
    var prompts = basePrompts
    if let langPrompt = session.settings.languageInstruction {
      prompts.append(langPrompt)
    }
    let updatedSystemPrompt = prompts.isEmpty ? nil : prompts.joined(separator: "\n\n")

    // 更新 runner loop
    await runner.loop.restoreConversation(
      messages: loadedMessages,
      cumulativeUsage: record.cumulativeUsage,
      systemPrompt: updatedSystemPrompt
    )

    // 更新 session 狀態
    session.sessionId = record.id
    session.sessionTitle = record.title
    session.isSessionPersisted = true
    session.cumulativeTokens = record.cumulativeUsage
    session.currentContextTokens = record.cumulativeUsage.totalTokens
    session.clearAttachedFiles()
    session.clearPendingBashOutputs()

    // 清屏重繪 + 回放
    print("\u{001B}[2J\u{001B}[H", terminator: "")
    session.promptState = PromptRenderState()

    let (rows, cols) = TerminalWindow.size()

    let isEn = (session.language?.lowercased().hasPrefix("en") == true)
    let bannerTitle = isEn ? "Resumed Session" : "已恢復 Session"
    var outputLines: [String] = []
    outputLines.append("  ✔ [\(bannerTitle): \(record.title)]".bold.green)
    outputLines.append(
      "     ID: \(record.id) | Messages: \(record.messageCount) | Cumulative: \(record.cumulativeUsage.totalTokens) tokens"
        .dim)
    outputLines.append("")

    // 回放最近 1~2 輪對話（至多最後 4 則非 system 訊息）
    let nonSystem = loadedMessages.filter { $0.role != .system }
    let replayMessages = nonSystem.suffix(4)
    for msg in replayMessages {
      switch msg.role {
      case .user:
        outputLines.append("❯ \(msg.content)".cyan)
      case .assistant:
        let rendered = MarkdownRenderer.render(msg.content)
        outputLines.append(rendered)
      case .tool:
        outputLines.append("  ✔ tool output (\(msg.content.count) chars)".dim)
      default:
        break
      }
    }
    outputLines.append("")

    for line in outputLines {
      print(line)
      session.promptState.recordOutput(line, cols: cols)
    }

    if session.isInteractive {
      let headerRows = session.promptState.aboveLines.count
      let initialPromptRows = 4
      let padding = max(0, rows - headerRows - initialPromptRows)
      for _ in 0..<padding {
        print()
      }
      session.promptState.remainingBottomPadding = padding
      session.promptState.isCursorAboveBottomPadding = false
    }

    session.renderPrompt()
  }
}
