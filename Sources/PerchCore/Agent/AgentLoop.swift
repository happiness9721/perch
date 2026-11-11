import Foundation

public enum AgentEvent: Sendable {
  case toolCallStarted(toolName: String, summary: String)
  case toolCallFinished(
    toolName: String,
    success: Bool,
    output: String,
    durationMs: Int,
    isFullRead: Bool = false,
    skillName: String? = nil
  )
  case assistantMessage(String)
  case assistantMessagePendingTokens
  case modelThinkingStarted
  case modelThinkingFinished
  case usageRecorded(TokenUsage)
  case modelRetry(attempt: Int, maxRetries: Int, reason: String)
  case taskCompleted

  public var description: String {
    switch self {
    case .toolCallStarted(let name, let summary):
      return "ToolStarted(\(name), \(summary))"
    case .toolCallFinished(let name, let success, _, let ms, _, let skillName):
      if let skillName {
        return "ToolFinished(\(name), skill: \(skillName), success: \(success), \(ms)ms)"
      }
      return "ToolFinished(\(name), success: \(success), \(ms)ms)"
    case .assistantMessage(let msg):
      return "AssistantMessage(\(msg))"
    case .assistantMessagePendingTokens:
      return "AssistantMessagePendingTokens"
    case .modelThinkingStarted:
      return "ModelThinkingStarted"
    case .modelThinkingFinished:
      return "ModelThinkingFinished"
    case .usageRecorded(let u):
      return "UsageRecorded(\(u.summaryString))"
    case .modelRetry(let a, let m, let r):
      return "ModelRetry(\(a)/\(m), \(r))"
    case .taskCompleted:
      return "TaskCompleted"
    }
  }
}

public actor AgentLoop {
  public nonisolated let context: ToolContext
  public private(set) var registry: ToolRegistry
  public private(set) var client: any LLMClient
  public nonisolated let maxSteps: Int
  public nonisolated let maxConsecutiveTimeouts: Int
  public nonisolated let retryDelayNanoseconds: UInt64
  public nonisolated let debugLogger: DebugLogger?
  public private(set) var messages: [ChatMessage] = []
  public private(set) var latestTurnUsage: TokenUsage?
  public private(set) var cumulativeUsage: TokenUsage = TokenUsage()
  public private(set) var lastTurnWasReadOnly: Bool = false
  public private(set) var previousTurnMessagesCount: Int? = nil

  public init(
    context: ToolContext,
    registry: ToolRegistry,
    client: any LLMClient,
    debugLogger: DebugLogger? = nil,
    maxSteps: Int = 100,
    maxConsecutiveTimeouts: Int = 3,
    retryDelayNanoseconds: UInt64 = 1_000_000_000,
    systemPrompt: String? = nil
  ) {
    let effectiveLogger = context.debugLogger ?? debugLogger
    if context.debugLogger == nil, let effectiveLogger {
      self.context = ToolContext(
        workspaceURL: context.workspaceURL,
        pathResolver: context.pathResolver,
        sandboxProvider: context.sandboxProvider,
        allowUnsandboxedExecution: context.allowUnsandboxedExecution,
        useSandboxedBash: context.useSandboxedBash,
        debugLogger: effectiveLogger,
        skillRegistry: context.skillRegistry,
        questionHandler: context.questionHandler
      )
    } else {
      self.context = context
    }
    self.registry = registry
    self.client = client
    self.debugLogger = effectiveLogger
    self.maxSteps = maxSteps
    self.maxConsecutiveTimeouts = maxConsecutiveTimeouts
    self.retryDelayNanoseconds = retryDelayNanoseconds
    if let sys = systemPrompt, !sys.isEmpty {
      self.messages.append(ChatMessage(role: .system, content: sys))
    }
  }

  /// 動態更新可用工具註冊表（例如 `/mcp reload` 或 `/mcp trust` 後熱更新）
  public func updateRegistry(_ newRegistry: ToolRegistry) {
    self.registry = newRegistry
  }

  /// 動態切換語言模型客戶端，同時保留目前對話歷史與系統提示詞。
  public func updateClient(_ newClient: any LLMClient) {
    self.client = newClient
  }

  /// 更新系統提示詞（若首則訊息為 .system 則更新，否則插入；若為 nil 則移除）
  public func updateSystemPrompt(_ newPrompt: String?) {
    if let first = messages.first, first.role == .system {
      if let newPrompt, !newPrompt.isEmpty {
        messages[0] = ChatMessage(role: .system, content: newPrompt)
      } else {
        messages.removeFirst()
      }
    } else if let newPrompt, !newPrompt.isEmpty {
      messages.insert(ChatMessage(role: .system, content: newPrompt), at: 0)
    }
  }

  /// 檢查工具是否已被載入至提示詞中（包含系統提示詞或當前輪次的使用者提示詞與模式引導）
  public static func isToolLoadedInPrompt(
    toolName: String,
    in promptText: String
  ) -> Bool {
    let namesToCheck: [String]
    if toolName == "read" || toolName == "view_file" {
      namesToCheck = ["read", "view_file"]
    } else {
      namesToCheck = [toolName]
    }

    for name in namesToCheck {
      let pattern = "\\b\(NSRegularExpression.escapedPattern(for: name))\\b"
      if let regex = try? NSRegularExpression(pattern: pattern),
        regex.firstMatch(
          in: promptText, range: NSRange(promptText.startIndex..., in: promptText)) != nil
      {
        return true
      }
    }
    return false
  }

  public func runTurn(
    prompt: String,
    isReadOnly: Bool = false,
    attachments: [Attachment] = [],
    onEvent: @Sendable (AgentEvent) -> Void
  ) async throws -> String {
    let previousTurnWasReadOnly = lastTurnWasReadOnly
    lastTurnWasReadOnly = isReadOnly
    let snapshotMessages = messages

    debugLogger?.log(
      "runTurn started, prompt length: \(prompt.count), attachments: \(attachments.count)")
    debugLogger?.logStepStart(step: 0)

    do {
      let turnContext = prepareTurnContext(
        prompt: prompt,
        isReadOnly: isReadOnly,
        previousTurnWasReadOnly: previousTurnWasReadOnly,
        attachments: attachments
      )

      var step = 0
      let clock = ContinuousClock()

      while step < maxSteps {
        try checkCancellation(onEvent: onEvent)

        step += 1
        debugLogger?.log("Step \(step) starting")
        debugLogger?.logStepStart(step: step)
        onEvent(.modelThinkingStarted)

        try checkCancellation(onEvent: onEvent)

        let messagesToSend = buildMessagesToSend(turnContext: turnContext)
        let (response, durationMs) = try await fetchModelResponseWithRetry(
          messagesToSend: messagesToSend,
          tools: turnContext.availableTools,
          clock: clock,
          onEvent: onEvent
        )

        try checkCancellation(onEvent: onEvent)
        debugLogger?.logModelResponseFinished(model: client.name, durationMs: durationMs)

        // 1. 先看 message.content 有沒有內容，有的話就輸出至畫面上
        if let content = response.content, !content.isEmpty {
          onEvent(.assistantMessagePendingTokens)
          onEvent(.assistantMessage(content))
        }

        // 2. 再看 message.tool_calls 有沒有內容，有的話就開始處理
        if let calls = response.toolCalls, !calls.isEmpty {
          try await executeToolCalls(
            calls,
            assistantContent: response.content ?? "",
            turnContext: turnContext,
            clock: clock,
            onEvent: onEvent
          )
        } else {
          return completeTurn(
            content: response.content ?? "",
            snapshotCount: snapshotMessages.count,
            onEvent: onEvent
          )
        }
      }

      return completeTurnWithStepLimit(snapshotCount: snapshotMessages.count, step: step)
    } catch {
      rollbackOnError(
        snapshotMessages: snapshotMessages,
        previousTurnWasReadOnly: previousTurnWasReadOnly,
        error: error
      )
      throw error
    }
  }

  // MARK: - Turn Execution Helpers

  private struct TurnContext: Sendable {
    let prompt: String
    let isReadOnly: Bool
    let userMsgIndex: Int
    let banner: String?
    let turnContent: String
    let fullPromptText: String
    let availableTools: [any AgentTool]
  }

  private static func resolveTurnBanner(
    isReadOnly: Bool,
    previousTurnWasReadOnly: Bool,
    prompt: String
  ) -> String? {
    if isReadOnly {
      let isTodoPlanning = prompt.contains("【TODO PLANNING")
      return isTodoPlanning
        ? "【TODO PLANNING MODE: This turn is strictly for requirements gathering and architecture design. Tools are restricted to read, ask_question, and save_todo. DO NOT attempt to write or edit files. You MUST call save_todo once planning is complete.】\n"
        : "【READ-ONLY ASK MODE: You cannot modify or create files in this turn. Use only read to answer.】\n"
    } else if previousTurnWasReadOnly {
      return
        "【STANDARD MODE: Full read and write tools (read, write, edit, bash) are now active. You may modify files as requested.】\n"
    }
    return nil
  }

  private func prepareTurnContext(
    prompt: String,
    isReadOnly: Bool,
    previousTurnWasReadOnly: Bool,
    attachments: [Attachment]
  ) -> TurnContext {
    let userMsgIndex = messages.count
    messages.append(ChatMessage(role: .user, content: prompt, attachments: attachments))

    let banner = Self.resolveTurnBanner(
      isReadOnly: isReadOnly,
      previousTurnWasReadOnly: previousTurnWasReadOnly,
      prompt: prompt
    )
    let turnContent = (banner ?? "") + prompt

    let systemPromptText = LLMRequestHelper.buildSystemPrompt(from: messages)
    let extraTools = registry.tools.filter {
      !ToolRegistry.coreToolNames.contains($0.name)
        && !ToolRegistry.defaultInteractiveToolNames.contains($0.name)
    }
    let extraToolsSection =
      extraTools.isEmpty
      ? ""
      : "\n" + extraTools.map { "\($0.name): \($0.description)" }.joined(separator: "\n")

    let fullPromptText = systemPromptText + extraToolsSection + "\n" + turnContent

    let availableTools = registry.tools.filter { tool in
      if isReadOnly {
        if tool.name == "write" || tool.name == "edit" || tool.name == "bash"
          || tool.name == "write_file"
        {
          return false
        }
        guard tool.isReadOnlySafe || tool.name == "read" || tool.name == "view_file" else {
          return false
        }
      }
      return Self.isToolLoadedInPrompt(toolName: tool.name, in: fullPromptText)
    }

    return TurnContext(
      prompt: prompt,
      isReadOnly: isReadOnly,
      userMsgIndex: userMsgIndex,
      banner: banner,
      turnContent: turnContent,
      fullPromptText: fullPromptText,
      availableTools: availableTools
    )
  }

  private func buildMessagesToSend(turnContext: TurnContext) -> [ChatMessage] {
    var messagesToSend = messages
    if turnContext.banner != nil {
      messagesToSend[turnContext.userMsgIndex] = ChatMessage(
        role: .user,
        content: turnContext.turnContent,
        attachments: messages[turnContext.userMsgIndex].attachments
      )
    }
    return messagesToSend
  }

  private func fetchModelResponseWithRetry(
    messagesToSend: [ChatMessage],
    tools: [any AgentTool],
    clock: ContinuousClock,
    onEvent: @Sendable (AgentEvent) -> Void
  ) async throws -> (response: ModelResponse, durationMs: Int) {
    var consecutiveTimeouts = 0
    let modelRequestStart = clock.now

    while true {
      do {
        debugLogger?.logModelRequestStarted(model: client.name)
        let response = try await client.generateResponse(
          messages: messagesToSend,
          tools: tools
        )
        onEvent(.modelThinkingFinished)
        let durationMs = (clock.now - modelRequestStart).milliseconds
        return (response, durationMs)
      } catch {
        if error.isTimeout {
          consecutiveTimeouts += 1
          debugLogger?.logTimeout(
            url: client.endpointDescription,
            attempts: consecutiveTimeouts
          )
          if consecutiveTimeouts < maxConsecutiveTimeouts {
            onEvent(
              .modelRetry(
                attempt: consecutiveTimeouts,
                maxRetries: maxConsecutiveTimeouts,
                reason: "連線請求逾時"
              )
            )
            debugLogger?.logRetry(
              attempt: consecutiveTimeouts,
              maxRetries: maxConsecutiveTimeouts,
              reason: "連線請求逾時"
            )
            if retryDelayNanoseconds > 0 {
              try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
            }
            continue
          } else {
            onEvent(.modelThinkingFinished)
            let target = client.endpointDescription
            debugLogger?.logError(
              "Request timeout after \(consecutiveTimeouts) attempts: \(target)")
            throw PerchAPIError.requestTimeout(url: target, attempts: consecutiveTimeouts)
          }
        } else {
          onEvent(.modelThinkingFinished)
          debugLogger?.logError("Model request failed: \(error.localizedDescription)")
          throw error
        }
      }
    }
  }

  private func executeToolCalls(
    _ calls: [ToolCall],
    assistantContent: String,
    turnContext: TurnContext,
    clock: ContinuousClock,
    onEvent: @Sendable (AgentEvent) -> Void
  ) async throws {
    messages.append(
      ChatMessage(
        role: .assistant,
        content: assistantContent,
        toolCalls: calls
      )
    )

    for (index, call) in calls.enumerated() {
      let isLastCall = (index == calls.indices.last)
      try await executeSingleToolCall(
        call,
        isLastCall: isLastCall,
        turnContext: turnContext,
        clock: clock,
        onEvent: onEvent
      )
    }
  }

  private func executeSingleToolCall(
    _ call: ToolCall,
    isLastCall: Bool,
    turnContext: TurnContext,
    clock: ContinuousClock,
    onEvent: @Sendable (AgentEvent) -> Void
  ) async throws {
    let summary = formatToolSummary(for: call)
    onEvent(.toolCallStarted(toolName: call.name, summary: summary))
    debugLogger?.logToolCallStarted(toolName: call.name, summary: summary)

    try checkCancellation(onEvent: onEvent)

    let start = clock.now
    let result: ToolResult
    if let failureResult = validateToolCall(call, in: turnContext) {
      result = failureResult
    } else {
      do {
        result = try await registry.execute(
          toolName: call.name,
          arguments: call.arguments,
          context: context
        )
      } catch {
        result = .failure("\(error)")
      }
    }

    try checkCancellation(onEvent: onEvent)

    let ms = (clock.now - start).milliseconds
    debugLogger?.logToolCallFinished(
      toolName: call.name,
      success: result.success,
      durationMs: ms
    )

    let isFullRead =
      (call.name == "read" || call.name == "view_file")
      && ReadTool.isFullRead(arguments: call.arguments)

    let isSkillRead: String? = {
      guard call.name == "read" || call.name == "view_file",
        let rawPath = call.arguments["path"] as? String
      else { return nil }
      return SkillRegistry.parseSkillName(from: rawPath)
    }()

    if isLastCall, let usage = client.latestUsage {
      latestTurnUsage = usage
      cumulativeUsage = cumulativeUsage + usage
      onEvent(.usageRecorded(usage))
    }

    onEvent(
      .toolCallFinished(
        toolName: call.name,
        success: result.success,
        output: result.output,
        durationMs: ms,
        isFullRead: isFullRead,
        skillName: isSkillRead
      )
    )

    messages.append(
      ChatMessage(
        role: .tool,
        content: result.output,
        toolCallId: call.id
      )
    )
  }

  private func formatToolSummary(for call: ToolCall) -> String {
    if call.name == "read" || call.name == "view_file",
      let p = call.arguments["path"] as? String
    {
      return ReadTool.formatPathWithLineRange(path: p, arguments: call.arguments)
    } else if let p = call.arguments["path"] as? String {
      return p
    } else if let cmd = call.arguments["command"] as? String {
      return cmd
    } else {
      return call.arguments.values.map { "\($0)" }.joined(separator: " ")
    }
  }

  private func validateToolCall(_ call: ToolCall, in turnContext: TurnContext) -> ToolResult? {
    if turnContext.isReadOnly {
      if call.name == "write" || call.name == "edit" || call.name == "bash"
        || call.name == "write_file"
      {
        return .failure("Tool '\(call.name)' is prohibited in /ask read-only mode.")
      }
      if let target = registry.tool(named: call.name),
        !(target.isReadOnlySafe || target.name == "read" || target.name == "view_file")
      {
        return .failure("Tool '\(call.name)' is prohibited in /ask read-only mode.")
      }
    }

    let isLoadedInPrompt = Self.isToolLoadedInPrompt(
      toolName: call.name, in: turnContext.fullPromptText)
    if !isLoadedInPrompt {
      debugLogger?.logError(
        "Tool '\(call.name)' is prohibited because it was not loaded in prompt.")
      return .failure(
        "Tool '\(call.name)' cannot be called because it was not loaded in the prompt.")
    }

    return nil
  }

  private func completeTurn(
    content: String,
    snapshotCount: Int,
    onEvent: @Sendable (AgentEvent) -> Void
  ) -> String {
    messages.append(ChatMessage(role: .assistant, content: content))

    if let usage = client.latestUsage {
      latestTurnUsage = usage
      cumulativeUsage = cumulativeUsage + usage
      onEvent(.usageRecorded(usage))
    }

    previousTurnMessagesCount = snapshotCount
    debugLogger?.logTaskCompleted()
    onEvent(.taskCompleted)
    return content
  }

  private func completeTurnWithStepLimit(
    snapshotCount: Int,
    step: Int
  ) -> String {
    previousTurnMessagesCount = snapshotCount
    debugLogger?.logStepEnd(step: step, reason: "max steps exceeded")
    return "Max turn steps exceeded."
  }

  private func rollbackOnError(
    snapshotMessages: [ChatMessage],
    previousTurnWasReadOnly: Bool,
    error: any Error
  ) {
    debugLogger?.logError("\(error.localizedDescription)")
    messages = snapshotMessages
    lastTurnWasReadOnly = previousTurnWasReadOnly
    previousTurnMessagesCount = nil
  }

  private func checkCancellation(onEvent: @Sendable (AgentEvent) -> Void) throws {
    if Task.isCancelled {
      debugLogger?.logCancelled()
      onEvent(.modelThinkingFinished)
      throw CancellationError()
    }
  }

  @discardableResult
  public func rollbackLastTurn() -> Bool {
    guard let count = previousTurnMessagesCount, count <= messages.count else {
      return false
    }
    messages = Array(messages.prefix(count))
    previousTurnMessagesCount = nil
    return true
  }

  /// 恢復對話歷史，並動態將第一則 system prompt 刷新為目前最新的 systemPrompt。
  /// 同時保留累積的 Token 使用量與重置最後一輪狀態。
  public func restoreConversation(
    messages: [ChatMessage],
    cumulativeUsage: TokenUsage,
    systemPrompt: String? = nil
  ) {
    var updatedMessages = messages
    if let systemPrompt, !systemPrompt.isEmpty {
      if let first = updatedMessages.first, first.role == .system {
        updatedMessages[0] = ChatMessage(role: .system, content: systemPrompt)
      } else {
        updatedMessages.insert(ChatMessage(role: .system, content: systemPrompt), at: 0)
      }
    } else if let first = updatedMessages.first, first.role == .system {
      updatedMessages.removeFirst()
    }
    self.messages = updatedMessages
    self.cumulativeUsage = cumulativeUsage
    self.latestTurnUsage = nil
    self.previousTurnMessagesCount = nil
    debugLogger?.log(
      "Conversation restored (messages count: \(self.messages.count), tokens: \(cumulativeUsage.totalTokens))"
    )
  }

  /// 總結目前對話歷史中的關鍵資訊與背景脈絡。
  /// 若對話中沒有任何非系統訊息（例如全新對話），回傳 nil。
  /// - Parameter isEnglish: 保留介面相容性（提示詞統一採用英文以優化 Token 消耗）。
  /// - Returns: 模型生成的對話總結文字，或在無非系統對話時為 nil。
  public func summarizeConversation(isEnglish: Bool = true) async throws -> String? {
    let nonSystem = messages.filter { $0.role != .system }
    guard !nonSystem.isEmpty else { return nil }

    debugLogger?.log(
      "summarizeConversation started, non-system messages count: \(nonSystem.count)")

    var transcript = ""
    for msg in nonSystem {
      switch msg.role {
      case .user:
        transcript += "User: \(msg.content)\n\n"
      case .assistant:
        if !msg.content.isEmpty {
          transcript += "Assistant: \(msg.content)\n\n"
        } else if let calls = msg.toolCalls, !calls.isEmpty {
          let callDesc = calls.map { call in
            let keys = call.arguments.keys.sorted().joined(separator: ", ")
            return "\(call.name)(\(keys))"
          }.joined(separator: "; ")
          transcript += "Assistant: [Called tools: \(callDesc)]\n\n"
        }
      case .tool:
        let snippet: String
        if msg.content.count > 300 {
          snippet = String(msg.content.prefix(300)) + "..."
        } else {
          snippet = msg.content
        }
        transcript += "Tool: \(snippet)\n\n"
      case .system:
        break
      }
    }

    let summaryPrompt = """
      Please concisely summarize the key context, requirements, architectural decisions, and technical details from the following conversation history. Preserve critical information relevant for subsequent task planning.

      [Conversation History]:
      \(transcript)
      """

    do {
      let response = try await client.generateResponse(
        messages: [ChatMessage(role: .user, content: summaryPrompt)],
        tools: []
      )
      if let text = response.content {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        debugLogger?.log("summarizeConversation completed, length: \(trimmed.count)")
        return trimmed.isEmpty ? nil : trimmed
      }
      return nil
    } catch {
      debugLogger?.log(
        "summarizeConversation failed with error: \(error.localizedDescription)",
        category: "error")
      throw error
    }
  }

  /// 重置對話歷史，僅保留系統提示詞（system prompt）。
  /// 適用於 `/new` 指令，開啟全新對話輪次。
  public func resetConversation() {
    // 保留 system prompt（若第一條訊息為 system），移除其後所有對話訊息
    if !messages.isEmpty, messages[0].role == .system {
      messages = Array(messages.prefix(1))
    } else {
      messages = []
    }
    latestTurnUsage = nil
    cumulativeUsage = TokenUsage()
    lastTurnWasReadOnly = false
    previousTurnMessagesCount = nil
    debugLogger?.log("Conversation reset (system prompt retained: \(messages.count == 1))")
  }
}
