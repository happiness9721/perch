import Foundation

public struct MockLocalModel: LLMClient {
  public let name: String = "mock-local"
  public let contextWindow: Int = 32_768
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

    4. 其他對話模擬：
       - summarize / 總結：回傳前次對話歷程摘要
       - help / 說明 / ?：顯示此幫助說明字串
    """

  public init() {}

  public func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    guard let lastMessage = messages.last else {
      return .message("你好！我是本地測試模型 (MockLocalModel)。\n\n\(Self.helpText)")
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
    if lower == "help" || lower == "/help" || lower == "?" || lower == "說明" || lower == "幫助"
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
}
