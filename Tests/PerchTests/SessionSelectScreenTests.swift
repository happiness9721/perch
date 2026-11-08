import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("SessionSelectScreen TUI 互動操作測試 (SessionSelectScreenTests)")
struct SessionSelectScreenTests {

  private func createTempDatabase() -> (URL, URL) {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let dbURL = tempDir.appendingPathComponent("sessions.sqlite3")
    return (tempDir, dbURL)
  }

  @Test("✅ 上下鍵（↑ / ↓）切換選取的 Session 並支援循環導航")
  func testNavigationUpDown() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let ws = tempDir.path

    let s1 = SessionRecord(
      id: "s1", workspacePath: ws, title: "Session 1", model: "m", reasoningTier: "r",
      createdAt: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 100))
    let s2 = SessionRecord(
      id: "s2", workspacePath: ws, title: "Session 2", model: "m", reasoningTier: "r",
      createdAt: Date(timeIntervalSince1970: 200), updatedAt: Date(timeIntervalSince1970: 200))

    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "hi 1")])
    try db.saveSession(s2, messages: [ChatMessage(role: .user, content: "hi 2")])

    let controller = SessionSelectScreenController(workspacePath: ws, database: db)
    #expect(controller.sessions.count == 2)
    #expect(controller.selectedIndex == 0)

    // ↓ 移至第 2 筆
    _ = controller.handleKey(.down)
    #expect(controller.selectedIndex == 1)

    // ↓ 循環回第 1 筆
    _ = controller.handleKey(.down)
    #expect(controller.selectedIndex == 0)

    // ↑ 循環至第 2 筆
    _ = controller.handleKey(.up)
    #expect(controller.selectedIndex == 1)
  }

  @Test("✅ 按下 Enter 觸發 resumeSession 動作並回傳 Session ID")
  func testResumeOnEnter() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let ws = tempDir.path

    let s1 = SessionRecord(
      id: "s-target", workspacePath: ws, title: "Resume me", model: "m", reasoningTier: "r",
      createdAt: Date(), updatedAt: Date())
    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "test")])

    let controller = SessionSelectScreenController(workspacePath: ws, database: db)
    let action = controller.handleKey(.enter)
    #expect(action == .resumeSession(id: "s-target"))
  }

  @Test("✅ 按下 d 進入刪除確認，按 y 刪除成功並更新清單")
  func testDeleteWithConfirmation() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let ws = tempDir.path

    let s1 = SessionRecord(
      id: "s-del-1", workspacePath: ws, title: "To be deleted", model: "m", reasoningTier: "r",
      createdAt: Date(), updatedAt: Date())
    let s2 = SessionRecord(
      id: "s-keep-2", workspacePath: ws, title: "To keep", model: "m", reasoningTier: "r",
      createdAt: Date(timeIntervalSince1970: 10), updatedAt: Date(timeIntervalSince1970: 10))

    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "test 1")])
    try db.saveSession(s2, messages: [ChatMessage(role: .user, content: "test 2")])

    let controller = SessionSelectScreenController(workspacePath: ws, database: db)
    #expect(controller.sessions.count == 2)
    #expect(controller.isConfirmingDelete == false)

    // 按下 d
    let a1 = controller.handleKey(.char("d"))
    #expect(a1 == .continueRunning)
    #expect(controller.isConfirmingDelete == true)

    // 按下 'y' 確認刪除
    let a2 = controller.handleKey(.char("y"))
    #expect(a2 == .continueRunning)
    #expect(controller.isConfirmingDelete == false)
    #expect(controller.sessions.count == 1)
    #expect(controller.sessions.first?.id == "s-keep-2")
    #expect(db.loadSession(id: "s-del-1") == nil)
  }

  @Test("✅ 按下 Esc 或 n 取消刪除確認，再按 Esc 退出選單")
  func testCancelDeleteAndDismiss() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let ws = tempDir.path

    let s1 = SessionRecord(
      id: "s-1", workspacePath: ws, title: "Test", model: "m", reasoningTier: "r",
      createdAt: Date(), updatedAt: Date())
    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "test")])

    let controller = SessionSelectScreenController(workspacePath: ws, database: db)

    // 進入確認刪除
    _ = controller.handleKey(.char("d"))
    #expect(controller.isConfirmingDelete == true)

    // 按 n 取消
    _ = controller.handleKey(.char("n"))
    #expect(controller.isConfirmingDelete == false)
    #expect(controller.sessions.count == 1)

    // 未在刪除確認狀態下按 Esc，應 dismiss 選單
    let dismissAction = controller.handleKey(.escape)
    #expect(dismissAction == .dismiss)
  }

  @Test("✅ 畫面渲染包含 Session 標題、Token 統計與提示說明")
  func testRenderOutput() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let ws = tempDir.path

    let s1 = SessionRecord(
      id: "sess-abc", workspacePath: ws, title: "Refactor auth controller", model: "claude-3-7",
      reasoningTier: "standard", createdAt: Date(), updatedAt: Date(),
      cumulativeUsage: TokenUsage(promptTokens: 100, completionTokens: 50), messageCount: 4)
    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "Refactor auth")])

    let controller = SessionSelectScreenController(
      workspacePath: ws, database: db, language: "zh-Hant")
    let output = controller.render(cols: 80)

    #expect(output.contains("Refactor auth controller"))
    #expect(output.contains("sess-abc"))
    #expect(output.contains("150 tokens"))
  }

  @Test("✅ 渲染輸出絕不包含尾端換行符（防止終端機在最後一行觸發向上捲動）")
  func testRenderOutputDoesNotEndWithNewline() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let ws = tempDir.path

    // 1. 空清單渲染
    let emptyController = SessionSelectScreenController(workspacePath: ws, database: db)
    let emptyOutput = emptyController.render(cols: 80)
    #expect(!emptyOutput.isEmpty)
    #expect(!emptyOutput.hasSuffix("\n"), "空清單渲染輸出不應以換行結尾")

    // 2. 有資料渲染
    let s1 = SessionRecord(
      id: "sess-1", workspacePath: ws, title: "Test", model: "m", reasoningTier: "r",
      createdAt: Date(), updatedAt: Date())
    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "hi")])
    let populatedController = SessionSelectScreenController(workspacePath: ws, database: db)
    let popOutput = populatedController.render(cols: 80)
    #expect(!popOutput.isEmpty)
    #expect(!popOutput.hasSuffix("\n"), "有內容清單渲染輸出不應以換行結尾")
  }

  @Test("✅ InteractiveSession 底部 Pane 錨定與關閉後復位")
  func testSessionSelectScreenAnchoringAndRestoration() throws {
    let (tempDir, _) = createTempDatabase()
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

    session.promptState.remainingBottomPadding = 12
    session.promptState.isCursorAboveBottomPadding = true

    // 1. 開啟 SessionSelectScreen
    session.openSessionSelectScreen()
    #expect(session.sessionSelectScreen != nil)
    #expect(session.sessionSelectScreenRenderHeight > 0)
    #expect(session.sessionSelectScreenPadDown > 0)
    #expect(session.promptState.isCursorAboveBottomPadding == false)

    // 2. 關閉 SessionSelectScreen
    session.closeSessionSelectScreen()
    #expect(session.sessionSelectScreen == nil)
    #expect(session.sessionSelectScreenRenderHeight == 0)
    #expect(session.sessionSelectScreenPadDown == 0)
    #expect(session.promptState.isCursorAboveBottomPadding == true)
  }
}
