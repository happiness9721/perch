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

/// 封裝斜線指令派發所需的執行環境與外部狀態上下文。
struct SlashCommandContext {
  let session: InteractiveSession
  let runner: AgentRunner
  let workspaceURL: URL
  let skillRegistry: SkillRegistry
  let agentsContext: String?
  let basePrompts: [String]
  let mcpManager: MCPManager
  var mcpResolution: MCPConfigurationResolution
  var mcpStatuses: [MCPServerStatus]
}

/// 斜線指令處理器協定 (Command Pattern / Chain of Responsibility)。
/// 每個具體的指令類別實作比對（`canHandle`）與執行（`handle`）邏輯，消除 dispatch 方法中的龐大條件分支。
protocol SlashCommandHandler: Sendable {
  /// 判斷此處理器是否支援處理該輸入
  func canHandle(_ input: String) -> Bool

  /// 執行指令邏輯並回傳派發結果
  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult
}

// MARK: - 具體指令處理器實作 (Concrete Command Handlers)

/// `!` 與 `!!` Shell 指令快捷處理器
struct BangCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input.hasPrefix("!")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    let runner = context.runner

    if input.hasPrefix("!!") {
      let command = String(input.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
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

    // 單個 !
    let command = String(input.dropFirst(1)).trimmingCharacters(in: .whitespacesAndNewlines)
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
}

/// `exit` / `quit` / `/exit` / `/quit` 結束 REPL 處理器
struct ExitCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "exit" || input == "quit" || input == "/exit" || input == "/quit"
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    context.session.clearPrompt()
    return .exit
  }
}

/// `/detach` 清除附加檔案與媒體處理器
struct DetachCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/detach"
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    if !session.attachedAttachments.isEmpty || !session.attachedFiles.isEmpty {
      session.clearAttachedFiles()
      session.printAbovePrompt("  [已清除所有附加檔案與媒體]".dim)
      session.renderPrompt()
    } else {
      session.printAbovePrompt("  目前無任何附加檔案。".dim)
    }
    return .handled
  }
}

/// `/clear` / `clear` 清除終端機畫面處理器
struct ClearCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/clear" || input == "clear"
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    print("\u{001B}[2J\u{001B}[H", terminator: "")
    // 重設渲染狀態，避免清除畫面後 renderPrompt 根據舊的 previousHeight 錯誤移動游標
    session.promptState = PromptRenderState()
    InteractiveSession.printWelcomeBanner(
      workspacePath: session.context.workspaceURL.path,
      sandboxName: session.context.sandboxProvider.name,
      agentsContext: context.agentsContext,
      skillCount: context.skillRegistry.skillIndices.count,
      mcpStatuses: context.mcpStatuses,
      untrustedWorkspaceCount: context.mcpResolution.untrustedWorkspaceConfigs.count,
      language: session.settings.language,
      padForInteractive: session.isInteractive,
      promptState: &session.promptState
    )
    session.renderPrompt()
    return .handled
  }
}

/// `/new` 開啟全新對話處理器
struct NewSessionCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/new"
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    print("\u{001B}[2J\u{001B}[H", terminator: "")
    // 重設渲染狀態，避免清除畫面後 renderPrompt 根據舊的 previousHeight 錯誤移動游標
    session.promptState = PromptRenderState()
    await context.runner.loop.resetConversation()
    session.resetSessionState()
    InteractiveSession.printWelcomeBanner(
      workspacePath: session.context.workspaceURL.path,
      sandboxName: session.context.sandboxProvider.name,
      agentsContext: context.agentsContext,
      skillCount: context.skillRegistry.skillIndices.count,
      mcpStatuses: context.mcpStatuses,
      untrustedWorkspaceCount: context.mcpResolution.untrustedWorkspaceConfigs.count,
      language: session.settings.language,
      padForInteractive: session.isInteractive,
      promptState: &session.promptState
    )
    session.renderPrompt()
    session.printAbovePrompt("  [✔ 已開啟全新對話，對話歷史已重置]".green)
    return .handled
  }
}

/// `/resume` 歷史對話載入與重放處理器
struct ResumeCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/resume" || input == "/resume " || input.hasPrefix("/resume ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    let arg = input.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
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
        let msg = LocalizedString.localized("resume.noSessions", language: session.language)
        session.printAbovePrompt(msg.yellow)
        session.renderPrompt()
        return .handled
      }
    } else {
      targetId = arg
    }

    guard let sId = targetId,
      let (record, loadedMessages) = session.sessionDatabase.loadSession(id: sId)
    else {
      let msg = LocalizedString.format(
        "resume.sessionNotFound", language: session.language, arg)
      session.printAbovePrompt(msg.yellow)
      session.renderPrompt()
      return .handled
    }

    await SlashCommandDispatcher.restoreSession(
      record: record,
      loadedMessages: loadedMessages,
      session: session,
      runner: context.runner,
      basePrompts: context.basePrompts
    )
    return .handled
  }
}

/// `/settings` 設定選單與直接變更設定處理器
struct SettingsCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/settings" || input.hasPrefix("/settings ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    if input == "/settings" {
      session.openSettingsScreen()
      return .handled
    }

    let arg = String(input.dropFirst(10)).trimmingCharacters(in: .whitespacesAndNewlines)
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
        session.settings.language, runner: context.runner, basePrompts: context.basePrompts)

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
}

/// `/model` 模型查詢與切換處理器
struct ModelCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/model" || input.hasPrefix("/model ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session

    if input.hasPrefix("/model ") {
      let newModel = String(input.dropFirst(7)).trimmingCharacters(in: .whitespaces)
      if !newModel.isEmpty {
        session.currentModelName = newModel
        let newClient = ModelRegistry.shared.createClient(
          named: newModel,
          traceHandler: session.traceLogger.makeTraceHandler()
        )
        context.runner.client = newClient
        session.currentContextWindow = newClient.contextWindow
        await context.runner.loop.updateClient(newClient)
        session.renderPrompt()
        return .handled
      }
    }

    // 列出目前模型與可用模型
    var modelText =
      "  Current Model: \(session.currentModelName) (\(session.currentContextWindow.formatTokenCount) ctx)\n  Available Models:\n"
    for m in ModelRegistry.shared.availableModelSummaries {
      let marker = (m.id == session.currentModelName) ? "● " : "  "
      modelText += "    \(marker)\(m.id) (\(m.name), \(m.contextWindow.formatTokenCount) ctx)\n"
    }
    session.printAbovePrompt(modelText.trimmingCharacters(in: .whitespacesAndNewlines))
    return .handled
  }
}

/// `/reasoning` 與 `/tier` 思考層級設定處理器
struct ReasoningCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input.hasPrefix("/reasoning ") || input.hasPrefix("/tier ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let prefixLen = input.hasPrefix("/reasoning ") ? 11 : 6
    let newTier = String(input.dropFirst(prefixLen)).trimmingCharacters(in: .whitespaces)
    if !newTier.isEmpty {
      context.session.reasoningTier = newTier
      context.session.renderPrompt()
      return .handled
    }
    return .notCommand
  }
}

/// `/tracing` 與 `/trace` 追蹤與日誌管理處理器
struct TracingCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    switch input {
    case "/tracing", "/trace",
      "/tracing on", "/trace on",
      "/tracing off", "/trace off",
      "/tracing clear", "/trace clear",
      "/tracing view", "/trace view":
      return true
    default:
      return false
    }
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session

    switch input {
    case "/tracing on", "/trace on":
      session.isTracingEnabled = true
      session.isDebugLogEnabled = true
      session.renderPrompt()
      return .handled

    case "/tracing off", "/trace off":
      session.isTracingEnabled = false
      session.isDebugLogEnabled = false
      session.renderPrompt()
      return .handled

    case "/tracing clear", "/trace clear":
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

    case "/tracing view", "/trace view":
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

    case "/tracing", "/trace":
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

    default:
      return .notCommand
    }
  }
}

/// `/tokens` 與 `/usage` Token 計量檢視與切換處理器
struct TokensCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    switch input {
    case "/tokens", "/usage",
      "/tokens on", "/usage on",
      "/tokens off", "/usage off":
      return true
    default:
      return false
    }
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session

    switch input {
    case "/tokens on", "/usage on":
      session.isTokensEnabled = true
      session.renderPrompt()
      return .handled

    case "/tokens off", "/usage off":
      session.isTokensEnabled = false
      session.renderPrompt()
      return .handled

    case "/tokens", "/usage":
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

    default:
      return .notCommand
    }
  }
}

/// `/skills` 與 `/skill` 技能清單與檢視處理器
struct SkillsCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/skills" || input == "/skills list" || input.hasPrefix("/skill ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session

    if input == "/skills" || input == "/skills list" {
      session.printAbovePrompt(SkillRegistry.formatSkillsList(context.skillRegistry.skillIndices))
      return .handled
    }

    if input.hasPrefix("/skill ") {
      let skillName = String(input.dropFirst(7)).trimmingCharacters(in: .whitespaces)
      if let match = context.skillRegistry.loadSkill(named: skillName) {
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

    return .notCommand
  }
}

/// `/mcp` 與 `/mcps` MCP 伺服器狀態、重載與信任處理器
struct MCPCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "/mcp" || input == "/mcp list" || input == "/mcps"
      || input == "/mcp reload"
      || input == "/mcp trust"
      || input.hasPrefix("/mcp ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    let workspaceURL = context.workspaceURL
    let runner = context.runner
    let mcpManager = context.mcpManager

    if input == "/mcp" || input == "/mcp list" || input == "/mcps" {
      let mcpList = MCPManager.formatMCPStatusList(
        statuses: context.mcpStatuses,
        untrustedWorkspaceConfigs: context.mcpResolution.untrustedWorkspaceConfigs
      )
      session.printAbovePrompt(mcpList)
      return .handled
    }

    if input == "/mcp reload" {
      context.mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      let reloadedTools = await mcpManager.startServers(
        servers: context.mcpResolution.trustedServers,
        debugLogger: session.debugLogger
      )
      context.mcpStatuses = await mcpManager.serverStatuses
      let newRegistry = ToolRegistry.createDefault(
        additionalTools: ToolRegistry.defaultInteractiveTools + reloadedTools)
      runner.registry = newRegistry
      await runner.loop.updateRegistry(newRegistry)

      var dynamicMCPItems: [PerchCommandItem] = []
      for st in context.mcpStatuses {
        let cmdSummary = ([st.config.command] + st.config.args).joined(separator: " ")
        dynamicMCPItems.append(
          PerchCommandItem(
            name: "/mcp \(st.serverName)",
            description: "Inspect MCP server '\(st.serverName)' (\(cmdSummary))",
            insertText: "/mcp \(st.serverName)"
          ))
      }
      session.commandMenu.addCommands(dynamicMCPItems)

      let connectedCount = context.mcpStatuses.filter(\.isConnected).count
      session.printAbovePrompt(
        "  ✔ Reloaded MCP configuration (\(connectedCount)/\(context.mcpStatuses.count) server(s) connected, \(reloadedTools.count) tool(s))."
          .green)
      return .handled
    }

    if input == "/mcp trust" {
      context.mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      if context.mcpResolution.untrustedWorkspaceConfigs.isEmpty {
        session.printAbovePrompt("  No pending untrusted workspace MCP configurations found.".dim)
        return .handled
      }
      for pending in context.mcpResolution.untrustedWorkspaceConfigs {
        try? MCPTrustStore.trust(config: pending, workspaceURL: workspaceURL)
      }
      context.mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
      let reloadedTools = await mcpManager.startServers(
        servers: context.mcpResolution.trustedServers,
        debugLogger: session.debugLogger
      )
      context.mcpStatuses = await mcpManager.serverStatuses
      let newRegistry = ToolRegistry.createDefault(
        additionalTools: ToolRegistry.defaultInteractiveTools + reloadedTools)
      runner.registry = newRegistry
      await runner.loop.updateRegistry(newRegistry)

      let connectedCount = context.mcpStatuses.filter(\.isConnected).count
      session.printAbovePrompt(
        "  ✔ Trusted workspace MCP configuration and loaded \(connectedCount) server(s) (\(reloadedTools.count) tool(s))."
          .green)
      return .handled
    }

    if input.hasPrefix("/mcp ") {
      var targetServer = String(input.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      if targetServer.lowercased().hasPrefix("info ") {
        targetServer = String(targetServer.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      }
      if let detail = MCPManager.formatServerDetail(
        named: targetServer, statuses: context.mcpStatuses)
      {
        let truncatedDetail = TextTruncator.truncateForDisplay(detail, maxLines: 10)
        session.printAbovePrompt(truncatedDetail)
      } else {
        session.printAbovePrompt(
          "  MCP server '\(targetServer)' not found. Use /mcp to view loaded servers.".red)
      }
      return .handled
    }

    return .notCommand
  }
}

/// `/todo` 待辦事項清單、刪除、執行與拷問模式規劃處理器
struct TodoCommandHandler: SlashCommandHandler {
  private static let todoDateFormatter: DateFormatter = {
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm"
    return df
  }()

  func canHandle(_ input: String) -> Bool {
    input == "/tode" || input.hasPrefix("/tode ")
      || input == "/tod" || input.hasPrefix("/tod ")
      || input == "/todos" || input.hasPrefix("/todos ")
      || input == "/todo" || input.hasPrefix("/todo ")
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let session = context.session
    let runner = context.runner

    // 拼寫錯誤提示
    if input == "/tode" || input.hasPrefix("/tode ") || input == "/tod"
      || input.hasPrefix("/tod ") || input == "/todos" || input.hasPrefix("/todos ")
    {
      let hint = LocalizedString.localized("todo.typoHint", language: session.language)
      session.printAbovePrompt(hint.yellow)
      return .handled
    }

    // 列出待辦清單
    if input == "/todo" || input == "/todo " || input == "/todo list" {
      if session.isInteractive {
        session.openTodoListScreen()
        return .handled
      }

      let todos = TodoDatabase.shared.listTodos(workspacePath: session.context.workspaceURL.path)
      if todos.isEmpty {
        let msg = LocalizedString.localized("todo.list.empty", language: session.language)
        session.printAbovePrompt(msg.dim)
      } else {
        var text = LocalizedString.format(
          "todo.list.header", language: session.language, todos.count)
        let doneStr = LocalizedString.localized("todo.status.done", language: session.language)
        let pendingStr = LocalizedString.localized(
          "todo.status.pending", language: session.language)
        let promptLabel = LocalizedString.localized(
          "todo.list.promptLabel", language: session.language)
        let runLabel = LocalizedString.localized("todo.list.runLabel", language: session.language)

        for todo in todos {
          let statusMarker = todo.isCompleted ? doneStr.green : pendingStr.yellow
          let dateStr = Self.todoDateFormatter.string(
            from: Date(timeIntervalSince1970: todo.createdAt))
          text += "  \(statusMarker) \(todo.name.bold) (\(dateStr))\n"
          let promptSnippet =
            todo.prompt.count > 60
            ? String(todo.prompt.prefix(57)).replacingOccurrences(of: "\n", with: " ") + "..."
            : todo.prompt.replacingOccurrences(of: "\n", with: " ")
          text += "    \(promptLabel): \(promptSnippet.dim)\n"
          text += "    \(runLabel): \("/todo run \(todo.name)".cyan)\n"
        }
        session.printAbovePrompt(text.trimmingCharacters(in: .newlines))
      }
      return .handled
    }

    // 刪除待辦事項
    if input.hasPrefix("/todo delete ") || input.hasPrefix("/todo remove ") {
      let prefixLen = input.hasPrefix("/todo delete ") ? 13 : 13
      let taskName = String(input.dropFirst(prefixLen)).trimmingCharacters(
        in: .whitespacesAndNewlines)
      guard !taskName.isEmpty else {
        let msg = LocalizedString.localized("todo.delete.specifyName", language: session.language)
        session.printAbovePrompt(msg.yellow)
        return .handled
      }
      let deleted = TodoDatabase.shared.deleteTodo(
        name: taskName, workspacePath: session.context.workspaceURL.path)
      if deleted {
        let msg = LocalizedString.format(
          "todo.delete.success", language: session.language, taskName)
        session.printAbovePrompt(msg.green)
      } else {
        let msg = LocalizedString.format(
          "todo.delete.notFound", language: session.language, taskName)
        session.printAbovePrompt(msg.yellow)
      }
      return .handled
    }

    // 提示輸入執行任務名稱
    if input == "/todo run" || input == "/todo run " {
      let todos = TodoDatabase.shared.listTodos(workspacePath: session.context.workspaceURL.path)
      var text = LocalizedString.localized("todo.run.specifyName", language: session.language)
      if !todos.isEmpty {
        text += LocalizedString.localized(
          "todo.run.availableTasks", language: session.language)
        for t in todos {
          text += "    - \(t.name)\n"
        }
      }
      session.printAbovePrompt(text.trimmingCharacters(in: .newlines).yellow)
      return .handled
    }

    // 執行指定任務
    if input.hasPrefix("/todo run ") {
      let taskName = String(input.dropFirst(10)).trimmingCharacters(
        in: .whitespacesAndNewlines)
      guard !taskName.isEmpty else {
        let msg = LocalizedString.localized(
          "todo.run.specifyNameSimple", language: session.language)
        session.printAbovePrompt(msg.yellow)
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
        let msg = LocalizedString.format(
          "todo.run.notFound", language: session.language, taskName)
        session.printAbovePrompt(msg.yellow)
        return .handled
      }

      // 開啟全新 Session 執行任務（同 /new 般清空舊歷程並重設 Session）
      await runner.loop.resetConversation()
      session.resetSessionState()

      let startedMsg = LocalizedString.format(
        "todo.run.started", language: session.language, matchedTodo.name)
      session.printAbovePrompt(startedMsg.trimmingCharacters(in: .newlines).green)
      return .executePrompt(
        prompt: matchedTodo.prompt, displayPrompt: "/todo run \(matchedTodo.name)",
        isReadOnly: false)
    }

    // 啟動 /todo 拷問規劃模式
    if input.hasPrefix("/todo ") {
      let taskGoal = String(input.dropFirst(6)).trimmingCharacters(
        in: .whitespacesAndNewlines)
      guard !taskGoal.isEmpty else {
        let msg = LocalizedString.localized("todo.plan.usage", language: session.language)
        session.printAbovePrompt(msg)
        return .handled
      }

      // 檢查目前是否已有先前的對話歷史
      let existingMessages = await runner.loop.messages
      let hasPriorConversation = existingMessages.contains { $0.role != .system }

      var previousSummary: String? = nil
      if hasPriorConversation {
        let summarizingMsg = LocalizedString.localized(
          "todo.plan.summarizing", language: session.language)
        session.printAbovePrompt(summarizingMsg.dim.cyan)

        do {
          if let summary = try await runner.loop.summarizeConversation(),
            !summary.isEmpty
          {
            previousSummary = summary
          }
        } catch {
          let errorMsg = LocalizedString.localized(
            "todo.plan.summaryError", language: session.language)
          session.printAbovePrompt(errorMsg.yellow)
        }

        // 開啟全新對話，清空過往對話歷史以防污染 Todo 拷問流程
        await runner.loop.resetConversation()
        session.resetSessionState()

        let startedMsg = LocalizedString.localized(
          "todo.plan.started", language: session.language)
        session.printAbovePrompt(startedMsg.green)
      }

      let summarySection: String
      if let previousSummary, !previousSummary.isEmpty {
        summarySection =
          """


          【PREVIOUS CONVERSATION CONTEXT SUMMARY】
          \(previousSummary)
          """
      } else {
        summarySection = ""
      }

      let grillPrompt =
        """
        【TODO PLANNING MODE】
        The user wants to plan the following task:
        "\(taskGoal)"\(summarySection)

        YOUR OBJECTIVE:
        Conduct an interactive requirement & architecture clarification interview to produce a high-quality execution plan.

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

      return .executePrompt(
        prompt: grillPrompt, displayPrompt: "/todo \(taskGoal)", isReadOnly: true)
    }

    return .notCommand
  }
}

/// `/help` 與 `help` 說明文字處理器
struct HelpCommandHandler: SlashCommandHandler {
  func canHandle(_ input: String) -> Bool {
    input == "help" || input == "/help"
  }

  func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
    let helpText = SlashCommandDispatcher.localizedHelpText(language: context.session.language)
    context.session.printAbovePrompt(helpText)
    return .handled
  }
}

// MARK: - 斜線指令派發器 (SlashCommandDispatcher)

/// 負責在互動式 REPL 與非 TTY 管線模式中解析並執行 `/slash` 與 `!` / `!!` 指令。
/// 透過 Command Pattern 與 Chain of Responsibility 進行派發，具備高內聚力與開放封閉原則 (OCP)。
enum SlashCommandDispatcher {
  /// 預設指令處理器串鏈，按優先級排列。
  static let defaultHandlers: [any SlashCommandHandler] = [
    BangCommandHandler(),
    ExitCommandHandler(),
    DetachCommandHandler(),
    ClearCommandHandler(),
    NewSessionCommandHandler(),
    ResumeCommandHandler(),
    SettingsCommandHandler(),
    ModelCommandHandler(),
    ReasoningCommandHandler(),
    TracingCommandHandler(),
    TokensCommandHandler(),
    SkillsCommandHandler(),
    MCPCommandHandler(),
    TodoCommandHandler(),
    HelpCommandHandler(),
  ]

  /// 派發指令並執行對應邏輯。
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
    mcpStatuses: inout [MCPServerStatus],
    handlers: [any SlashCommandHandler] = defaultHandlers
  ) async -> SlashCommandResult {
    var context = SlashCommandContext(
      session: session,
      runner: runner,
      workspaceURL: workspaceURL,
      skillRegistry: skillRegistry,
      agentsContext: agentsContext,
      basePrompts: basePrompts,
      mcpManager: mcpManager,
      mcpResolution: mcpResolution,
      mcpStatuses: mcpStatuses
    )

    for handler in handlers {
      if handler.canHandle(submitted) {
        let result = await handler.handle(submitted, context: &context)
        mcpResolution = context.mcpResolution
        mcpStatuses = context.mcpStatuses
        return result
      }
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

    let bannerTitle = LocalizedString.localized(
      "resume.bannerTitle", language: session.language)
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
