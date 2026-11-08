import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 管理待辦任務 (Todo) 的持久化 SQLite 資料庫。
/// 儲存於 `~/.perch/todos.sqlite3`，支援跨行程鎖定安全、依 Workspace 隔離。
public final class TodoDatabase: @unchecked Sendable {
  public static let shared = TodoDatabase()

  public let databaseURL: URL
  private let lock = NSLock()

  private init() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let perchDir = home.appendingPathComponent(".perch")
    self.databaseURL = perchDir.appendingPathComponent("todos.sqlite3")
    ensureTablesCreated()
  }

  /// 僅供測試或自訂路徑使用：以指定 SQLite 檔案路徑初始化。
  public init(databaseURL: URL) {
    self.databaseURL = databaseURL
    ensureTablesCreated()
  }

  /// 正規化工作區路徑，確保符號連結或相對路徑能夠精確比對
  public static func normalizeWorkspacePath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
  }

  private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) rethrows -> T? {
    try lock.withLock {
      let dirPath = databaseURL.deletingLastPathComponent().path
      try? FileManager.default.createDirectory(
        atPath: dirPath, withIntermediateDirectories: true, attributes: nil)

      var db: OpaquePointer?
      guard sqlite3_open(databaseURL.path, &db) == SQLITE_OK, let db else {
        if let db { sqlite3_close(db) }
        return nil
      }
      defer { sqlite3_close(db) }

      sqlite3_busy_timeout(db, 5000)
      return try body(db)
    }
  }

  private func ensureTablesCreated() {
    _ = withDatabase { db in
      sqlite3_exec(db, "PRAGMA journal_mode = WAL;", nil, nil, nil)
      sqlite3_exec(db, "PRAGMA synchronous = NORMAL;", nil, nil, nil)

      sqlite3_exec(
        db,
        """
        CREATE TABLE IF NOT EXISTS todos (
            id TEXT PRIMARY KEY,
            workspace_path TEXT NOT NULL,
            name TEXT NOT NULL,
            prompt TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_todos_workspace 
        ON todos (workspace_path, updated_at DESC);

        CREATE UNIQUE INDEX IF NOT EXISTS idx_todos_workspace_name 
        ON todos (workspace_path, name);
        """,
        nil,
        nil,
        nil
      )
    }
  }

  // MARK: - Save or Update Todo

  @discardableResult
  public func saveTodo(
    name: String,
    prompt: String,
    workspacePath: String,
    status: String = "pending"
  ) throws -> TodoRecord {
    let normalized = Self.normalizeWorkspacePath(workspacePath)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let now = Date().timeIntervalSince1970

    return try lock.withLock {
      let dirPath = databaseURL.deletingLastPathComponent().path
      try FileManager.default.createDirectory(
        atPath: dirPath, withIntermediateDirectories: true, attributes: nil)

      var db: OpaquePointer?
      guard sqlite3_open(databaseURL.path, &db) == SQLITE_OK, let db else {
        let errCode = db != nil ? sqlite3_errcode(db) : -1
        let errMsg = db != nil ? String(cString: sqlite3_errmsg(db)) : "unknown"
        if let db { sqlite3_close(db) }
        throw NSError(
          domain: "TodoDatabase", code: Int(errCode),
          userInfo: [NSLocalizedDescriptionKey: "Failed to open sqlite database: \(errMsg)"])
      }
      defer { sqlite3_close(db) }
      sqlite3_busy_timeout(db, 5000)

      // 先檢查是否已存在相同名稱的任務
      var existingId: String?
      var existingCreatedAt: Double = now

      let selectSQL =
        "SELECT id, created_at FROM todos WHERE workspace_path = ? AND name = ? LIMIT 1;"
      var selectStmt: OpaquePointer?
      if sqlite3_prepare_v2(db, selectSQL, -1, &selectStmt, nil) == SQLITE_OK {
        sqlite3_bind_text(selectStmt, 1, (normalized as NSString).utf8String, -1, sqliteTransient)
        sqlite3_bind_text(selectStmt, 2, (trimmedName as NSString).utf8String, -1, sqliteTransient)
        if sqlite3_step(selectStmt) == SQLITE_ROW {
          if let idPtr = sqlite3_column_text(selectStmt, 0) {
            existingId = String(cString: idPtr)
          }
          existingCreatedAt = sqlite3_column_double(selectStmt, 1)
        }
      }
      sqlite3_finalize(selectStmt)

      let id = existingId ?? UUID().uuidString
      let createdAt = existingId != nil ? existingCreatedAt : now

      let upsertSQL = """
        INSERT INTO todos (id, workspace_path, name, prompt, status, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(workspace_path, name) DO UPDATE SET
            prompt = excluded.prompt,
            status = excluded.status,
            updated_at = excluded.updated_at;
        """

      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, upsertSQL, -1, &stmt, nil) == SQLITE_OK else {
        let errMsg = String(cString: sqlite3_errmsg(db))
        throw NSError(
          domain: "TodoDatabase", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "Failed to prepare insert: \(errMsg)"])
      }
      defer { sqlite3_finalize(stmt) }

      sqlite3_bind_text(stmt, 1, (id as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 2, (normalized as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 3, (trimmedName as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 4, (trimmedPrompt as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 5, (status as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_double(stmt, 6, createdAt)
      sqlite3_bind_double(stmt, 7, now)

      guard sqlite3_step(stmt) == SQLITE_DONE else {
        let errMsg = String(cString: sqlite3_errmsg(db))
        throw NSError(
          domain: "TodoDatabase", code: 2,
          userInfo: [NSLocalizedDescriptionKey: "Failed to save todo: \(errMsg)"])
      }

      return TodoRecord(
        id: id,
        workspacePath: normalized,
        name: trimmedName,
        prompt: trimmedPrompt,
        status: status,
        createdAt: createdAt,
        updatedAt: now
      )
    }
  }

  // MARK: - Query Todo

  public func getTodo(name: String, workspacePath: String) -> TodoRecord? {
    let normalized = Self.normalizeWorkspacePath(workspacePath)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

    return withDatabase { db in
      let sql = """
        SELECT id, workspace_path, name, prompt, status, created_at, updated_at
        FROM todos
        WHERE workspace_path = ? AND name = ?
        LIMIT 1;
        """
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
      defer { sqlite3_finalize(stmt) }

      sqlite3_bind_text(stmt, 1, (normalized as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 2, (trimmedName as NSString).utf8String, -1, sqliteTransient)

      if sqlite3_step(stmt) == SQLITE_ROW {
        return parseTodoRow(stmt)
      }
      return nil
    } ?? nil
  }

  public func listTodos(workspacePath: String, status: String? = nil) -> [TodoRecord] {
    let normalized = Self.normalizeWorkspacePath(workspacePath)

    return withDatabase { db in
      var results: [TodoRecord] = []
      let sql: String
      if status != nil {
        sql = """
          SELECT id, workspace_path, name, prompt, status, created_at, updated_at
          FROM todos
          WHERE workspace_path = ? AND status = ?
          ORDER BY updated_at DESC;
          """
      } else {
        sql = """
          SELECT id, workspace_path, name, prompt, status, created_at, updated_at
          FROM todos
          WHERE workspace_path = ?
          ORDER BY updated_at DESC;
          """
      }

      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
      defer { sqlite3_finalize(stmt) }

      sqlite3_bind_text(stmt, 1, (normalized as NSString).utf8String, -1, sqliteTransient)
      if let status {
        sqlite3_bind_text(stmt, 2, (status as NSString).utf8String, -1, sqliteTransient)
      }

      while sqlite3_step(stmt) == SQLITE_ROW {
        if let record = parseTodoRow(stmt) {
          results.append(record)
        }
      }
      return results
    } ?? []
  }

  // MARK: - Delete Todo

  @discardableResult
  public func deleteTodo(name: String, workspacePath: String) -> Bool {
    let normalized = Self.normalizeWorkspacePath(workspacePath)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

    return lock.withLock {
      var db: OpaquePointer?
      guard sqlite3_open(databaseURL.path, &db) == SQLITE_OK, let db else { return false }
      defer { sqlite3_close(db) }
      sqlite3_busy_timeout(db, 5000)

      let sql = "DELETE FROM todos WHERE workspace_path = ? AND name = ?;"
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
      defer { sqlite3_finalize(stmt) }

      sqlite3_bind_text(stmt, 1, (normalized as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 2, (trimmedName as NSString).utf8String, -1, sqliteTransient)

      guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
      return sqlite3_changes(db) > 0
    }
  }

  // MARK: - Update Todo Status

  @discardableResult
  public func updateTodoStatus(
    name: String,
    workspacePath: String,
    status: String
  ) -> Bool {
    let normalized = Self.normalizeWorkspacePath(workspacePath)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let now = Date().timeIntervalSince1970

    return lock.withLock {
      var db: OpaquePointer?
      guard sqlite3_open(databaseURL.path, &db) == SQLITE_OK, let db else { return false }
      defer { sqlite3_close(db) }
      sqlite3_busy_timeout(db, 5000)

      let sql = """
        UPDATE todos 
        SET status = ?, updated_at = ?
        WHERE workspace_path = ? AND name = ?;
        """
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
      defer { sqlite3_finalize(stmt) }

      sqlite3_bind_text(stmt, 1, (status as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_double(stmt, 2, now)
      sqlite3_bind_text(stmt, 3, (normalized as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 4, (trimmedName as NSString).utf8String, -1, sqliteTransient)

      guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
      return sqlite3_changes(db) > 0
    }
  }

  // MARK: - Helper

  private func parseTodoRow(_ stmt: OpaquePointer?) -> TodoRecord? {
    guard let stmt else { return nil }

    let id = String(cString: sqlite3_column_text(stmt, 0))
    let workspace = String(cString: sqlite3_column_text(stmt, 1))
    let name = String(cString: sqlite3_column_text(stmt, 2))
    let prompt = String(cString: sqlite3_column_text(stmt, 3))
    let status = String(cString: sqlite3_column_text(stmt, 4))
    let createdAt = sqlite3_column_double(stmt, 5)
    let updatedAt = sqlite3_column_double(stmt, 6)

    return TodoRecord(
      id: id,
      workspacePath: workspace,
      name: name,
      prompt: prompt,
      status: status,
      createdAt: createdAt,
      updatedAt: updatedAt
    )
  }
}
