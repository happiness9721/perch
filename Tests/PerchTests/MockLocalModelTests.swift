import Foundation
import Testing

@testable import PerchCore

@Suite("MockLocalModel 本地測試模型測試")
struct MockLocalModelTests {

  @Test("✅ 識別一般自然語言發起對應 Tool Call")
  func testIntentToToolCall() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // 測試 list 意圖
    let res1 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "請幫我列出專案目錄")],
      tools: tools
    )
    if case .toolCalls(let calls) = res1 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "bash")
    } else {
      Issue.record("Expected toolCalls response")
    }

    // 測試 view / read 意圖
    let res2 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "read Package.swift")],
      tools: tools
    )
    if case .toolCalls(let calls) = res2 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "read")
      #expect(calls[0].arguments["path"] as? String == "Package.swift")
    } else {
      Issue.record("Expected toolCalls response")
    }
  }

  @Test("✅ 支援內建安全測試指令 (test-escape-read, test-escape-write)")
  func testSecurityScenarios() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let resEscape = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "test-escape-read")],
      tools: tools
    )
    if case .toolCalls(let calls) = resEscape {
      #expect(calls.count == 1)
      #expect(calls[0].name == "bash")
      #expect((calls[0].arguments["command"] as? String)?.contains(".bashrc") == true)
    } else {
      Issue.record("Expected toolCalls response")
    }
  }

  @Test("✅ 收到 Tool 執行結果後能輸出總結文字回答")
  func testSummarizeToolResult() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let history: [ChatMessage] = [
      ChatMessage(role: .user, content: "list"),
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [ToolCall(id: "c1", name: "bash", arguments: ["command": "ls -la"])]
      ),
      ChatMessage(role: .tool, content: "[FILE] Package.swift\n[DIR] Sources", toolCallId: "c1"),
    ]

    let response = try await model.generateResponse(messages: history, tools: tools)
    if case .message(let text) = response {
      #expect(!text.isEmpty)
      #expect(text.contains("Package.swift") || text.contains("已完成"))
    } else {
      Issue.record("Expected message response")
    }
  }
}
