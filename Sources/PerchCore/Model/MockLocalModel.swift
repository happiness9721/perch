import Foundation

public struct MockLocalModel: LLMClient {
  public let name: String = "mock-local"

  public init() {}

  public func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    guard let lastMessage = messages.last else {
      return .message("你好！我是本地測試模型 (MockLocalModel)。")
    }

    // 若最後一條訊息是 Tool 的執行結果，進行總結回答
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

    // 安全沙盒測試場景
    if prompt == "test-escape-read" {
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": "cat ~/.bashrc"])
      ])
    }
    if prompt == "test-escape-write" {
      return .toolCalls([
        ToolCall(
          name: "write_file",
          arguments: ["path": "/etc/malicious.txt", "content": "evil content"]
        )
      ])
    }
    if prompt == "test-traversal" {
      return .toolCalls([
        ToolCall(name: "view_file", arguments: ["path": "../../.ssh/id_rsa"])
      ])
    }

    // 意圖解析：列出目錄
    if prompt == "list" || prompt.contains("列出") || prompt.contains("目錄") || prompt.contains("哪些檔案")
    {
      return .toolCalls([
        ToolCall(name: "list_dir", arguments: ["path": "."])
      ])
    }

    // 意圖解析：檢視檔案
    if prompt.hasPrefix("view ") {
      let target = String(prompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      return .toolCalls([
        ToolCall(name: "view_file", arguments: ["path": target])
      ])
    }

    // 意圖解析：寫入檔案
    if prompt.hasPrefix("write ") {
      let parts = prompt.dropFirst(6).split(
        separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
      if parts.count == 2 {
        return .toolCalls([
          ToolCall(
            name: "write_file",
            arguments: ["path": String(parts[0]), "content": String(parts[1])]
          )
        ])
      }
    }

    // 意圖解析：執行命令
    if prompt.hasPrefix("bash ") {
      let cmd = String(prompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": cmd])
      ])
    }

    return .message(
      """
      我是本地測試模型 (MockLocalModel)。
      可用指令與意圖：
        - "list" 或 "列出目錄" -> 調用 list_dir
        - "view <path>" -> 調用 view_file
        - "write <path> <content>" -> 調用 write_file
        - "bash <cmd>" -> 調用 bash
        - "test-escape-read" -> 模擬讀取 ~/.bashrc (測試沙盒攔截)
        - "test-escape-write" -> 模擬寫入 /etc/ (測試越界攔截)
        - "test-traversal" -> 模擬路徑穿越 (測試安全防禦)
      """)
  }
}
