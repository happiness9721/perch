import Foundation
import Testing

@testable import PerchCLI
@testable import PerchCore

@Suite("SlashCommandDispatcher /retry 指令派發與失敗重試測試")
struct SlashCommandDispatcherRetryTests {

  private func setupTestEnvironment() throws -> (
    session: InteractiveSession,
    runner: AgentRunner,
    tempDir: URL,
    cleanup: () -> Void
  ) {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_retry_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let skillRegistry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let context = try ToolContext(workspaceURL: tempDir, skillRegistry: skillRegistry)
    let session = InteractiveSession(
      context: context,
      model: "mock-local",
      reasoning: "standard",
      tracing: false,
      debugLog: false,
      tokens: false,
      contextWindow: 128_000,
      isInteractive: false
    )

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)

    let cleanup: () -> Void = {
      _ = try? FileManager.default.removeItem(at: tempDir)
    }

    return (session, runner, tempDir, cleanup)
  }

  @Test("✅ 無任何未完成或中斷請求時，/retry 回傳 .handled")
  func testRetryWithNoFailedRequestReturnsHandled() async throws {
    let (session, runner, tempDir, cleanup) = try setupTestEnvironment()
    defer { cleanup() }

    let skillRegistry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    #expect(session.lastFailedRequest == nil)

    let result = await SlashCommandDispatcher.dispatch(
      "/retry",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )

    #expect(result == .handled)
  }

  @Test("✅ 存在未完成中斷請求時，/retry 回傳帶有完整原始提示詞與參數之 .executePrompt")
  func testRetryWithFailedRequestReturnsExecutePrompt() async throws {
    let (session, runner, tempDir, cleanup) = try setupTestEnvironment()
    defer { cleanup() }

    let skillRegistry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let dummyData = "test-image".data(using: .utf8) ?? Data()
    let attachment = Attachment(
      relativePath: "image.png",
      absolutePath: tempDir.appendingPathComponent("image.png").path,
      mimeType: "image/png",
      data: dummyData
    )

    let failedRequest = InteractiveSession.PendingRetryRequest(
      prompt: "請分析此圖片架構",
      displayPrompt: "請分析此圖片架構 (附圖)",
      attachments: [attachment],
      isReadOnly: true
    )
    session.recordFailedRequest(failedRequest)

    let result = await SlashCommandDispatcher.dispatch(
      "/retry",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )

    if case .executePrompt(let prompt, let displayPrompt, let isReadOnly, let attachments) = result
    {
      #expect(prompt == "請分析此圖片架構")
      #expect(displayPrompt == "請分析此圖片架構 (附圖)")
      #expect(isReadOnly == true)
      #expect(attachments.count == 1)
      #expect(attachments.first?.relativePath == "image.png")
    } else {
      #expect(Bool(false), "應回傳 .executePrompt")
    }
  }

  @Test("✅ session 重置（/new）會清除 lastFailedRequest")
  func testResetSessionClearsFailedRequest() throws {
    let (session, _, _, cleanup) = try setupTestEnvironment()
    defer { cleanup() }

    session.recordFailedRequest(
      InteractiveSession.PendingRetryRequest(prompt: "測試失敗請求")
    )
    #expect(session.lastFailedRequest != nil)

    session.resetSessionState()
    #expect(session.lastFailedRequest == nil)
  }

  @Test("✅ localizedHelpText 包含 /retry 說明文字")
  func testHelpTextContainsRetry() {
    let helpEn = SlashCommandDispatcher.localizedHelpText(language: "en")
    #expect(helpEn.contains("/retry"))

    let helpZh = SlashCommandDispatcher.localizedHelpText(language: "zh-Hant")
    #expect(helpZh.contains("/retry"))
  }

  @Test("✅ CommandMenu 預設指令清單包含 /retry")
  func testCommandMenuContainsRetry() {
    let commands = CommandMenuState.defaultCommands(for: "zh-Hant")
    let retryItem = commands.first { $0.name == "/retry" }
    #expect(retryItem != nil)
    #expect(retryItem?.insertText == "/retry")
  }
}
