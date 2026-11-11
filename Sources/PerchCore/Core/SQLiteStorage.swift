import Foundation
import SQLite3

public let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 封裝跨行程安全鎖定、目錄自動建立、連線生命週期管理與路徑正規化的輕量 SQLite 存儲基底。
public struct SQLiteStorage: Sendable {
  public let databaseURL: URL
  private let lock = NSLock()

  public init(databaseURL: URL) {
    self.databaseURL = databaseURL
  }

  /// 取得使用者家目錄下的 `.perch` 資料夾 URL
  public static func defaultPerchDirectory() -> URL {
    let home = FileManager.default.homeDirectoryForCurrentUser
    return home.appendingPathComponent(".perch")
  }

  /// 正規化工作區路徑，確保符號連結或相對路徑能夠精確比對
  public static func normalizeWorkspacePath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
  }

  /// 在鎖定與安全的目錄環境下執行資料庫操作，自動處理 busy timeout 與連線開關
  public func withDatabase<T>(
    busyTimeoutMs: Int32 = 5000,
    _ body: (OpaquePointer) throws -> T
  ) rethrows -> T? {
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

      sqlite3_busy_timeout(db, busyTimeoutMs)
      return try body(db)
    }
  }
}
