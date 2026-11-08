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
      #expect(calls[0].arguments["command"] as? String == "ls -la")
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

    // 測試 write 意圖
    let res3 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "write test.txt Hello World")],
      tools: tools
    )
    if case .toolCalls(let calls) = res3 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "write")
      #expect(calls[0].arguments["path"] as? String == "test.txt")
      #expect(calls[0].arguments["content"] as? String == "Hello World")
    } else {
      Issue.record("Expected toolCalls response for write")
    }

    // 測試 edit 意圖
    let res4 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "edit test.txt old new")],
      tools: tools
    )
    if case .toolCalls(let calls) = res4 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "edit")
      #expect(calls[0].arguments["path"] as? String == "test.txt")
      #expect(calls[0].arguments["target"] as? String == "old")
      #expect(calls[0].arguments["replacement"] as? String == "new")
    } else {
      Issue.record("Expected toolCalls response for edit")
    }

    // 測試自訂 bash 意圖
    let res5 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "bash git status")],
      tools: tools
    )
    if case .toolCalls(let calls) = res5 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "bash")
      #expect(calls[0].arguments["command"] as? String == "git status")
    } else {
      Issue.record("Expected toolCalls response for bash")
    }
  }

  @Test("✅ 模擬較長時間之 Thinking 思考延遲")
  func testThinkingDelay() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let clock = ContinuousClock()
    let start = clock.now
    let res = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "think 0.05")],
      tools: tools
    )
    let elapsed = clock.now - start

    #expect(elapsed.milliseconds >= 30)
    if case .message(let text) = res {
      #expect(text.contains("思考完成"))
      #expect(text.contains("0.1") || text.contains("0.05") || text.contains("秒"))
    } else {
      Issue.record("Expected message response for thinking")
    }
  }

  @Test("✅ 模擬透過 bash tool 執行較久之單一指令")
  func testSlowBashToolCommand() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let res = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "slow bash 3")],
      tools: tools
    )

    if case .toolCalls(let calls) = res {
      #expect(calls.count == 1)
      let first = calls[0]
      #expect(first.name == "bash")
      let cmd = first.arguments["command"] as? String ?? ""
      #expect(cmd.contains("sleep 3"))
      #expect(cmd.contains("長時間任務"))
    } else {
      Issue.record("Expected toolCalls response for slow bash")
    }
  }

  @Test("✅ 模擬一次回傳多個 tools call 且亦執行較久")
  func testMultipleSlowToolCalls() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let res = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "multi slow 2")],
      tools: tools
    )

    if case .toolCalls(let calls) = res {
      #expect(calls.count == 3)
      for (idx, call) in calls.enumerated() {
        #expect(call.name == "bash")
        let cmd = call.arguments["command"] as? String ?? ""
        #expect(cmd.contains("sleep 2"))
        #expect(cmd.contains("步驟 \(idx + 1)/3"))
      }
    } else {
      Issue.record("Expected toolCalls response for multi slow")
    }
  }

  @Test("✅ 模型說明與幫助字串包含所有可用功能且能正確查詢")
  func testHelpTextAndCommandDiscovery() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // 驗證靜態說明字串包含所有功能指示
    let help = MockLocalModel.helpText
    #expect(help.contains("think"))
    #expect(help.contains("slow bash"))
    #expect(help.contains("multi slow"))
    #expect(help.contains("list"))
    #expect(help.contains("read"))
    #expect(help.contains("write"))
    #expect(help.contains("edit"))
    #expect(help.contains("bash"))
    #expect(help.contains("summarize"))

    // 測試輸入 help 關鍵字
    let resHelp = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "help")],
      tools: tools
    )
    if case .message(let text) = resHelp {
      #expect(text.contains("MockLocalModel 本地測試模型功能指南"))
      #expect(text.contains("multi slow"))
      #expect(text.contains("slow bash"))
    } else {
      Issue.record("Expected help message")
    }

    // 測試空對話回傳歡迎詞與幫助字串
    let resEmpty = try await model.generateResponse(messages: [], tools: tools)
    if case .message(let text) = resEmpty {
      #expect(text.contains("MockLocalModel"))
      #expect(text.contains("功能指南"))
    } else {
      Issue.record("Expected welcome with help")
    }

    // 測試未匹配指令回傳確認與幫助字串
    let resUnknown = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "Hello Antigravity")],
      tools: tools
    )
    if case .message(let text) = resUnknown {
      #expect(text.contains("收到指令：「Hello Antigravity」"))
      #expect(text.contains("功能指南"))
      #expect(text.contains("think"))
    } else {
      Issue.record("Expected unknown command to return helpText")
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
