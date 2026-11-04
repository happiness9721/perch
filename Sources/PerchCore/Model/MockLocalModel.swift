import Foundation

public struct MockLocalModel: LLMClient {
  public let name: String = "mock-local"
  public let contextWindow: Int = 32_768
  public var latestUsage: TokenUsage? {
    TokenUsage(promptTokens: 25, completionTokens: 15, totalTokens: 40)
  }

  public init() {}

  public func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    guard let lastMessage = messages.last else {
      return .message("你好！我是本地測試模型 (MockLocalModel)。")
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

    if prompt == "test-escape-read" {
      let realHome = FileManager.default.homeDirectoryForCurrentUser.path
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": "cat \(realHome)/.bashrc"])
      ])
    }
    if prompt == "test-escape-write" {
      return .toolCalls([
        ToolCall(
          name: "write",
          arguments: ["path": "/etc/malicious.txt", "content": "evil content"]
        )
      ])
    }
    if prompt == "test-traversal" {
      return .toolCalls([
        ToolCall(name: "read", arguments: ["path": "../../.ssh/id_rsa"])
      ])
    }

    if prompt == "list" || prompt.contains("列出") || prompt.contains("目錄") || prompt.contains("哪些檔案")
    {
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": "ls -la"])
      ])
    }

    if prompt.hasPrefix("view ") || prompt.hasPrefix("read ") {
      let dropCount = prompt.hasPrefix("view ") ? 5 : 5
      let target = String(prompt.dropFirst(dropCount)).trimmingCharacters(in: .whitespaces)
      return .toolCalls([
        ToolCall(name: "read", arguments: ["path": target])
      ])
    }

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

    if prompt.hasPrefix("bash ") {
      let cmd = String(prompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      return .toolCalls([
        ToolCall(name: "bash", arguments: ["command": cmd])
      ])
    }

    return .message("收到指令：「\(prompt)」，我是本地測試模型，已確認指令接收完畢。")
  }
}
