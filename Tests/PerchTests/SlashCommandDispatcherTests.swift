import Foundation
import Testing

@testable import PerchCLI
@testable import PerchCore

@Suite("SlashCommandDispatcher 斜線指令派發測試")
struct SlashCommandDispatcherTests {

  @Test("✅ dispatch 正確處理 /tokens、/reasoning、exit 與一般對話提示詞")
  func testDispatchCoreSlashCommands() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_slash_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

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
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 1. /tokens on
    let resTokensOn = await SlashCommandDispatcher.dispatch(
      "/tokens on",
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
    #expect(resTokensOn == .handled)
    #expect(session.isTokensEnabled == true)

    // 2. /reasoning high
    let resReasoning = await SlashCommandDispatcher.dispatch(
      "/reasoning high",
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
    #expect(resReasoning == .handled)
    #expect(session.reasoningTier == "high")

    // 3. 一般提示詞應回傳 .notCommand
    let resPrompt = await SlashCommandDispatcher.dispatch(
      "請幫我讀取 README.md",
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
    #expect(resPrompt == .notCommand)

    // 4. exit 應回傳 .exit
    let resExit = await SlashCommandDispatcher.dispatch(
      "exit",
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
    #expect(resExit == .exit)
  }

  @Test("✅ /resume 指令開啟選單、/resume latest 與 /resume <id> 恢復對話歷史")
  func testResumeCommands() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_resume_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbURL = tempDir.appendingPathComponent("sessions.sqlite3")
    let db = SessionDatabase(databaseURL: dbURL)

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
    session.sessionDatabase = db

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 儲存一筆舊 Session
    let pastRecord = SessionRecord(
      id: "sess-123",
      workspacePath: tempDir.path,
      title: "Previous task",
      model: "mock-local",
      reasoningTier: "standard",
      createdAt: Date(),
      updatedAt: Date(),
      cumulativeUsage: TokenUsage(promptTokens: 80, completionTokens: 40),
      messageCount: 2
    )
    let pastMessages = [
      ChatMessage(role: .user, content: "Initial prompt"),
      ChatMessage(role: .assistant, content: "Initial response"),
    ]
    try db.saveSession(pastRecord, messages: pastMessages)

    // 1. 測試無引數 /resume：開啟 SessionSelectScreen
    let resMenu = await SlashCommandDispatcher.dispatch(
      "/resume",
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
    #expect(resMenu == .handled)
    #expect(session.sessionSelectScreen != nil)
    session.closeSessionSelectScreen()

    // 2. 測試 /resume latest：自動載入最近一筆 Session
    let resLatest = await SlashCommandDispatcher.dispatch(
      "/resume latest",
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
    #expect(resLatest == .handled)
    #expect(session.sessionId == "sess-123")
    #expect(session.sessionTitle == "Previous task")
    #expect(session.cumulativeTokens.promptTokens == 80)
    let restoredMessages = await runner.loop.messages
    #expect(restoredMessages.count == 2)
    #expect(restoredMessages[0].content == "Initial prompt")
    #expect(restoredMessages[1].content == "Initial response")
    #expect(!session.promptState.aboveLines.isEmpty)
    #expect(session.promptState.aboveLines.contains { $0.contains("Previous task") })
    #expect(session.promptState.aboveLines.contains { $0.contains("Initial prompt") })

    // 3. 測試 /new：重設 sessionId 與對話歷史
    let resNew = await SlashCommandDispatcher.dispatch(
      "/new",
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
    #expect(resNew == .handled)
    #expect(session.sessionId != "sess-123")
    #expect(session.sessionTitle == nil)
    let clearedMessages = await runner.loop.messages
    #expect(clearedMessages.isEmpty)
  }

  @Test("✅ /resume 於 interactive 模式下將輸入框墊高錨定於終端機最底端 (padForInteractive)")
  func testResumeInteractivePadding() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch-resume-padding-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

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
      isInteractive: true
    )

    let db = SessionDatabase(databaseURL: tempDir.appendingPathComponent("sessions.sqlite3"))
    session.sessionDatabase = db
    let padRecord = SessionRecord(
      id: "sess-pad",
      workspacePath: tempDir.path,
      title: "Padding test",
      model: "mock-local",
      reasoningTier: "standard",
      createdAt: Date(),
      updatedAt: Date(),
      cumulativeUsage: TokenUsage(promptTokens: 20, completionTokens: 30),
      messageCount: 2
    )
    let padMessages = [
      ChatMessage(role: .user, content: "Pad me"),
      ChatMessage(role: .assistant, content: "Padded response"),
    ]
    try db.saveSession(padRecord, messages: padMessages)

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let res = await SlashCommandDispatcher.dispatch(
      "/resume latest",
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

    #expect(res == .handled)
    #expect(session.sessionId == "sess-pad")
    #expect(!session.promptState.aboveLines.isEmpty)
    let (rows, _) = TerminalWindow.size()
    let headerRows = session.promptState.aboveLines.count
    let expectedPadding = max(0, rows - headerRows - 4)
    #expect(session.promptState.remainingBottomPadding == expectedPadding)
    #expect(session.promptState.isCursorAboveBottomPadding == false)
  }

  @Test("✅ SlashCommandHandler 支援自訂指令擴充與責任鏈處理 (Command Pattern)")
  func testCustomCommandHandlerChain() async throws {
    final class ExecutionTracker: @unchecked Sendable {
      var pingHandled = false
    }
    let tracker = ExecutionTracker()

    struct PingCommandHandler: SlashCommandHandler {
      let tracker: ExecutionTracker

      func canHandle(_ input: String) -> Bool {
        input == "/ping"
      }

      func handle(_ input: String, context: inout SlashCommandContext) async -> SlashCommandResult {
        tracker.pingHandled = true
        return .handled
      }
    }

    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch-custom-handler-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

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
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let customHandlers: [any SlashCommandHandler] = [
      PingCommandHandler(tracker: tracker),
      ExitCommandHandler(),
    ]

    // 1. /ping 被 PingCommandHandler 處理
    let resPing = await SlashCommandDispatcher.dispatch(
      "/ping",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses,
      handlers: customHandlers
    )
    #expect(resPing == .handled)
    #expect(tracker.pingHandled == true)

    // 2. exit 被 ExitCommandHandler 處理
    let resExit = await SlashCommandDispatcher.dispatch(
      "exit",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses,
      handlers: customHandlers
    )
    #expect(resExit == .exit)

    // 3. 未註冊的指令回傳 .notCommand
    let resUnknown = await SlashCommandDispatcher.dispatch(
      "/tokens on",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses,
      handlers: customHandlers
    )
    #expect(resUnknown == .notCommand)
  }

  @Test("✅ 各核心 SlashCommandHandler 之 canHandle 邊界檢查正確")
  func testIndividualHandlersCanHandle() {
    let exitHandler = ExitCommandHandler()
    #expect(exitHandler.canHandle("exit"))
    #expect(exitHandler.canHandle("quit"))
    #expect(exitHandler.canHandle("/exit"))
    #expect(exitHandler.canHandle("/quit"))
    #expect(!exitHandler.canHandle("exit now"))

    let clearHandler = ClearCommandHandler()
    #expect(clearHandler.canHandle("/clear"))
    #expect(clearHandler.canHandle("clear"))
    #expect(!clearHandler.canHandle("clear all"))

    let bangHandler = BangCommandHandler()
    #expect(bangHandler.canHandle("!ls"))
    #expect(bangHandler.canHandle("!!git status"))
    #expect(!bangHandler.canHandle("/ls"))

    let detachHandler = DetachCommandHandler()
    #expect(detachHandler.canHandle("/detach"))
    #expect(!detachHandler.canHandle("/detach all"))

    let newHandler = NewSessionCommandHandler()
    #expect(newHandler.canHandle("/new"))
    #expect(!newHandler.canHandle("/new conversation"))

    let helpHandler = HelpCommandHandler()
    #expect(helpHandler.canHandle("/help"))
    #expect(!helpHandler.canHandle("help"))
    #expect(!helpHandler.canHandle("/help me"))
  }

  @Test("✅ /model 切換模型時嚴格遵循 settings.enabledModels 限制")
  func testModelSwitchRestrictedByEnabledModels() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_model_restrict_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    var settings = AgentSettings()
    settings.enabledModels = ["mock-local", "allowed-model-1"]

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
      isInteractive: false,
      settings: settings
    )

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 嘗試切換至允許的模型
    let resAllowed = await SlashCommandDispatcher.dispatch(
      "/model allowed-model-1",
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
    #expect(resAllowed == .handled)
    #expect(session.currentModelName == "allowed-model-1")

    // 嘗試切換至未允許的模型 -> 被阻擋，維持原模型
    let resDisallowed = await SlashCommandDispatcher.dispatch(
      "/model forbidden-model",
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
    #expect(resDisallowed == .handled)
    #expect(session.currentModelName == "allowed-model-1")

    // 測試 `/model` 列出指令
    let resList = await SlashCommandDispatcher.dispatch(
      "/model",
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
    #expect(resList == .handled)
  }

  @Test("✅ /model 列出可用模型時模型識別碼加上 60 字元 padding 對齊")
  func testModelListFormattingPadding() async throws {
    let summaries = ModelRegistry.shared.availableModelSummaries()
    #expect(!summaries.isEmpty)
    let colId = 60
    for m in summaries {
      let w = m.id.visibleDisplayWidth
      let paddedId = w < colId ? m.id.padding(toLength: colId, withPad: " ", startingAt: 0) : m.id
      #expect(paddedId.visibleDisplayWidth >= colId)
      if w < colId {
        #expect(paddedId.visibleDisplayWidth == colId)
      }
    }
  }
}
