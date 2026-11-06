import Foundation

/// 全程式共用的持久化命令歷史管理。
/// 歷史紀錄儲存在 `~/.perch/.perch_history`，所有 Perch 工作階段共用同一份檔案。
public struct PersistentHistoryManager: Sendable {
  public static let shared = PersistentHistoryManager()

  private let historyURL: URL
  private let lock = NSLock()

  private init() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let perchDir = home.appendingPathComponent(".perch")
    self.historyURL = perchDir.appendingPathComponent(".perch_history")
  }

  /// 歷史檔案的絕對路徑（僅供偵錯/測試使用）。
  public var historyPath: String {
    historyURL.path
  }

  /// 僅供測試使用：以自訂檔案路徑初始化。
  internal init(historyURL: URL) {
    self.historyURL = historyURL
  }

  /// 從檔案載入所有歷史紀錄。若檔案不存在則回傳空陣列。
  public func load() -> [String] {
    lock.lock()
    defer { lock.unlock() }
    guard FileManager.default.fileExists(atPath: historyURL.path),
      let data = try? Data(contentsOf: historyURL),
      let content = String(data: data, encoding: .utf8)
    else { return [] }
    return
      content
      .split(separator: "\n", omittingEmptySubsequences: true)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  /// 將單一條目追加寫入歷史檔案。
  public func append(_ entry: String) {
    lock.lock()
    defer { lock.unlock() }
    let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    let dirPath = historyURL.deletingLastPathComponent().path
    try? FileManager.default.createDirectory(
      atPath: dirPath, withIntermediateDirectories: true, attributes: nil)

    if FileManager.default.fileExists(atPath: historyURL.path) {
      let handle = try? FileHandle(forWritingTo: historyURL)
      handle?.seekToEndOfFile()
      handle?.write("\(trimmed)\n".data(using: .utf8) ?? Data())
      handle?.closeFile()
    } else {
      try? "\(trimmed)\n".data(using: .utf8)?.write(to: historyURL)
    }
  }

  /// 將完整的歷史清單寫入檔案（覆寫）。
  public func saveAll(_ entries: [String]) {
    lock.lock()
    defer { lock.unlock() }
    let dirPath = historyURL.deletingLastPathComponent().path
    try? FileManager.default.createDirectory(
      atPath: dirPath, withIntermediateDirectories: true, attributes: nil)
    let content = entries.joined(separator: "\n")
    try? (content.isEmpty ? "" : content + "\n")
      .data(using: .utf8)?.write(to: historyURL, options: .atomic)
  }
}
