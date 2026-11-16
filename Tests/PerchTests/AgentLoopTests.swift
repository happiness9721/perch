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
    let sessionDir = SQLiteStorage.workspaceSessionDirectory(for: url)
    try? FileManager.default.removeItem(at: sessionDir)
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

    let debugLogger = DebugLogger(workspaceURL: tempURL, isEnabled: true, homeURL: tempURL)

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

  @Test("✅ 當模型同時回傳 message.content 與 tool_calls 時：先輸出 content 再處理 tool_calls")
  func testSimultaneousContentAndToolCallsExecutionOrder() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("sample.txt")
    try "sample content".write(to: testFile, atomically: true, encoding: .utf8)

    struct DualResponseModel: LLMClient {
      let name = "dual-response-model"
      let contextWindow = 4096
      var latestUsage: TokenUsage? = nil

      func generateResponse(messages: [ChatMessage], tools: [any AgentTool]) async throws
        -> ModelResponse
      {
        if messages.last?.role == .tool {
          return .message("全部處理完畢！")
        }
        return ModelResponse(
          content: "正在為您讀取檔案 sample.txt...",
          toolCalls: [
            ToolCall(name: "read", arguments: ["path": "sample.txt"])
          ]
        )
      }
    }

    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: DualResponseModel())

    final class OrderCollector: @unchecked Sendable {
      var eventOrder: [String] = []
      let lock = NSLock()
      func add(_ item: String) {
        lock.lock()
        defer { lock.unlock() }
        eventOrder.append(item)
      }
    }

    let collector = OrderCollector()
    let finalAnswer = try await loop.runTurn(prompt: "read sample.txt") { event in
      switch event {
      case .assistantMessage(let msg):
        collector.add("msg: \(msg)")
      case .toolCallStarted(let name, _):
        collector.add("toolStart: \(name)")
      case .toolCallFinished(let name, _, _, _, _, _):
        collector.add("toolFinish: \(name)")
      default:
        break
      }
    }

    #expect(finalAnswer == "全部處理完畢！")

    // 驗證步驟 1 先輸出 content，步驟 2 再開始處理 tool_calls
    #expect(collector.eventOrder.count >= 4)
    #expect(collector.eventOrder[0] == "msg: 正在為您讀取檔案 sample.txt...")
    #expect(collector.eventOrder[1] == "toolStart: read")
    #expect(collector.eventOrder[2] == "toolFinish: read")
    #expect(collector.eventOrder[3] == "msg: 全部處理完畢！")

    // 驗證存入 messages 中的 assistant 訊息包含正確的 content 與 toolCalls
    let assistantMsg = await loop.messages.first { $0.role == .assistant && $0.toolCalls != nil }
    let foundMsg = try #require(assistantMsg)
    #expect(foundMsg.content == "正在為您讀取檔案 sample.txt...")
    #expect(foundMsg.toolCalls?.count == 1)
  }

  @Test("✅ rollbackLastTurn：無上一輪紀錄時回傳 false；執行一輪後可回滾至該輪前狀態且不可重複回滾")
  func testRollbackLastTurn() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: MockLocalModel(),
      systemPrompt: "System prompt"
    )

    // 尚未執行任何輪次前，rollbackLastTurn 應回傳 false
    #expect(await loop.rollbackLastTurn() == false)
    #expect(await loop.messages.count == 1)

    _ = try await loop.runTurn(prompt: "First turn") { _ in }
    #expect(await loop.messages.count == 3)

    _ = try await loop.runTurn(prompt: "Second turn") { _ in }
    #expect(await loop.messages.count == 5)

    // 回滾最後一輪，應回到第一輪結束後的狀態
    let rolledBack = await loop.rollbackLastTurn()
    #expect(rolledBack == true)
    #expect(await loop.messages.count == 3)
    #expect(await loop.messages.last?.role == .assistant)

    // 已清除 previousTurnMessagesCount，再次回滾應回傳 false
    #expect(await loop.rollbackLastTurn() == false)
    #expect(await loop.messages.count == 3)
  }

  @Test("✅ restoreConversation：正確替換、插入與移除 system prompt 並保留累積 TokenUsage")
  func testRestoreConversation() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let loop = AgentLoop(
      context: context,
      registry: ToolRegistry.createDefault(),
      client: MockLocalModel()
    )

    let savedUsage = TokenUsage(promptTokens: 120, completionTokens: 45, cachedTokens: 30)

    // 1. 原訊息已有 system，傳入新的 systemPrompt 應覆寫第 0 筆
    await loop.restoreConversation(
      messages: [
        ChatMessage(role: .system, content: "Old system"),
        ChatMessage(role: .user, content: "Hello"),
        ChatMessage(role: .assistant, content: "Hi"),
      ],
      cumulativeUsage: savedUsage,
      systemPrompt: "New system"
    )
    let restored1 = await loop.messages
    #expect(restored1.count == 3)
    #expect(restored1.first?.role == .system)
    #expect(restored1.first?.content == "New system")
    #expect(await loop.cumulativeUsage == savedUsage)
    #expect(await loop.latestTurnUsage == nil)
    #expect(await loop.rollbackLastTurn() == false)

    // 2. 原訊息無 system，傳入新的 systemPrompt 應插入於索引 0
    await loop.restoreConversation(
      messages: [
        ChatMessage(role: .user, content: "Question")
      ],
      cumulativeUsage: savedUsage,
      systemPrompt: "Inserted system"
    )
    let restored2 = await loop.messages
    #expect(restored2.count == 2)
    #expect(restored2[0].role == .system)
    #expect(restored2[0].content == "Inserted system")
    #expect(restored2[1].content == "Question")

    // 3. 原訊息有 system，傳入 nil 或空字串時應移除原 system 訊息
    await loop.restoreConversation(
      messages: [
        ChatMessage(role: .system, content: "Old system"),
        ChatMessage(role: .user, content: "Keep me"),
      ],
      cumulativeUsage: TokenUsage(),
      systemPrompt: nil
    )
    let restored3 = await loop.messages
    #expect(restored3.count == 1)
    #expect(restored3[0].role == .user)
    #expect(restored3[0].content == "Keep me")
  }
}
