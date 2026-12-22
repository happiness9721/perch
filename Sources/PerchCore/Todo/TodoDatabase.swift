import Foundation

#if os(Linux)
  import CSQLite3
#else
  import SQLite3
#endif

/// 管理待辦任務 (Todo) 的持久化 SQLite 資料庫。
/// 儲存於 `~/.perch/agent/sessions/<encoded-workspace>/todos.sqlite3`，支援跨行程鎖定安全、依 Workspace 隔離。
public final class TodoDatabase: @unchecked Sendable {
  public static let shared = TodoDatabase()

  public let homeURL: URL
  public let databaseURL: URL?
  private let customStorage: SQLiteStorage?
  private let cacheLock = NSLock()
  private var storageCache: [String: SQLiteStorage] = [:]
  private var initializedPaths: Set<String> = []

  /// 依使用者家目錄初始化，各工作區會各自隔離儲存於 `~/.perch/agent/sessions/<encoded-workspace>/todos.sqlite3`。
  public init(homeURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
    self.homeURL = homeURL
    self.databaseURL = nil
    self.customStorage = nil
  }

  /// 僅供測試或自訂路徑使用：以指定 SQLite 檔案路徑初始化。
  public init(databaseURL: URL) {
    self.homeURL = FileManager.default.homeDirectoryForCurrentUser
    self.databaseURL = databaseURL
    let storage = SQLiteStorage(databaseURL: databaseURL)
    self.customStorage = storage
    ensureTablesCreated(on: storage)
  }

  /// 取得指定工作區對應的 `todos.sqlite3` 檔案路徑。
  public static func databaseURL(
    forWorkspacePath workspacePath: String,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    SQLiteStorage.workspaceSessionDirectory(forWorkspacePath: workspacePath, homeURL: homeURL)
      .appendingPathComponent("todos.sqlite3")
  }

  /// 取得目前實例中指定工作區對應的 `todos.sqlite3` 檔案路徑。
  public func databaseURL(forWorkspacePath workspacePath: String) -> URL {
    if let databaseURL {
      return databaseURL
    }
    return Self.databaseURL(forWorkspacePath: workspacePath, homeURL: homeURL)
  }

  /// 正規化工作區路徑，確保符號連結或相對路徑能夠精確比對
  public static func normalizeWorkspacePath(_ path: String) -> String {
    SQLiteStorage.normalizeWorkspacePath(path)
  }

  private func storage(forWorkspacePath workspacePath: String, ensureTables: Bool) -> SQLiteStorage
  {
    if let customStorage {
      return customStorage
    }
    let url = Self.databaseURL(forWorkspacePath: workspacePath, homeURL: homeURL)
    let key = url.standardizedFileURL.path
    let (storage, needsEnsure) = cacheLock.withLock { () -> (SQLiteStorage, Bool) in
      let existing = storageCache[key] ?? SQLiteStorage(databaseURL: url)
      storageCache[key] = existing
      let needs =
        ensureTables
        && (!initializedPaths.contains(key) || !FileManager.default.fileExists(atPath: url.path))
      return (existing, needs)
    }

    if needsEnsure {
      ensureTablesCreated(on: storage)
      cacheLock.withLock {
        _ = initializedPaths.insert(key)
      }
    }
    return storage
  }

  private func ensureTablesCreated(on storage: SQLiteStorage) {
    _ = storage.withDatabase(busyTimeoutMs: 5000) { db in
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

    let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: true)
    let saved = try targetStorage.withDatabase(busyTimeoutMs: 5000) { db -> TodoRecord in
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

    guard let saved else {
      throw NSError(
        domain: "TodoDatabase", code: -1,
        userInfo: [NSLocalizedDescriptionKey: "Failed to open sqlite database"])
    }
    return saved
  }

  // MARK: - Query Todo

  public func getTodo(name: String, workspacePath: String) -> TodoRecord? {
    let normalized = Self.normalizeWorkspacePath(workspacePath)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let dbURL = databaseURL(forWorkspacePath: workspacePath)
    guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }
    let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)

    return targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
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
    let dbURL = databaseURL(forWorkspacePath: workspacePath)
    guard FileManager.default.fileExists(atPath: dbURL.path) else { return [] }
    let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)

    return targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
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
    let dbURL = databaseURL(forWorkspacePath: workspacePath)
    guard FileManager.default.fileExists(atPath: dbURL.path) else { return false }
    let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)

    return targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
      let sql = "DELETE FROM todos WHERE workspace_path = ? AND name = ?;"
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
      defer { sqlite3_finalize(stmt) }

      sqlite3_bind_text(stmt, 1, (normalized as NSString).utf8String, -1, sqliteTransient)
      sqlite3_bind_text(stmt, 2, (trimmedName as NSString).utf8String, -1, sqliteTransient)

      guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
      return sqlite3_changes(db) > 0
    } ?? false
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
    let dbURL = databaseURL(forWorkspacePath: workspacePath)
    guard FileManager.default.fileExists(atPath: dbURL.path) else { return false }
    let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)

    return targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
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
    } ?? false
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
