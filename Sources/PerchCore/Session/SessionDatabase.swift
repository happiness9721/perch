import Foundation

#if os(Linux)
  import CSQLite3
#else
  import SQLite3
#endif

/// 管理對話 Session 與訊息歷史紀錄的持久化 SQLite 資料庫。
/// 儲存於 `~/.perch/agent/sessions/<encoded-workspace>/sessions.sqlite3`，
/// 支援跨行程鎖定安全、依 Workspace 隔離、訊息階層級聯刪除 (CASCADE) 以及各 Workspace 上限 50 筆的自動修剪機制。
public final class SessionDatabase: @unchecked Sendable {
  public static let shared = SessionDatabase()

  public let homeURL: URL
  public let databaseURL: URL?
  private let customStorage: SQLiteStorage?
  private let cacheLock = NSLock()
  private var storageCache: [String: SQLiteStorage] = [:]
  private var initializedPaths: Set<String> = []

  /// 依使用者家目錄初始化，各工作區會各自隔離儲存於 `~/.perch/agent/sessions/<encoded-workspace>/sessions.sqlite3`。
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

  /// 取得指定工作區對應的 `sessions.sqlite3` 檔案路徑。
  public static func databaseURL(
    forWorkspacePath workspacePath: String,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    SQLiteStorage.workspaceSessionDirectory(forWorkspacePath: workspacePath, homeURL: homeURL)
      .appendingPathComponent("sessions.sqlite3")
  }

  /// 取得目前實例中指定工作區對應的 `sessions.sqlite3` 檔案路徑。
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
    return storage(atDatabaseURL: url, ensureTables: ensureTables)
  }

  private func storage(atDatabaseURL url: URL, ensureTables: Bool) -> SQLiteStorage {
    if let customStorage {
      return customStorage
    }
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

  private func allWorkspaceDatabaseURLs() -> [URL] {
    let sessionsRoot = SQLiteStorage.defaultPerchDirectory(homeURL: homeURL)
      .appendingPathComponent("agent")
      .appendingPathComponent("sessions")
    guard
      let dirs = try? FileManager.default.contentsOfDirectory(
        at: sessionsRoot,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }
    return dirs.compactMap { dir in
      let dbURL = dir.appendingPathComponent("sessions.sqlite3")
      return FileManager.default.fileExists(atPath: dbURL.path) ? dbURL : nil
    }
  }

  private func ensureTablesCreated(on storage: SQLiteStorage) {
    _ = storage.withDatabase(busyTimeoutMs: 5000) { db in
      sqlite3_exec(db, "PRAGMA journal_mode = WAL;", nil, nil, nil)
      sqlite3_exec(db, "PRAGMA synchronous = NORMAL;", nil, nil, nil)
      sqlite3_exec(db, "PRAGMA foreign_keys = ON;", nil, nil, nil)

      sqlite3_exec(
        db,
        """
        CREATE TABLE IF NOT EXISTS sessions (
            id TEXT PRIMARY KEY,
            workspace_path TEXT NOT NULL,
            title TEXT NOT NULL,
            model TEXT NOT NULL,
            reasoning_tier TEXT NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            prompt_tokens INTEGER NOT NULL DEFAULT 0,
            completion_tokens INTEGER NOT NULL DEFAULT 0,
            cached_tokens INTEGER NOT NULL DEFAULT 0,
            total_tokens INTEGER NOT NULL DEFAULT 0
        );

        CREATE INDEX IF NOT EXISTS idx_sessions_workspace 
        ON sessions (workspace_path, updated_at DESC);

        CREATE TABLE IF NOT EXISTS messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            tool_calls_json TEXT,
            tool_call_id TEXT,
            attachments_blob BLOB,
            created_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_messages_session 
        ON messages (session_id, id ASC);
        """,
        nil,
        nil,
        nil
      )
    }
  }

  // MARK: - Save Session

  /// 儲存或更新 Session 及其關聯的完整對話歷史。
  /// 會同步執行每工作區上限 50 筆的自動修剪。
  public func saveSession(_ session: SessionRecord, messages: [ChatMessage]) throws {
    let normalizedPath = Self.normalizeWorkspacePath(session.workspacePath)
    let targetStorage = storage(forWorkspacePath: session.workspacePath, ensureTables: true)

    _ = targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
      sqlite3_exec(db, "PRAGMA foreign_keys = ON;", nil, nil, nil)
      sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)

      // 1. 儲存或更新 sessions 表
      let upsertSessionSQL = """
        INSERT INTO sessions (
            id, workspace_path, title, model, reasoning_tier,
            created_at, updated_at, prompt_tokens, completion_tokens,
            cached_tokens, total_tokens
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            workspace_path = excluded.workspace_path,
            title = excluded.title,
            model = excluded.model,
            reasoning_tier = excluded.reasoning_tier,
            updated_at = excluded.updated_at,
            prompt_tokens = excluded.prompt_tokens,
            completion_tokens = excluded.completion_tokens,
            cached_tokens = excluded.cached_tokens,
            total_tokens = excluded.total_tokens;
        """

      var sessStmt: OpaquePointer?
      if sqlite3_prepare_v2(db, upsertSessionSQL, -1, &sessStmt, nil) == SQLITE_OK {
        sqlite3_bind_text(sessStmt, 1, session.id, -1, sqliteTransient)
        sqlite3_bind_text(sessStmt, 2, normalizedPath, -1, sqliteTransient)
        sqlite3_bind_text(sessStmt, 3, session.title, -1, sqliteTransient)
        sqlite3_bind_text(sessStmt, 4, session.model, -1, sqliteTransient)
        sqlite3_bind_text(sessStmt, 5, session.reasoningTier, -1, sqliteTransient)
        sqlite3_bind_double(sessStmt, 6, session.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(sessStmt, 7, session.updatedAt.timeIntervalSince1970)
        sqlite3_bind_int64(sessStmt, 8, Int64(session.cumulativeUsage.promptTokens))
        sqlite3_bind_int64(sessStmt, 9, Int64(session.cumulativeUsage.completionTokens))
        sqlite3_bind_int64(sessStmt, 10, Int64(session.cumulativeUsage.cachedTokens))
        sqlite3_bind_int64(sessStmt, 11, Int64(session.cumulativeUsage.totalTokens))

        _ = sqlite3_step(sessStmt)
        sqlite3_finalize(sessStmt)
      }

      // 2. 清除該 session 過去的 messages 並重新寫入
      var delStmt: OpaquePointer?
      if sqlite3_prepare_v2(db, "DELETE FROM messages WHERE session_id = ?;", -1, &delStmt, nil)
        == SQLITE_OK
      {
        sqlite3_bind_text(delStmt, 1, session.id, -1, sqliteTransient)
        _ = sqlite3_step(delStmt)
        sqlite3_finalize(delStmt)
      }

      // 3. 逐條插入 messages
      let insertMsgSQL = """
        INSERT INTO messages (
            session_id, role, content, tool_calls_json, tool_call_id, attachments_blob, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?);
        """

      let now = Date().timeIntervalSince1970
      for msg in messages {
        var msgStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, insertMsgSQL, -1, &msgStmt, nil) == SQLITE_OK {
          sqlite3_bind_text(msgStmt, 1, session.id, -1, sqliteTransient)
          sqlite3_bind_text(msgStmt, 2, msg.role.rawValue, -1, sqliteTransient)
          sqlite3_bind_text(msgStmt, 3, msg.content, -1, sqliteTransient)

          // 序列化 ToolCalls
          if let toolCalls = msg.toolCalls, !toolCalls.isEmpty,
            let jsonString = serializeToolCalls(toolCalls)
          {
            sqlite3_bind_text(msgStmt, 4, jsonString, -1, sqliteTransient)
          } else {
            sqlite3_bind_null(msgStmt, 4)
          }

          // ToolCallId
          if let callId = msg.toolCallId {
            sqlite3_bind_text(msgStmt, 5, callId, -1, sqliteTransient)
          } else {
            sqlite3_bind_null(msgStmt, 5)
          }

          // 序列化 Attachments BLOB
          if !msg.attachments.isEmpty,
            let blobData = try? JSONEncoder().encode(msg.attachments)
          {
            _ = blobData.withUnsafeBytes { rawBuffer in
              sqlite3_bind_blob(
                msgStmt, 6, rawBuffer.baseAddress, Int32(rawBuffer.count), sqliteTransient)
            }
          } else {
            sqlite3_bind_null(msgStmt, 6)
          }

          sqlite3_bind_double(msgStmt, 7, now)

          _ = sqlite3_step(msgStmt)
          sqlite3_finalize(msgStmt)
        }
      }

      // 4. 自動修剪當前 Workspace 超過 50 筆的舊 Session（保留 updated_at 最近 50 筆）
      let pruneSQL = """
        DELETE FROM sessions
        WHERE workspace_path = ?
          AND id NOT IN (
            SELECT id FROM sessions
            WHERE workspace_path = ?
            ORDER BY updated_at DESC
            LIMIT 50
          );
        """
      var pruneStmt: OpaquePointer?
      if sqlite3_prepare_v2(db, pruneSQL, -1, &pruneStmt, nil) == SQLITE_OK {
        sqlite3_bind_text(pruneStmt, 1, normalizedPath, -1, sqliteTransient)
        sqlite3_bind_text(pruneStmt, 2, normalizedPath, -1, sqliteTransient)
        _ = sqlite3_step(pruneStmt)
        sqlite3_finalize(pruneStmt)
      }

      sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }
  }

  // MARK: - Query Sessions

  /// 取得指定 Workspace 下的所有 Session 列表（依更新時間由新至舊排序）。
  public func listSessions(workspacePath: String, limit: Int = 50) -> [SessionRecord] {
    let normalizedPath = Self.normalizeWorkspacePath(workspacePath)
    let dbURL = databaseURL(forWorkspacePath: workspacePath)
    guard FileManager.default.fileExists(atPath: dbURL.path) else { return [] }
    let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)

    return targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
      var stmt: OpaquePointer?
      var results: [SessionRecord] = []
      let query = """
        SELECT s.id, s.workspace_path, s.title, s.model, s.reasoning_tier,
               s.created_at, s.updated_at, s.prompt_tokens, s.completion_tokens,
               s.cached_tokens, s.total_tokens,
               (SELECT COUNT(*) FROM messages m WHERE m.session_id = s.id) AS msg_count
        FROM sessions s
        WHERE s.workspace_path = ?
        ORDER BY s.updated_at DESC
        LIMIT ?;
        """

      if sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK {
        sqlite3_bind_text(stmt, 1, normalizedPath, -1, sqliteTransient)
        sqlite3_bind_int(stmt, 2, Int32(limit))

        while sqlite3_step(stmt) == SQLITE_ROW {
          if let idStr = sqlite3_column_text(stmt, 0),
            let wsStr = sqlite3_column_text(stmt, 1),
            let titleStr = sqlite3_column_text(stmt, 2),
            let modelStr = sqlite3_column_text(stmt, 3),
            let tierStr = sqlite3_column_text(stmt, 4)
          {
            let id = String(cString: idStr)
            let ws = String(cString: wsStr)
            let title = String(cString: titleStr)
            let model = String(cString: modelStr)
            let tier = String(cString: tierStr)
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
            let pTokens = Int(sqlite3_column_int64(stmt, 7))
            let cTokens = Int(sqlite3_column_int64(stmt, 8))
            let cachedTokens = Int(sqlite3_column_int64(stmt, 9))
            let msgCount = Int(sqlite3_column_int(stmt, 11))

            let usage = TokenUsage(
              promptTokens: pTokens,
              completionTokens: cTokens,
              cachedTokens: cachedTokens
            )

            results.append(
              SessionRecord(
                id: id,
                workspacePath: ws,
                title: title,
                model: model,
                reasoningTier: tier,
                createdAt: createdAt,
                updatedAt: updatedAt,
                cumulativeUsage: usage,
                messageCount: msgCount
              )
            )
          }
        }
        sqlite3_finalize(stmt)
      }
      return results
    } ?? []
  }

  /// 取得指定 Workspace 下最近更新的一筆 Session。
  public func latestSession(workspacePath: String) -> SessionRecord? {
    listSessions(workspacePath: workspacePath, limit: 1).first
  }

  /// 完整載入指定的 Session 元資料與所有歷史訊息。
  public func loadSession(
    id: String,
    workspacePath: String? = nil
  ) -> (record: SessionRecord, messages: [ChatMessage])? {
    if let customStorage {
      guard FileManager.default.fileExists(atPath: customStorage.databaseURL.path) else {
        return nil
      }
      return loadSession(id: id, from: customStorage)
    }

    if let workspacePath {
      let dbURL = Self.databaseURL(forWorkspacePath: workspacePath, homeURL: homeURL)
      guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }
      let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)
      return loadSession(id: id, from: targetStorage)
    }

    for dbURL in allWorkspaceDatabaseURLs() {
      let targetStorage = storage(atDatabaseURL: dbURL, ensureTables: false)
      if let result = loadSession(id: id, from: targetStorage) {
        return result
      }
    }
    return nil
  }

  private func loadSession(
    id: String,
    from targetStorage: SQLiteStorage
  ) -> (record: SessionRecord, messages: [ChatMessage])? {
    let nested: (record: SessionRecord, messages: [ChatMessage])?? = targetStorage.withDatabase(
      busyTimeoutMs: 5000
    ) { db in
      var sessStmt: OpaquePointer?
      let sessQuery = """
        SELECT s.id, s.workspace_path, s.title, s.model, s.reasoning_tier,
               s.created_at, s.updated_at, s.prompt_tokens, s.completion_tokens,
               s.cached_tokens, s.total_tokens,
               (SELECT COUNT(*) FROM messages m WHERE m.session_id = s.id) AS msg_count
        FROM sessions s
        WHERE s.id = ?;
        """

      var loadedRecord: SessionRecord? = nil
      if sqlite3_prepare_v2(db, sessQuery, -1, &sessStmt, nil) == SQLITE_OK {
        sqlite3_bind_text(sessStmt, 1, id, -1, sqliteTransient)
        if sqlite3_step(sessStmt) == SQLITE_ROW {
          if let idStr = sqlite3_column_text(sessStmt, 0),
            let wsStr = sqlite3_column_text(sessStmt, 1),
            let titleStr = sqlite3_column_text(sessStmt, 2),
            let modelStr = sqlite3_column_text(sessStmt, 3),
            let tierStr = sqlite3_column_text(sessStmt, 4)
          {
            let sId = String(cString: idStr)
            let ws = String(cString: wsStr)
            let title = String(cString: titleStr)
            let model = String(cString: modelStr)
            let tier = String(cString: tierStr)
            let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(sessStmt, 5))
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(sessStmt, 6))
            let pTokens = Int(sqlite3_column_int64(sessStmt, 7))
            let cTokens = Int(sqlite3_column_int64(sessStmt, 8))
            let cachedTokens = Int(sqlite3_column_int64(sessStmt, 9))
            let msgCount = Int(sqlite3_column_int(sessStmt, 11))

            let usage = TokenUsage(
              promptTokens: pTokens,
              completionTokens: cTokens,
              cachedTokens: cachedTokens
            )

            loadedRecord = SessionRecord(
              id: sId,
              workspacePath: ws,
              title: title,
              model: model,
              reasoningTier: tier,
              createdAt: createdAt,
              updatedAt: updatedAt,
              cumulativeUsage: usage,
              messageCount: msgCount
            )
          }
        }
        sqlite3_finalize(sessStmt)
      }

      guard let record = loadedRecord else { return nil }

      // 載入訊息歷史
      var msgStmt: OpaquePointer?
      var messages: [ChatMessage] = []
      let msgQuery = """
        SELECT role, content, tool_calls_json, tool_call_id, attachments_blob
        FROM messages
        WHERE session_id = ?
        ORDER BY id ASC;
        """

      if sqlite3_prepare_v2(db, msgQuery, -1, &msgStmt, nil) == SQLITE_OK {
        sqlite3_bind_text(msgStmt, 1, id, -1, sqliteTransient)
        while sqlite3_step(msgStmt) == SQLITE_ROW {
          guard let roleStr = sqlite3_column_text(msgStmt, 0),
            let role = ChatMessage.Role(rawValue: String(cString: roleStr))
          else {
            continue
          }

          let content =
            sqlite3_column_text(msgStmt, 1).map { String(cString: $0) } ?? ""

          var toolCalls: [ToolCall]? = nil
          if let tcJson = sqlite3_column_text(msgStmt, 2) {
            toolCalls = deserializeToolCalls(String(cString: tcJson))
          }

          let toolCallId =
            sqlite3_column_text(msgStmt, 3).map { String(cString: $0) }

          var attachments: [Attachment] = []
          if let blob = sqlite3_column_blob(msgStmt, 4) {
            let blobBytes = sqlite3_column_bytes(msgStmt, 4)
            if blobBytes > 0 {
              let data = Data(bytes: blob, count: Int(blobBytes))
              attachments = (try? JSONDecoder().decode([Attachment].self, from: data)) ?? []
            }
          }

          messages.append(
            ChatMessage(
              role: role,
              content: content,
              toolCalls: toolCalls,
              toolCallId: toolCallId,
              attachments: attachments
            )
          )
        }
        sqlite3_finalize(msgStmt)
      }

      return (record, messages)
    }
    return nested ?? nil
  }

  // MARK: - Delete Session

  /// 刪除指定 ID 的 Session（關聯的 messages 將透過 FOREIGN KEY CASCADE 一併刪除）。
  public func deleteSession(id: String, workspacePath: String? = nil) throws {
    if let customStorage {
      guard FileManager.default.fileExists(atPath: customStorage.databaseURL.path) else { return }
      _ = deleteSession(id: id, from: customStorage)
      return
    }

    if let workspacePath {
      let dbURL = Self.databaseURL(forWorkspacePath: workspacePath, homeURL: homeURL)
      guard FileManager.default.fileExists(atPath: dbURL.path) else { return }
      let targetStorage = storage(forWorkspacePath: workspacePath, ensureTables: false)
      _ = deleteSession(id: id, from: targetStorage)
      return
    }

    for dbURL in allWorkspaceDatabaseURLs() {
      let targetStorage = storage(atDatabaseURL: dbURL, ensureTables: false)
      if deleteSession(id: id, from: targetStorage) {
        return
      }
    }
  }

  @discardableResult
  private func deleteSession(id: String, from targetStorage: SQLiteStorage) -> Bool {
    targetStorage.withDatabase(busyTimeoutMs: 5000) { db in
      sqlite3_exec(db, "PRAGMA foreign_keys = ON;", nil, nil, nil)
      var stmt: OpaquePointer?
      if sqlite3_prepare_v2(db, "DELETE FROM sessions WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
        _ = sqlite3_step(stmt)
        sqlite3_finalize(stmt)
        return sqlite3_changes(db) > 0
      }
      return false
    } ?? false
  }

  // MARK: - Serialization Helpers

  private func serializeToolCalls(_ toolCalls: [ToolCall]) -> String? {
    let array: [[String: Any]] = toolCalls.map { call in
      ["id": call.id, "name": call.name, "arguments": call.arguments]
    }
    guard JSONSerialization.isValidJSONObject(array),
      let data = try? JSONSerialization.data(withJSONObject: array, options: [])
    else {
      return nil
    }
    return String(data: data, encoding: .utf8)
  }

  private func deserializeToolCalls(_ jsonString: String) -> [ToolCall]? {
    guard let data = jsonString.data(using: .utf8),
      let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else {
      return nil
    }

    return array.compactMap { dict in
      guard let id = dict["id"] as? String,
        let name = dict["name"] as? String,
        let args = dict["arguments"] as? [String: Any]
      else {
        return nil
      }
      return ToolCall(id: id, name: name, arguments: args)
    }
  }
}
