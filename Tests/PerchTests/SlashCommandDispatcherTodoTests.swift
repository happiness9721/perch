import Foundation
import Testing

@testable import PerchCLI
@testable import PerchCore

@Suite("SlashCommandDispatcher /todo 指令派發測試")
struct SlashCommandDispatcherTodoTests {

  private func setupTestEnvironment() throws -> (
    session: InteractiveSession,
    runner: AgentRunner,
    workspaceURL: URL,
    skillRegistry: SkillRegistry,
    mcpManager: MCPManager,
    cleanup: () -> Void
  ) {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_todo_dispatch_test_\(UUID().uuidString)")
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
    session.todoDatabase = TodoDatabase(
      databaseURL: tempDir.appendingPathComponent("todos.sqlite3"))
    session.sessionDatabase = SessionDatabase(
      databaseURL: tempDir.appendingPathComponent("sessions.sqlite3"))

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault(additionalTools: ToolRegistry.defaultInteractiveTools)
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)
    let mcpManager = MCPManager()

    let cleanup: () -> Void = {
      _ = try? FileManager.default.removeItem(at: tempDir)
      let sessionDir = SQLiteStorage.workspaceSessionDirectory(for: tempDir)
      _ = try? FileManager.default.removeItem(at: sessionDir)
    }

    return (session, runner, tempDir, skillRegistry, mcpManager, cleanup)
  }

  @Test("✅ /todo 於無任務時列出空提示，有任務時列出清單")
  func testTodoListCommands() async throws {
    let (session, runner, tempDir, skillRegistry, mcpManager, cleanup) =
      try setupTestEnvironment()
    defer { cleanup() }

    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 1. 空清單
    let resEmpty = await SlashCommandDispatcher.dispatch(
      "/todo",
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
    #expect(resEmpty == .handled)

    // 2. 存入一個任務後測試 /todo list
    try session.todoDatabase.saveTodo(
      name: "任務一",
      prompt: "執行任務一提示詞",
      workspacePath: tempDir.path
    )
    defer { session.todoDatabase.deleteTodo(name: "任務一", workspacePath: tempDir.path) }

    let resList = await SlashCommandDispatcher.dispatch(
      "/todo list",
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

  @Test("✅ /todo [要做的事項] 回傳包含 grill-me 拷問規則之 .executePrompt")
  func testTodoGrillMeInitiation() async throws {
    let (session, runner, tempDir, skillRegistry, mcpManager, cleanup) =
      try setupTestEnvironment()
    defer { cleanup() }

    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let result = await SlashCommandDispatcher.dispatch(
      "/todo 重構 SafePathResolver 模組",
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

    if case .executePrompt(let prompt, let displayPrompt, let isReadOnly, _) = result {
      #expect(displayPrompt == "/todo 重構 SafePathResolver 模組")
      #expect(isReadOnly == true)
      #expect(prompt.contains("TODO PLANNING MODE"))
      #expect(prompt.contains("重構 SafePathResolver 模組"))
      #expect(prompt.contains("ask_question"))
      #expect(prompt.contains("save_todo"))
    } else {
      #expect(Bool(false), "應回傳 .executePrompt")
    }
  }

  @Test("✅ /todo 於既有對話中啟動時，先總結前次對話、重置對話歷程並帶入全新拷問規劃")
  func testTodoWithExistingConversationSummarizesAndResets() async throws {
    let (session, runner, tempDir, skillRegistry, mcpManager, cleanup) =
      try setupTestEnvironment()
    defer { cleanup() }

    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 先執行一輪對話建立歷史紀錄
    _ = try await runner.loop.runTurn(prompt: "請說明 SafePathResolver 的運作原理") { _ in }
    #expect(await runner.loop.messages.count > 1)
    let initialSessionId = session.sessionId

    // 啟動 /todo
    let result = await SlashCommandDispatcher.dispatch(
      "/todo 實作深層符號連結檢查",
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

    if case .executePrompt(let prompt, let displayPrompt, let isReadOnly, _) = result {
      #expect(displayPrompt == "/todo 實作深層符號連結檢查")
      #expect(isReadOnly == true)
      #expect(prompt.contains("TODO PLANNING MODE"))
      #expect(prompt.contains("實作深層符號連結檢查"))
      #expect(prompt.contains("PREVIOUS CONVERSATION CONTEXT SUMMARY"))
      #expect(prompt.contains("前次對話摘要"))
      #expect(prompt.contains("ask_question"))
      #expect(prompt.contains("save_todo"))

      // 驗證已重置為全新對話歷史（僅剩 system prompt）與更新 session ID
      let currentMessages = await runner.loop.messages
      #expect(currentMessages.count <= 1)
      #expect(session.sessionId != initialSessionId)
    } else {
      #expect(Bool(false), "應回傳 .executePrompt")
    }
  }

  @Test("✅ /todo run [任務名稱] 成功載入已存任務之 prompt 並啟動執行")
  func testTodoRunExistingTask() async throws {
    let (session, runner, tempDir, skillRegistry, mcpManager, cleanup) =
      try setupTestEnvironment()
    defer { cleanup() }

    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let taskName = "重構模組測試"
    let taskPrompt = "請將此模組改寫為 Swift 6 嚴格並行規範"
    try session.todoDatabase.saveTodo(
      name: taskName,
      prompt: taskPrompt,
      workspacePath: tempDir.path
    )
    defer { session.todoDatabase.deleteTodo(name: taskName, workspacePath: tempDir.path) }

    // 先執行一輪產生舊訊息，並記錄 initialSessionId
    _ = try await runner.loop.runTurn(prompt: "這是既有對話內容") { _ in }
    let initialSessionId = session.sessionId
    #expect(await runner.loop.messages.count > 1)

    let result = await SlashCommandDispatcher.dispatch(
      "/todo run \(taskName)",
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

    if case .executePrompt(let prompt, let displayPrompt, let isReadOnly, _) = result {
      #expect(displayPrompt == "/todo run \(taskName)")
      #expect(isReadOnly == false)
      #expect(prompt == taskPrompt)

      // 驗證 /todo run 同 /new 般清空了歷史訊息並開啟全新 Session
      #expect(await runner.loop.messages.count <= 1)
      #expect(session.sessionId != initialSessionId)
    } else {
      #expect(Bool(false), "應回傳 .executePrompt")
    }
  }

  @Test("✅ /todo run 不存在的任務回傳 handled 並顯示警告")
  func testTodoRunNonexistentTask() async throws {
    let (session, runner, tempDir, skillRegistry, mcpManager, cleanup) =
      try setupTestEnvironment()
    defer { cleanup() }

    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let result = await SlashCommandDispatcher.dispatch(
      "/todo run 完全不存在的任務",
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

  @Test("✅ /todo delete 成功刪除任務")
  func testTodoDeleteTask() async throws {
    let (session, runner, tempDir, skillRegistry, mcpManager, cleanup) =
      try setupTestEnvironment()
    defer { cleanup() }

    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    let taskName = "待刪除任務"
    try session.todoDatabase.saveTodo(
      name: taskName,
      prompt: "P",
      workspacePath: tempDir.path
    )

    let result = await SlashCommandDispatcher.dispatch(
      "/todo delete \(taskName)",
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
    #expect(session.todoDatabase.getTodo(name: taskName, workspacePath: tempDir.path) == nil)
  }
}
