import Foundation
import Testing

@testable import PerchCLI
@testable import PerchCore

@Suite("TodoListScreen TUI 互動操作測試")
struct TodoListScreenTests {

  private func createTestDatabase() throws -> (TodoDatabase, URL, () -> Void) {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_todolist_screen_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let dbURL = tempDir.appendingPathComponent("todos.sqlite3")
    let database = TodoDatabase(databaseURL: dbURL)

    let cleanup = {
      _ = try? FileManager.default.removeItem(at: tempDir)
    }
    return (database, tempDir, cleanup)
  }

  @Test("✅ 上下鍵循環導覽待辦任務")
  func testNavigationUpDown() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    try db.saveTodo(name: "任務一", prompt: "提示一", workspacePath: tempDir.path)
    try db.saveTodo(name: "任務二", prompt: "提示二", workspacePath: tempDir.path)

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    #expect(screen.selectedIndex == 0)
    #expect(screen.todos.count == 2)

    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 1)

    // 循環回到第 0 項
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 0)

    // 向上循環回到第 1 項
    _ = screen.handleKey(.up)
    #expect(screen.selectedIndex == 1)
  }

  @Test("✅ 按 [v] 觸發 printPrompt 印出完整提示詞")
  func testPrintPromptKey() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    let taskName = "重構架構"
    let fullPrompt = "請重構 SafePathResolver 模組，並遵循 Swift 6 嚴格並行規範。"
    try db.saveTodo(name: taskName, prompt: fullPrompt, workspacePath: tempDir.path)

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    let action = screen.handleKey(.char("v"))
    #expect(action == .printPrompt(name: taskName, prompt: fullPrompt))

    let actionUpper = screen.handleKey(.char("V"))
    #expect(actionUpper == .printPrompt(name: taskName, prompt: fullPrompt))
  }

  @Test("✅ 按 [Enter] 觸發 runTask 執行選定任務")
  func testEnterRunsTask() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    try db.saveTodo(name: "任務A", prompt: "Prompt A", workspacePath: tempDir.path)
    try db.saveTodo(name: "任務B", prompt: "Prompt B", workspacePath: tempDir.path)

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    _ = screen.handleKey(.down)
    let target = screen.todos[1]
    let action = screen.handleKey(.enter)
    #expect(action == .runTask(name: target.name, prompt: target.prompt))
  }

  @Test("✅ 按 [d/Bksp] 要求確認刪除，按 [y] 刪除任務並自資料庫移除")
  func testDeleteTask() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    try db.saveTodo(name: "待刪除", prompt: "Prompt", workspacePath: tempDir.path)

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    #expect(screen.isConfirmingDelete == false)

    // 按 d 要求確認
    _ = screen.handleKey(.char("d"))
    #expect(screen.isConfirmingDelete == true)

    // 按 y 確認刪除
    let action = screen.handleKey(.char("y"))
    #expect(action == .dismiss)  // 僅剩 1 筆刪除後為空，直接關閉選單
    #expect(screen.todos.isEmpty)
    #expect(db.listTodos(workspacePath: tempDir.path).isEmpty)
  }

  @Test("✅ 刪除確認下按 [n] 或 [Esc] 取消刪除")
  func testCancelDelete() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    try db.saveTodo(name: "任務", prompt: "Prompt", workspacePath: tempDir.path)

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    _ = screen.handleKey(.backspace)
    #expect(screen.isConfirmingDelete == true)

    _ = screen.handleKey(.char("n"))
    #expect(screen.isConfirmingDelete == false)
    #expect(screen.todos.count == 1)
  }

  @Test("✅ 按 [Esc] / [Ctrl+C] 離開選單")
  func testDismissKey() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    let actionEsc = screen.handleKey(.escape)
    #expect(actionEsc == .dismiss)

    let actionCtrlC = screen.handleKey(.ctrlC)
    #expect(actionCtrlC == .dismiss)
  }

  @Test("✅ 渲染輸出包含滿寬標題列、操作指南、任務狀態與清單")
  func testRenderOutput() throws {
    let (db, tempDir, cleanup) = try createTestDatabase()
    defer { cleanup() }

    try db.saveTodo(name: "測試任務名稱", prompt: "這是一段很長很長的測試提示詞", workspacePath: tempDir.path)

    let screen = TodoListScreenController(
      workspacePath: tempDir.path,
      database: db
    )

    let rendered = screen.render(cols: 80)
    #expect(rendered.contains("待辦任務清單"))
    #expect(rendered.contains("測試任務名稱"))
    #expect(rendered.contains("查看完整提示詞"))
    #expect(rendered.contains("執行任務"))
  }
}
