import Foundation

#if os(Linux)
  import CSQLite3
#else
  import SQLite3
#endif

public let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 封裝跨行程安全鎖定、目錄自動建立、連線生命週期管理與路徑正規化的輕量 SQLite 存儲基底。
public struct SQLiteStorage: Sendable {
  public let databaseURL: URL
  private let lock = NSLock()

  public init(databaseURL: URL) {
    self.databaseURL = databaseURL
  }

  /// 取得使用者家目錄下的 `.perch` 資料夾 URL
  public static func defaultPerchDirectory(
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    homeURL.appendingPathComponent(".perch")
  }

  /// 正規化工作區路徑，確保符號連結或相對路徑能夠精確比對
  public static func normalizeWorkspacePath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
  }

  /// 將工作區路徑編碼為 `~/.perch/agent/sessions/` 下的目錄名稱（參照 omp 慣例）。
  /// 例如家目錄下的 `~/Documents/happiness9721/perch` 會編碼為 `-Documents-happiness9721-perch`。
  public static func encodeWorkspaceDirectoryName(
    workspacePath: String,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> String {
    let normalizedWorkspace = normalizeWorkspacePath(workspacePath)
    let normalizedHome = normalizeWorkspacePath(homeURL.path)

    let relativeOrFull: String
    if normalizedWorkspace == normalizedHome {
      return "-"
    } else if normalizedHome != "/", normalizedWorkspace.hasPrefix(normalizedHome + "/") {
      relativeOrFull = String(normalizedWorkspace.dropFirst(normalizedHome.count))
    } else {
      relativeOrFull = normalizedWorkspace
    }

    let encoded = relativeOrFull.replacingOccurrences(of: "/", with: "-")
    return encoded.isEmpty ? "-" : encoded
  }

  /// 取得指定工作區對應於家目錄下的會話資料目錄 (`~/.perch/agent/sessions/<encoded-workspace>/`)
  public static func workspaceSessionDirectory(
    forWorkspacePath workspacePath: String,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    let encodedName = encodeWorkspaceDirectoryName(
      workspacePath: workspacePath,
      homeURL: homeURL
    )
    return defaultPerchDirectory(homeURL: homeURL)
      .appendingPathComponent("agent")
      .appendingPathComponent("sessions")
      .appendingPathComponent(encodedName)
  }

  /// 取得指定工作區對應於家目錄下的會話資料目錄 (`~/.perch/agent/sessions/<encoded-workspace>/`)
  public static func workspaceSessionDirectory(
    for workspaceURL: URL,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    workspaceSessionDirectory(forWorkspacePath: workspaceURL.path, homeURL: homeURL)
  }

  /// 取得指定工作區對應於家目錄下的 Tracing 與 Debug 日誌目錄 (`~/.perch/agent/sessions/<encoded-workspace>/tracing/`)
  public static func workspaceTracingDirectory(
    for workspaceURL: URL,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    workspaceSessionDirectory(for: workspaceURL, homeURL: homeURL)
      .appendingPathComponent("tracing")
  }

  /// 將家目錄下的檔案 URL 轉換為 `~/` 開頭的可讀顯示路徑；若不在家目錄內則回傳標準化絕對路徑。
  public static func displayPathWithTilde(
    _ url: URL,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> String {
    let resolvedParent = url.deletingLastPathComponent()
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let resolvedPath = resolvedParent.appendingPathComponent(url.lastPathComponent).path
    let normalizedHome = normalizeWorkspacePath(homeURL.path)

    if resolvedPath == normalizedHome {
      return "~"
    }
    if normalizedHome != "/", resolvedPath.hasPrefix(normalizedHome + "/") {
      return "~" + String(resolvedPath.dropFirst(normalizedHome.count))
    }

    let rawPath = url.standardizedFileURL.path
    let rawHome = homeURL.standardizedFileURL.path
    if rawPath == rawHome {
      return "~"
    }
    if rawHome != "/", rawPath.hasPrefix(rawHome + "/") {
      return "~" + String(rawPath.dropFirst(rawHome.count))
    }

    return resolvedPath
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
