import Foundation
import Testing

@testable import PerchCore

@Suite("TodoDatabase 持久化與任務管理測試")
struct TodoDatabaseTests {

  private func createTempDatabase() -> (db: TodoDatabase, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("todos_test_\(UUID().uuidString).sqlite3")
    let db = TodoDatabase(databaseURL: tempURL)
    return (db, tempURL)
  }

  private func cleanup(tempURL: URL) {
    try? FileManager.default.removeItem(at: tempURL)
    let walURL = tempURL.deletingPathExtension().appendingPathExtension("sqlite3-wal")
    let shmURL = tempURL.deletingPathExtension().appendingPathExtension("sqlite3-shm")
    try? FileManager.default.removeItem(at: walURL)
    try? FileManager.default.removeItem(at: shmURL)
  }

  @Test("✅ 成功新增並查詢待辦任務")
  func testSaveAndGetTodo() throws {
    let (db, tempURL) = createTempDatabase()
    defer { cleanup(tempURL: tempURL) }

    let workspace = "/tmp/workspace-todo-test"
    let record = try db.saveTodo(
      name: "重構 SafePathResolver",
      prompt: "請重構 SafePathResolver 模組，並遵循 Swift 6 規範",
      workspacePath: workspace
    )

    #expect(record.name == "重構 SafePathResolver")
    #expect(record.prompt == "請重構 SafePathResolver 模組，並遵循 Swift 6 規範")
    #expect(record.status == "pending")
    #expect(record.isCompleted == false)

    let fetched = db.getTodo(name: "重構 SafePathResolver", workspacePath: workspace)
    let unwrapped = try #require(fetched)
    #expect(unwrapped.id == record.id)
    #expect(unwrapped.name == "重構 SafePathResolver")
    #expect(unwrapped.prompt == record.prompt)
  }

  @Test("✅ 相同名稱與 Workspace 之任務執行更新 (Upsert)")
  func testUpsertTodo() throws {
    let (db, tempURL) = createTempDatabase()
    defer { cleanup(tempURL: tempURL) }

    let workspace = "/tmp/workspace-todo-upsert"
    let first = try db.saveTodo(
      name: "建立使用者認證",
      prompt: "第一版提示詞",
      workspacePath: workspace
    )

    let second = try db.saveTodo(
      name: "建立使用者認證",
      prompt: "經拷問後更新之第二版提示詞",
      workspacePath: workspace
    )

    #expect(second.id == first.id)
    #expect(second.name == "建立使用者認證")
    #expect(second.prompt == "經拷問後更新之第二版提示詞")

    let all = db.listTodos(workspacePath: workspace)
    #expect(all.count == 1)
  }

  @Test("✅ 待辦任務依 Workspace 嚴格隔離")
  func testWorkspaceIsolation() throws {
    let (db, tempURL) = createTempDatabase()
    defer { cleanup(tempURL: tempURL) }

    let ws1 = "/tmp/workspace-1"
    let ws2 = "/tmp/workspace-2"

    try db.saveTodo(name: "任務 A", prompt: "Prompt A", workspacePath: ws1)
    try db.saveTodo(name: "任務 B", prompt: "Prompt B", workspacePath: ws2)

    let todos1 = db.listTodos(workspacePath: ws1)
    let todos2 = db.listTodos(workspacePath: ws2)

    #expect(todos1.count == 1)
    #expect(todos1.first?.name == "任務 A")

    #expect(todos2.count == 1)
    #expect(todos2.first?.name == "任務 B")

    #expect(db.getTodo(name: "任務 B", workspacePath: ws1) == nil)
  }

  @Test("✅ 待辦任務狀態更新與依狀態篩選")
  func testStatusUpdateAndFilter() throws {
    let (db, tempURL) = createTempDatabase()
    defer { cleanup(tempURL: tempURL) }

    let workspace = "/tmp/workspace-status"
    try db.saveTodo(name: "任務 1", prompt: "P1", workspacePath: workspace)
    try db.saveTodo(name: "任務 2", prompt: "P2", workspacePath: workspace)

    let updated = db.updateTodoStatus(name: "任務 1", workspacePath: workspace, status: "completed")
    #expect(updated == true)

    let pendingList = db.listTodos(workspacePath: workspace, status: "pending")
    #expect(pendingList.count == 1)
    #expect(pendingList.first?.name == "任務 2")

    let completedList = db.listTodos(workspacePath: workspace, status: "completed")
    #expect(completedList.count == 1)
    #expect(completedList.first?.name == "任務 1")
    #expect(completedList.first?.isCompleted == true)
  }

  @Test("✅ 刪除待辦任務")
  func testDeleteTodo() throws {
    let (db, tempURL) = createTempDatabase()
    defer { cleanup(tempURL: tempURL) }

    let workspace = "/tmp/workspace-delete"
    try db.saveTodo(name: "即將被刪除的任務", prompt: "P", workspacePath: workspace)

    let deleted = db.deleteTodo(name: "即將被刪除的任務", workspacePath: workspace)
    #expect(deleted == true)

    let notFound = db.getTodo(name: "即將被刪除的任務", workspacePath: workspace)
    #expect(notFound == nil)

    let deleteAgain = db.deleteTodo(name: "即將被刪除的任務", workspacePath: workspace)
    #expect(deleteAgain == false)
  }

  @Test("✅ 依工作區路徑編碼將 todos.sqlite3 隔離存放在 ~/.perch/agent/sessions/<workspace>/")
  func testHomeDirectoryPerWorkspaceIsolation() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_todo_home_\(UUID().uuidString)")
    let fakeHome = tempDir.appendingPathComponent("home")
    let ws1 = fakeHome.appendingPathComponent("Documents/happiness9721/perch")
    let ws2 = fakeHome.appendingPathComponent("Documents/other-app")
    try FileManager.default.createDirectory(at: ws1, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: ws2, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = TodoDatabase(homeURL: fakeHome)

    // 尚未寫入前查詢不應建立空資料庫檔
    #expect(db.listTodos(workspacePath: ws1.path).isEmpty)
    let expectedDB1 = fakeHome.appendingPathComponent(
      ".perch/agent/sessions/-Documents-happiness9721-perch/todos.sqlite3")
    #expect(!FileManager.default.fileExists(atPath: expectedDB1.path))

    try db.saveTodo(name: "任務一", prompt: "Prompt 1", workspacePath: ws1.path)
    try db.saveTodo(name: "任務二", prompt: "Prompt 2", workspacePath: ws2.path)

    let expectedDB2 = fakeHome.appendingPathComponent(
      ".perch/agent/sessions/-Documents-other-app/todos.sqlite3")
    #expect(FileManager.default.fileExists(atPath: expectedDB1.path))
    #expect(FileManager.default.fileExists(atPath: expectedDB2.path))
    #expect(!FileManager.default.fileExists(atPath: ws1.appendingPathComponent(".perch").path))
    #expect(!FileManager.default.fileExists(atPath: ws2.appendingPathComponent(".perch").path))

    #expect(db.listTodos(workspacePath: ws1.path).map(\.name) == ["任務一"])
    #expect(db.listTodos(workspacePath: ws2.path).map(\.name) == ["任務二"])
    #expect(db.getTodo(name: "任務二", workspacePath: ws1.path) == nil)
  }
}
