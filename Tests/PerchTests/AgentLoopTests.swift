import Foundation
import Testing

@testable import PerchCore

@Suite("AgentLoop 對話驅動迴圈測試")
struct AgentLoopTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_loop_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    let context = try ToolContext(workspaceURL: tempURL)
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ 完整 AgentLoop：Prompt -> Tool Call -> 沙盒執行 -> 模型回答")
  func testCompleteAgentLoop() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    // 在 workspace 建立測試檔案
    let testFile = context.workspaceURL.appendingPathComponent("hello.txt")
    try "World".write(to: testFile, atomically: true, encoding: .utf8)

    let registry = ToolRegistry.createDefault()
    let model = MockLocalModel()
    let loop = AgentLoop(context: context, registry: registry, client: model)

    final class EventCollector: @unchecked Sendable {
      var items: [String] = []
      let lock = NSLock()
      func add(_ item: String) {
        lock.lock()
        defer { lock.unlock() }
        items.append(item)
      }
    }

    let collector = EventCollector()
    let finalAnswer = try await loop.runTurn(prompt: "view hello.txt") { event in
      collector.add(event.description)
    }

    #expect(!finalAnswer.isEmpty)
    #expect(collector.items.contains { $0.contains("read") })
  }

  @Test("✅ AgentLoop 讀取行範圍時，toolCallStarted 正確帶入 #Lstart-Lend 標示")
  func testAgentLoopReadToolCallWithLineRangeSummary() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("sample.txt")
    try "Line 1\nLine 2\nLine 3\nLine 4\nLine 5".write(
      to: testFile, atomically: true, encoding: .utf8)

    struct CustomReadModel: LLMClient {
      let name = "custom-read-model"
      let contextWindow = 4096
      var latestUsage: TokenUsage? = nil

      func generateResponse(messages: [ChatMessage], tools: [any AgentTool]) async throws
        -> ModelResponse
      {
        if messages.last?.role == .tool {
          return .message("done")
        }
        return .toolCalls([
          ToolCall(name: "read", arguments: ["path": "sample.txt", "start_line": 2, "end_line": 4])
        ])
      }
    }

    final class StartedCollector: @unchecked Sendable {
      var summaries: [String] = []
      let lock = NSLock()
      func add(_ item: String) {
        lock.lock()
        defer { lock.unlock() }
        summaries.append(item)
      }
    }

    let collector = StartedCollector()
    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: CustomReadModel()
    )
    _ = try await loop.runTurn(prompt: "read lines 2 to 4 of sample.txt") { event in
      if case .toolCallStarted(let name, let summary) = event {
        collector.add("\(name): \(summary)")
      }
    }

    #expect(collector.summaries == ["read: sample.txt#L2-L4"])
  }

  @Test("✅ /new 重置對話：resetConversation 僅保留 system prompt")
  func testResetConversationKeepsSystemPrompt() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let registry = ToolRegistry.createDefault()
    let model = MockLocalModel()
    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: model,
      systemPrompt: "You are a helpful assistant."
    )

    #expect(await loop.messages.count == 1)
    #expect(await loop.messages[0].role == .system)

    // 執行一輪對話產生訊息
    _ = try await loop.runTurn(prompt: "Hello") { _ in }
    #expect(await loop.messages.count > 1)

    // 重置對話
    await loop.resetConversation()
    #expect(await loop.messages.count == 1)
    #expect(await loop.messages[0].role == .system)
    #expect(await loop.messages[0].content == "You are a helpful assistant.")
    #expect(await loop.cumulativeUsage.totalTokens == 0)
  }

  @Test("✅ /new 重置對話：無 system prompt 時清空全部訊息")
  func testResetConversationWithoutSystemPrompt() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let registry = ToolRegistry.createDefault()
    let model = MockLocalModel()
    let loop = AgentLoop(context: context, registry: registry, client: model)

    _ = try await loop.runTurn(prompt: "Hello") { _ in }
    #expect(await loop.messages.count > 1)

    await loop.resetConversation()
    #expect(await loop.messages.isEmpty)
  }

  @Test("✅ summarizeConversation：有對話時回傳摘要，無非系統訊息時回傳 nil")
  func testSummarizeConversation() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: MockLocalModel(),
      systemPrompt: "System instruction"
    )

    // 空對話（僅有 system prompt）：回傳 nil
    let emptySummary = try await loop.summarizeConversation()
    #expect(emptySummary == nil)

    // 進行一輪對話產生 user / assistant 訊息
    _ = try await loop.runTurn(prompt: "討論 SafePathResolver 重構方針") { _ in }
    #expect(await loop.messages.count > 1)

    // 進行總結
    let summary = try await loop.summarizeConversation()
    #expect(summary != nil)
    #expect(summary?.contains("前次對話摘要") == true)
  }

  @Test("✅ 參照 Pi 設定預設 maxSteps 為 100 確保長時間自主執行不被中斷")
  func testDefaultMaxStepsIs100() throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: MockLocalModel()
    )
    #expect(loop.maxSteps == 100)
  }

  @Test("✅ updateClient 可動態切換模型並完整保留既有對話紀錄與 System Prompt")
  func testUpdateClientPreservesConversationHistory() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    struct SecondaryMockModel: LLMClient {
      let name = "SecondaryMock"
      func generateResponse(messages: [ChatMessage], tools: [any AgentTool]) async throws
        -> ModelResponse
      {
        .message("Response from SecondaryMock (history count: \(messages.count))")
      }
    }

    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: MockLocalModel(),
      systemPrompt: "Keep this system prompt"
    )

    _ = try await loop.runTurn(prompt: "First turn") { _ in }
    let countAfterFirstTurn = await loop.messages.count
    #expect(countAfterFirstTurn == 3)  // system + user + assistant

    await loop.updateClient(SecondaryMockModel())
    #expect(await loop.client.name == "SecondaryMock")
    #expect(await loop.messages.count == countAfterFirstTurn)

    let secondReply = try await loop.runTurn(prompt: "Second turn") { _ in }
    #expect(secondReply.contains("SecondaryMock"))
    #expect(await loop.messages.count == 5)
    #expect(await loop.messages.first?.content == "Keep this system prompt")
  }

  @Test("✅ 單次工具呼叫在 DebugLogger 中僅記錄一次 Tool call finished")
  func testToolCallFinishedLoggedExactlyOnce() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("note.txt")
    try "Note content".write(to: testFile, atomically: true, encoding: .utf8)

    let debugLogger = DebugLogger(workspaceURL: tempURL, isEnabled: true)

    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: MockLocalModel(),
      debugLogger: debugLogger
    )

    _ = try await loop.runTurn(prompt: "view note.txt") { _ in }

    let content = try String(contentsOf: debugLogger.sessionLogURL, encoding: .utf8)
    let entries = content.components(separatedBy: "\n")
    let finishedEntries = entries.filter { $0.contains("Tool call finished: read") }
    #expect(finishedEntries.count == 1)
  }

  @Test("✅ AgentLoop 讀取 skill:// 時於 toolCallFinished 事件中帶有 skillName")
  func testAgentLoopEmitsSkillNameOnSkillRead() async throws {
    let (_, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    // 建立 skills 目錄與技能檔案
    let skillDir = tempURL.appendingPathComponent(".agents/skills/git-commit")
    try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
    let skillFile = skillDir.appendingPathComponent("SKILL.md")
    try """
    ---
    name: git-commit
    description: Git commit workflow
    ---
    Git workflow details
    """.write(to: skillFile, atomically: true, encoding: .utf8)

    let skillRegistry = SkillRegistry(workspaceURL: tempURL)
    let testContext = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true,
      skillRegistry: skillRegistry
    )

    let registry = ToolRegistry.createDefault()
    let model = MockLocalModel()
    let loop = AgentLoop(context: testContext, registry: registry, client: model)

    final class Box: @unchecked Sendable {
      var skillName: String?
      var success: Bool?
    }
    let box = Box()

    _ = try await loop.runTurn(prompt: "view skill://git-commit") { event in
      if case .toolCallFinished(let name, let success, _, _, _, let skillName) = event,
        name == "read"
      {
        box.skillName = skillName
        box.success = success
      }
    }

    #expect(box.skillName == "git-commit")
    #expect(box.success == true)
  }
}
