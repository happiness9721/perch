import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 全程式共用的持久化命令歷史管理，使用 SQLite 資料庫儲存。
/// 歷史紀錄儲存在 `~/.perch/history.sqlite3`，支援完整換行、特殊字元與跨行程並行存取。
public struct PersistentHistoryManager: Sendable {
  public static let shared = PersistentHistoryManager()

  public let historyURL: URL
  private let lock = NSLock()

  private init() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let perchDir = home.appendingPathComponent(".perch")
    self.historyURL = perchDir.appendingPathComponent("history.sqlite3")
    ensureTableCreated()
  }

  /// 僅供測試或自訂路徑使用：以指定 SQLite 檔案路徑初始化。
  public init(historyURL: URL) {
    self.historyURL = historyURL
    ensureTableCreated()
  }

  /// 歷史資料庫檔案的絕對路徑（僅供偵錯/測試使用）。
  public var historyPath: String {
    historyURL.path
  }

  private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) rethrows -> T? {
    try lock.withLock {
      let dirPath = historyURL.deletingLastPathComponent().path
      try? FileManager.default.createDirectory(
        atPath: dirPath, withIntermediateDirectories: true, attributes: nil)

      var db: OpaquePointer?
      guard sqlite3_open(historyURL.path, &db) == SQLITE_OK, let db else {
        if let db { sqlite3_close(db) }
        return nil
      }
      defer { sqlite3_close(db) }

      sqlite3_busy_timeout(db, 3000)
      return try body(db)
    }
  }

  private func ensureTableCreated() {
    _ = withDatabase { db in
      sqlite3_exec(db, "PRAGMA journal_mode = WAL;", nil, nil, nil)
      sqlite3_exec(db, "PRAGMA synchronous = NORMAL;", nil, nil, nil)
      sqlite3_exec(
        db,
        """
        CREATE TABLE IF NOT EXISTS history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            command TEXT NOT NULL,
            timestamp REAL NOT NULL
        );
        """,
        nil,
        nil,
        nil
      )
    }
  }

  /// 從資料庫載入所有歷史紀錄（按時間由舊至新排序）。
  public func load() -> [String] {
    guard FileManager.default.fileExists(atPath: historyURL.path) else { return [] }
    return withDatabase { db in
      var stmt: OpaquePointer?
      var results: [String] = []
      let query = "SELECT command FROM history ORDER BY id ASC;"
      if sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK {
        while sqlite3_step(stmt) == SQLITE_ROW {
          if let cStr = sqlite3_column_text(stmt, 0) {
            results.append(String(cString: cStr))
          }
        }
        sqlite3_finalize(stmt)
      }
      return results
    } ?? []
  }

  /// 將單一條目追加寫入資料庫（自動跳過空白與連續相同指令）。
  public func append(_ entry: String) {
    let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    _ = withDatabase { db in
      // 檢查是否與最後一筆紀錄重複
      var checkStmt: OpaquePointer?
      let checkQuery = "SELECT command FROM history ORDER BY id DESC LIMIT 1;"
      if sqlite3_prepare_v2(db, checkQuery, -1, &checkStmt, nil) == SQLITE_OK {
        if sqlite3_step(checkStmt) == SQLITE_ROW,
          let cStr = sqlite3_column_text(checkStmt, 0),
          String(cString: cStr) == trimmed
        {
          sqlite3_finalize(checkStmt)
          return
        }
        sqlite3_finalize(checkStmt)
      }

      var insertStmt: OpaquePointer?
      let insertQuery = "INSERT INTO history (command, timestamp) VALUES (?, ?);"
      if sqlite3_prepare_v2(db, insertQuery, -1, &insertStmt, nil) == SQLITE_OK {
        sqlite3_bind_text(insertStmt, 1, trimmed, -1, sqliteTransient)
        sqlite3_bind_double(insertStmt, 2, Date().timeIntervalSince1970)
        sqlite3_step(insertStmt)
        sqlite3_finalize(insertStmt)
      }
    }
  }

  /// 將完整的歷史清單寫入資料庫（覆寫所有紀錄）。
  public func saveAll(_ entries: [String]) {
    _ = withDatabase { db in
      sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
      sqlite3_exec(db, "DELETE FROM history;", nil, nil, nil)

      var insertStmt: OpaquePointer?
      let insertQuery = "INSERT INTO history (command, timestamp) VALUES (?, ?);"
      if sqlite3_prepare_v2(db, insertQuery, -1, &insertStmt, nil) == SQLITE_OK {
        for entry in entries {
          let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { continue }
          sqlite3_reset(insertStmt)
          sqlite3_bind_text(insertStmt, 1, trimmed, -1, sqliteTransient)
          sqlite3_bind_double(insertStmt, 2, Date().timeIntervalSince1970)
          sqlite3_step(insertStmt)
        }
        sqlite3_finalize(insertStmt)
      }

      sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }
  }

  /// 清空歷史資料庫。
  public func clear() {
    _ = withDatabase { db in
      sqlite3_exec(db, "DELETE FROM history;", nil, nil, nil)
      sqlite3_exec(db, "VACUUM;", nil, nil, nil)
    }
  }
}
