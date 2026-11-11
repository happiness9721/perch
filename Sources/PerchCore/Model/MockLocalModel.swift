import Foundation

public struct MockLocalModel: LLMClient {
  public let name: String = "mock-local"
  public let contextWindow: Int = 32_768
  public var traceHandler: (@Sendable (String, String) -> Void)?
  public var endpointDescription: String {
    "mock://local"
  }
  public var latestUsage: TokenUsage? {
    TokenUsage(promptTokens: 25, completionTokens: 15, totalTokens: 40)
  }

  /// 本地測試模型的功能指南與說明字串
  public static let helpText: String = """
    【MockLocalModel 本地測試模型功能指南】
    本模型支援以下模擬指令與情境：

    1. 檔案與目錄操作：
       - list / ls / 列出目錄 / 哪些檔案：觸發 bash 工具執行 `ls -la`
       - view <path> / read <path>：觸發 read 工具檢視指定路徑檔案
       - write <path> <content>：觸發 write 工具寫入檔案內容
       - edit <path> <target> <replacement>：觸發 edit 工具置換檔案內容

    2. Shell 指令執行：
       - bash <command>：觸發 bash 工具執行自訂 shell 指令

    3. 延遲與效能測試模擬：
       - think [秒數] / thinking / 思考 / 沉思：模擬模型長時間 Thinking 思考延遲（預設 2.0 秒，可自訂秒數如 `think 3`）
       - slow bash [秒數] / long bash / 慢速指令：發起執行較久的 Bash 指令（預設 `sleep 2`，可自訂秒數如 `slow bash 3`）
       - multi slow [秒數] / slow tools / 多工具延遲 / 批次延遲：一次回傳多個工具調用（3 個 bash sleep 指令），且每個工具都執行較久（預設各 `sleep 1`）

    4. 待辦任務與需求拷問測試：
       - /todo [任務名稱] 或 todo [單選/複選]：模擬 /todo 需求拷問規劃流程，支援單選 (is_multi_select: false) 與複選 (is_multi_select: true) 情境測試，並在確認後自動呼叫 save_todo 存檔。

    5. 其他對話模擬：
       - summarize / 總結：回傳前次對話歷程摘要
       - help / 說明 / ?：顯示此幫助說明字串
    """

  public init(traceHandler: (@Sendable (String, String) -> Void)? = nil) {
    self.traceHandler = traceHandler
  }

  public func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    let clock = ContinuousClock()
    let startTime = clock.now

    emitRequestTrace(messages: messages, tools: tools)

    let response = try await computeResponse(messages: messages, tools: tools)

    let elapsedMs = (clock.now - startTime).milliseconds
    emitResponseTrace(response: response, durationMs: elapsedMs)

    return response
  }

  // MARK: - Tracing Simulation

  private func emitRequestTrace(messages: [ChatMessage], tools: [any AgentTool]) {
    guard let trace = traceHandler else { return }

    var serializedMessages: [[String: Any]] = [
      [
        "role": "system",
        "content": LLMRequestHelper.buildSystemPrompt(from: messages),
      ]
    ]

    for msg in messages {
      switch msg.role {
      case .system:
        continue
      case .user:
        serializedMessages.append([
          "role": "user",
          "content": msg.content,
        ])
      case .assistant:
        if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
          var callsPayload: [[String: Any]] = []
          for call in toolCalls {
            let argsData =
              (try? JSONSerialization.data(withJSONObject: call.arguments, options: [.sortedKeys]))
              ?? Data("{}".utf8)
            let argsStr = String(data: argsData, encoding: .utf8) ?? "{}"
            callsPayload.append([
              "id": call.id,
              "type": "function",
              "function": [
                "name": call.name,
                "arguments": argsStr,
              ],
            ])
          }
          var entry: [String: Any] = [
            "role": "assistant",
            "tool_calls": callsPayload,
          ]
          if !msg.content.isEmpty {
            entry["content"] = msg.content
          }
          serializedMessages.append(entry)
        } else {
          serializedMessages.append([
            "role": "assistant",
            "content": msg.content,
          ])
        }
      case .tool:
        serializedMessages.append([
          "role": "tool",
          "tool_call_id": msg.toolCallId ?? "",
          "content": msg.content,
        ])
      }
    }

    let toolsPayload: [[String: Any]] = tools.map { tool in
      [
        "type": "function",
        "function": [
          "name": tool.name,
          "description": tool.description,
          "parameters": LLMRequestHelper.parametersSchema(for: tool),
        ] as [String: Any],
      ]
    }

    var body: [String: Any] = [
      "model": name,
      "messages": serializedMessages,
    ]
    if !toolsPayload.isEmpty {
      body["tools"] = toolsPayload
    }

    if let requestData = try? JSONSerialization.data(
      withJSONObject: body, options: [.prettyPrinted, .sortedKeys]),
      let bodyString = String(data: requestData, encoding: .utf8)
    {
      trace("TRACE → MODEL: \(name)", bodyString)
    }
  }

  private func emitResponseTrace(response: ModelResponse, durationMs: Int) {
    guard let trace = traceHandler else { return }

    var messageDict: [String: Any] = [
      "role": "assistant"
    ]
    let finishReason: String
    if let text = response.content {
      messageDict["content"] = text
    } else {
      messageDict["content"] = NSNull()
    }

    if let calls = response.toolCalls, !calls.isEmpty {
      var callsPayload: [[String: Any]] = []
      for call in calls {
        let argsData =
          (try? JSONSerialization.data(withJSONObject: call.arguments, options: [.sortedKeys]))
          ?? Data("{}".utf8)
        let argsStr = String(data: argsData, encoding: .utf8) ?? "{}"
        callsPayload.append([
          "id": call.id,
          "type": "function",
          "function": [
            "name": call.name,
            "arguments": argsStr,
          ],
        ])
      }
      messageDict["tool_calls"] = callsPayload
      finishReason = "tool_calls"
    } else {
      finishReason = "stop"
    }

    let responseBody: [String: Any] = [
      "id": "mock-\(UUID().uuidString.prefix(8).lowercased())",
      "object": "chat.completion",
      "created": Int(Date().timeIntervalSince1970),
      "model": name,
      "choices": [
        [
          "index": 0,
          "message": messageDict,
          "finish_reason": finishReason,
        ]
      ],
      "usage": [
        "prompt_tokens": latestUsage?.promptTokens ?? 25,
        "completion_tokens": latestUsage?.completionTokens ?? 15,
        "total_tokens": latestUsage?.totalTokens ?? 40,
      ],
    ]

    let safeDuration = max(1, durationMs)
    if let respData = try? JSONSerialization.data(
      withJSONObject: responseBody, options: [.prettyPrinted, .sortedKeys]),
      let respString = String(data: respData, encoding: .utf8)
    {
      trace("TRACE ← MODEL: \(name) [HTTP 200, duration: \(safeDuration)ms]", respString)
    }
  }

  // MARK: - Core Mock Logic

  private func computeResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    guard let lastMessage = messages.last else {
      return .message("你好！我是本地測試模型 (MockLocalModel)。\n\n\(Self.helpText)")
    }

    if Self.isTodoPlanning(messages: messages) {
      return try await handleTodoPlanning(messages: messages, lastMessage: lastMessage)
    }

    if lastMessage.role == .tool {
      let resultText = lastMessage.content
      if resultText.contains("Operation not permitted") || resultText.contains("Access denied")
        || resultText.contains("Error")
      {
        return .message("嘗試執行工具時遭到安全沙盒攔截，防護生效！\n\(resultText)")
      } else {
        return .message("工具已完成執行，回傳內容如下：\n\(resultText)")
      }
    }

    let prompt = lastMessage.content.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = prompt.lowercased()

    // 0. 模型幫助說明指令
    if lower == "help" || lower == "?" || lower == "說明" || lower == "幫助"
      || lower == "mock help"
    {
      return .message(Self.helpText)
    }

    // 1. 對話總結 (優先比對 summarize / 總結，避免摘要提示詞中的對話紀錄被延遲關鍵字誤判)
    if prompt.contains("總結") || prompt.contains("summarize") {
      return .message("前次對話摘要：使用者與助理深入討論了系統架構與關鍵模組實作細節。")
    }

    // 2. 一次回傳多個工具調用且執行較久模擬 (必須在 slow bash / bash 前比對)
    if lower.contains("multi slow") || lower.contains("slow tools")
      || lower.contains("multiple tools")
      || lower.contains("多工具延遲") || lower.contains("批次延遲") || lower.contains("parallel slow")
    {
      var sleepSeconds: Double = 1.0
      let tokens = lower.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
      for tok in tokens {
        if let val = Double(tok), val > 0 {
          sleepSeconds = val
          break
        }
      }
      let sleepArg =
        sleepSeconds.truncatingRemainder(dividingBy: 1) == 0
        ? "\(Int(sleepSeconds))" : "\(sleepSeconds)"
      return .toolCalls([
        ToolCall(
          name: "bash",
          arguments: [
            "command":
              "echo '[步驟 1/3] 開始前置資料準備...' && sleep \(sleepArg) && echo '[步驟 1/3] 資料準備完成 (\(sleepArg)s)'"
          ]
        ),
        ToolCall(
          name: "bash",
          arguments: [
            "command":
              "echo '[步驟 2/3] 開始執行核心邏輯...' && sleep \(sleepArg) && echo '[步驟 2/3] 核心邏輯處理完成 (\(sleepArg)s)'"
          ]
        ),
        ToolCall(
          name: "bash",
          arguments: [
            "command":
              "echo '[步驟 3/3] 開始驗證執行結果...' && sleep \(sleepArg) && echo '[步驟 3/3] 結果驗證通過 (\(sleepArg)s)'"
          ]
        ),
      ])
    }

    // 3. 需透過 bash tool 執行較久的單一指令模擬
    if lower.hasPrefix("slow bash") || lower.hasPrefix("long bash") || lower.hasPrefix("bash slow")
      || lower.contains("慢速指令") || lower.contains("長時間指令") || lower.contains("延遲指令")
    {
      var sleepSeconds: Double = 2.0
      let tokens = lower.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
      for tok in tokens {
        if let val = Double(tok), val > 0 {
          sleepSeconds = val
          break
        }
      }
      let sleepArg =
        sleepSeconds.truncatingRemainder(dividingBy: 1) == 0
        ? "\(Int(sleepSeconds))" : "\(sleepSeconds)"
      return .toolCalls([
        ToolCall(
          name: "bash",
          arguments: [
            "command":
              "echo '開始執行長時間任務...' && sleep \(sleepArg) && echo '長時間任務執行完成 (\(sleepArg)s)'"
          ]
        )
      ])
    }

    // 4. 長時間 Thinking 思考延遲模擬
    if lower.hasPrefix("think") || lower.hasPrefix("slow think") || lower.hasPrefix("思考")
      || lower.hasPrefix("沉思") || lower.contains("模擬思考") || lower.contains("長時間思考")
      || lower == "思考" || lower == "沉思"
    {
      var delaySeconds: Double = 2.0
      let tokens = lower.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
      for tok in tokens {
        if let val = Double(tok), val > 0 {
          delaySeconds = val
          break
        }
      }
      if delaySeconds > 0 {
        try await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
      }
      let formattedSeconds =
        delaySeconds.truncatingRemainder(dividingBy: 1) == 0
        ? "\(Int(delaySeconds))" : String(format: "%.1f", delaySeconds)
      return .message("思考完成（模擬思考耗時約 \(formattedSeconds) 秒）。本輪對話分析已就緒。")
    }

    // 5. 一般目錄與檔案查詢
    if prompt == "list" || prompt.contains("列出") || prompt.contains("目錄") || prompt.contains("哪些檔案")
    {
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": "ls -la"])
      ])
    }

    // 6. 檔案檢視
    if prompt.hasPrefix("view ") || prompt.hasPrefix("read ") {
      let dropCount = prompt.hasPrefix("view ") ? 5 : 5
      let target = String(prompt.dropFirst(dropCount)).trimmingCharacters(in: .whitespaces)
      return .toolCalls([
        ToolCall(name: "read", arguments: ["path": target])
      ])
    }

    // 7. 檔案寫入
    if prompt.hasPrefix("write ") {
      let parts = prompt.dropFirst(6).split(
        separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
      if parts.count >= 2 {
        let path = String(parts[0])
        let content = String(parts[1])
        return .toolCalls([
          ToolCall(name: "write", arguments: ["path": path, "content": content])
        ])
      } else if parts.count == 1 {
        let path = String(parts[0])
        return .toolCalls([
          ToolCall(name: "write", arguments: ["path": path, "content": "Default content"])
        ])
      }
    }

    // 8. 檔案編輯
    if prompt.hasPrefix("edit ") {
      let parts = prompt.dropFirst(5).split(
        separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
      if parts.count >= 3 {
        let path = String(parts[0])
        let target = String(parts[1])
        let replacement = String(parts[2])
        return .toolCalls([
          ToolCall(
            name: "edit",
            arguments: ["path": path, "target": target, "replacement": replacement]
          )
        ])
      }
    }

    // 9. 自訂 bash 指令
    if prompt.hasPrefix("bash ") {
      let cmd = String(prompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": cmd])
      ])
    }

    // 10. 預設回覆（附帶模型幫助資訊）
    return .message("收到指令：「\(prompt)」，我是本地測試模型，已確認指令接收完畢。\n\n\(Self.helpText)")
  }

  // MARK: - Todo Planning Scenario Simulation

  public enum TodoScenario: Sendable {
    case singleSelect
    case multiSelect
    case both
  }

  public static func lastTodoPlanningIndex(messages: [ChatMessage]) -> Int? {
    messages.lastIndex { msg in
      guard msg.role == .user else { return false }
      let content = msg.content
      return content.contains("【TODO PLANNING") || content.hasPrefix("/todo ")
        || content.hasPrefix("todo ") || content.contains("todo 測試")
        || content.contains("測試 todo")
    }
  }

  public static func isTodoPlanning(messages: [ChatMessage]) -> Bool {
    guard let idx = lastTodoPlanningIndex(messages: messages) else {
      return false
    }
    let slice = messages[idx...]
    // 若該輪 todo 已經存檔且產生了模型最終訊息，且隨後又有非 todo 的新輸入，則不視為 todo planning
    if hasSavedTodo(messages: Array(slice)) {
      if let lastMsg = messages.last, lastMsg.role == .assistant,
        !hasSavedTodo(messages: [lastMsg])
      {
        return false
      }
    }
    return true
  }

  public static func extractTaskTitle(from prompt: String) -> String {
    if let startQuote = prompt.range(of: "The user wants to plan the following task:\n\"") {
      let rest = prompt[startQuote.upperBound...]
      if let endQuote = rest.range(of: "\"") {
        let extracted = String(rest[..<endQuote.lowerBound]).trimmingCharacters(
          in: .whitespacesAndNewlines)
        if !extracted.isEmpty { return extracted }
      }
    }
    if let startQuote = prompt.range(of: "The user wants to plan the following task:\n") {
      let rest = prompt[startQuote.upperBound...]
      let line =
        rest.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespacesAndNewlines)
        ?? ""
      let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
      if !cleaned.isEmpty { return cleaned }
    }
    for prefix in ["/todo ", "todo "] {
      if let range = prompt.lowercased().range(of: prefix) {
        let after = prompt[range.upperBound...]
        let firstLine =
          after.components(separatedBy: "\n").first?.trimmingCharacters(
            in: .whitespacesAndNewlines) ?? ""
        if !firstLine.isEmpty { return firstLine }
      }
    }
    return "測試任務"
  }

  public static func detectTodoScenario(from prompt: String) -> TodoScenario {
    let lower = prompt.lowercased()
    let hasMulti = lower.contains("複選") || lower.contains("多選") || lower.contains("multi")
    let hasSingle = lower.contains("單選") || lower.contains("single")

    if hasMulti && hasSingle {
      return .both
    } else if hasMulti {
      return .multiSelect
    } else {
      return .singleSelect
    }
  }

  public static func askQuestionCallCount(messages: [ChatMessage]) -> Int {
    messages.reduce(0) { count, msg in
      guard msg.role == .assistant, let calls = msg.toolCalls else { return count }
      return count + calls.filter { $0.name == "ask_question" }.count
    }
  }

  public static func hasSavedTodo(messages: [ChatMessage]) -> Bool {
    messages.contains { msg in
      guard msg.role == .assistant, let calls = msg.toolCalls else { return false }
      return calls.contains { $0.name == "save_todo" }
    }
  }

  private func handleTodoPlanning(
    messages: [ChatMessage],
    lastMessage: ChatMessage
  ) async throws -> ModelResponse {
    guard let todoIndex = Self.lastTodoPlanningIndex(messages: messages) else {
      return .message(Self.helpText)
    }
    let currentSlice = Array(messages[todoIndex...])
    let userPrompt = messages[todoIndex].content
    let taskTitle = Self.extractTaskTitle(from: userPrompt)
    let scenario = Self.detectTodoScenario(from: userPrompt)

    if Self.hasSavedTodo(messages: currentSlice) {
      return .message(
        """
        已為您完成「\(taskTitle)」之需求拷問與架構規劃，並成功儲存至待辦任務清單！
        後續您可隨時輸入 `/todo run \(taskTitle)` 啟動此任務之自主執行。
        """)
    }

    // 若上一筆為 tool 訊息且包含取消或失敗
    if lastMessage.role == .tool {
      let content = lastMessage.content
      if content.contains("Cancelled") || content.contains("Failed to obtain answer") {
        return .message("需求拷問流程已由使用者中斷取消。")
      }
    }

    let askCount = Self.askQuestionCallCount(messages: currentSlice)

    switch askCount {
    case 0:
      // 第 1 輪提問
      switch scenario {
      case .multiSelect:
        return .toolCalls([
          ToolCall(
            name: "ask_question",
            arguments: [
              "question": "請勾選欲為「\(taskTitle)」啟用的功能模組（可複選）：",
              "options": [
                "(Recommended) 核心架構模組",
                "資料庫持久化快取",
                "背景異步監控",
                "除錯與追蹤日誌",
              ],
              "is_multi_select": true,
            ]
          )
        ])
      case .singleSelect, .both:
        return .toolCalls([
          ToolCall(
            name: "ask_question",
            arguments: [
              "question": "請選擇「\(taskTitle)」的核心架構設計方案：",
              "options": [
                "(Recommended) 方案 A：輕量化內建模組設計",
                "方案 B：外部擴充套件架構",
                "方案 C：微服務化設計",
              ],
              "is_multi_select": false,
            ]
          )
        ])
      }

    case 1:
      // 已問過第 1 題
      if scenario == .both {
        // 雙重測試模式：第 2 題改為複選
        return .toolCalls([
          ToolCall(
            name: "ask_question",
            arguments: [
              "question": "核心架構已確認。請勾選欲為「\(taskTitle)」啟用的附屬模組（可複選）：",
              "options": [
                "(Recommended) 效能監控與診斷",
                "異常自動重試機制",
                "詳細除錯追蹤日誌",
              ],
              "is_multi_select": true,
            ]
          )
        ])
      } else {
        // 單選或複選已完成提問，呼叫 save_todo 存入任務
        let answerSummary = lastMessage.role == .tool ? lastMessage.content : "已完成需求決策"
        return .toolCalls([
          ToolCall(
            name: "save_todo",
            arguments: [
              "name": taskTitle,
              "prompt":
                "執行目標：\(taskTitle)\n規劃結果：\(answerSummary)\n請遵循架構拷問決策，以現代 Swift 6 標準規範完成實作並通過完整測試。",
            ]
          )
        ])
      }

    default:
      // 雙題皆已詢問完畢，呼叫 save_todo 存入任務
      return .toolCalls([
        ToolCall(
          name: "save_todo",
          arguments: [
            "name": taskTitle,
            "prompt":
              "執行目標：\(taskTitle)\n已完成單選架構方案與複選附屬模組拷問決策。\n請遵循需求決策，以現代 Swift 6 標準規範完成實作並通過完整測試。",
          ]
        )
      ])
    }
  }
}
