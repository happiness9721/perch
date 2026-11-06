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

  @Test("🛡️ 安全攔截測試：惡意 Tool Call 被沙盒攔截並正確將錯誤反饋給模型")
  func testSecurityInterceptionInLoop() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let registry = ToolRegistry.createDefault()
    let model = MockLocalModel()
    let loop = AgentLoop(context: context, registry: registry, client: model)

    let finalAnswer = try await loop.runTurn(prompt: "test-escape-read") { _ in }
    #expect(
      finalAnswer.contains("攔截") || finalAnswer.contains("阻擋") || finalAnswer.contains("Error"))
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
}
