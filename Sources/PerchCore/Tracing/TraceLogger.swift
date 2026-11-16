import Foundation

public final class TraceLogger: @unchecked Sendable {
  public let workspaceURL: URL
  public let homeURL: URL
  public let logsDirectoryURL: URL
  public let sessionLogURL: URL
  public let latestLogURL: URL

  private let lock = NSLock()
  private var _isEnabled: Bool
  private var _entryCount: Int = 0
  private var sessionFileHandle: FileHandle?
  private let isoFormatter: ISO8601DateFormatter

  public var isEnabled: Bool {
    get { lock.withLock { _isEnabled } }
    set { lock.withLock { _isEnabled = newValue } }
  }

  public var entryCount: Int {
    lock.withLock { _entryCount }
  }

  /// 最新 trace log 檔案的顯示路徑（位於 `~/.perch/agent/sessions/<workspace>/tracing/latest.jsonl`）
  public var relativeLatestLogPath: String {
    SQLiteStorage.displayPathWithTilde(latestLogURL, homeURL: homeURL)
  }

  public init(
    workspaceURL: URL,
    isEnabled: Bool = true,
    sessionDate: Date = Date(),
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
    logsDirectoryURL: URL? = nil
  ) {
    self.workspaceURL = workspaceURL
    self.homeURL = homeURL
    self._isEnabled = isEnabled
    self.logsDirectoryURL =
      logsDirectoryURL
      ?? SQLiteStorage.workspaceTracingDirectory(for: workspaceURL, homeURL: homeURL)

    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd_HHmmss"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    let timestampStr = formatter.string(from: sessionDate)

    self.sessionLogURL = self.logsDirectoryURL.appendingPathComponent(
      "trace_\(timestampStr).jsonl")
    self.latestLogURL = self.logsDirectoryURL.appendingPathComponent("latest.jsonl")

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    self.isoFormatter = iso
  }

  deinit {
    try? sessionFileHandle?.close()
  }

  /// 產生標準的 Trace 回呼函式，供 LLMClient / ModelRegistry 使用
  public func makeTraceHandler() -> @Sendable (String, String) -> Void {
    return { [weak self] title, content in
      self?.log(title: title, content: content)
    }
  }

  /// 記錄底層 Tool / Model 傳來的 Trace 訊息，並轉為結構化 JSONL 寫入日誌檔
  public func log(title: String, content: String) {
    guard isEnabled else { return }

    var entry: [String: Any] = [
      "timestamp": isoFormatter.string(from: Date()),
      "title": title,
    ]

    if title.contains("TRACE → MODEL") {
      entry["event"] = "request"
      entry["direction"] = "outgoing"
      if let model = extractField(from: title, prefix: "TRACE → MODEL: ") {
        entry["model"] = model
      }
      entry["payload"] = parsePayload(content)
    } else if title.contains("TRACE ← MODEL") {
      entry["event"] = "response"
      entry["direction"] = "incoming"
      if let model = extractField(from: title, prefix: "TRACE ← MODEL: ") {
        entry["model"] = model
      }
      if let statusCode = extractStatusCode(from: title) {
        entry["status_code"] = statusCode
      }
      if let durationMs = extractDurationMs(from: title) {
        entry["duration_ms"] = durationMs
      }
      entry["response"] = parsePayload(content)
    } else if title.contains("TRACE ✖") {
      entry["event"] = "error"
      if let model = extractField(from: title, prefix: "TRACE ✖ ERROR: ") {
        entry["model"] = model
      }
      if let durationMs = extractDurationMs(from: title) {
        entry["duration_ms"] = durationMs
      }
      if content.lowercased().contains("timed out") || content.lowercased().contains("timeout") {
        entry["error_type"] = "timeout"
      } else {
        entry["error_type"] = "network_error"
      }
      entry["error"] = content
    } else {
      entry["event"] = "trace"
      entry["content"] = content
    }

    writeLine(entry)
  }

  /// 記錄重試事件 (Retry Event)
  public func logRetry(
    model: String? = nil,
    attempt: Int,
    maxRetries: Int,
    reason: String
  ) {
    guard isEnabled else { return }

    var entry: [String: Any] = [
      "timestamp": isoFormatter.string(from: Date()),
      "event": "retry",
      "attempt": attempt,
      "max_retries": maxRetries,
      "reason": reason,
    ]
    if let model {
      entry["model"] = model
    }

    writeLine(entry)
  }

  /// 記錄自訂結構化錯誤事件
  public func logError(
    model: String? = nil,
    url: String? = nil,
    errorType: String,
    error: String,
    durationMs: Int? = nil,
    attempt: Int? = nil
  ) {
    guard isEnabled else { return }

    var entry: [String: Any] = [
      "timestamp": isoFormatter.string(from: Date()),
      "event": "error",
      "error_type": errorType,
      "error": error,
    ]
    if let model { entry["model"] = model }
    if let url { entry["url"] = url }
    if let durationMs { entry["duration_ms"] = durationMs }
    if let attempt { entry["attempt"] = attempt }

    writeLine(entry)
  }

  /// 清除當前工作區對應的所有追蹤日誌（包含 `~/.perch/agent/sessions/<workspace>/tracing` 目錄與 `latest.jsonl` 連結）。
  /// 若日誌目錄不存在，則靜默忽略，不拋出錯誤。
  public func clearAllLogs() throws {
    lock.withLock {
      try? sessionFileHandle?.close()
      sessionFileHandle = nil

      if FileManager.default.fileExists(atPath: logsDirectoryURL.path) {
        try? FileManager.default.removeItem(at: logsDirectoryURL)
      }

      _entryCount = 0
    }
  }

  // MARK: - Private File I/O & Parsing Helpers

  private func writeLine(_ jsonObject: [String: Any]) {
    lock.withLock {
      guard _isEnabled else { return }

      do {
        if !FileManager.default.fileExists(atPath: logsDirectoryURL.path) {
          try FileManager.default.createDirectory(
            at: logsDirectoryURL, withIntermediateDirectories: true)
        }

        let sanitizedObject = Self.sanitize(jsonObject)
        let data = try JSONSerialization.data(
          withJSONObject: sanitizedObject, options: [.sortedKeys])
        guard var string = String(data: data, encoding: .utf8) else { return }
        string.append("\n")
        guard let lineData = string.data(using: .utf8) else { return }

        // 寫入 session 專屬日誌 (如 trace_20261104_221500.jsonl)
        if sessionFileHandle == nil {
          if !FileManager.default.fileExists(atPath: sessionLogURL.path) {
            FileManager.default.createFile(atPath: sessionLogURL.path, contents: nil)
          }
          sessionFileHandle = FileHandle(forWritingAtPath: sessionLogURL.path)
          try sessionFileHandle?.seekToEnd()
        }
        try sessionFileHandle?.write(contentsOf: lineData)

        // latest.jsonl 作為指向最新 session 檔案的軟連結，
        // 每次寫入新 session 日誌後重新指向，避免單一檔案無限增長
        updateLatestSymlink()

        _entryCount += 1
      } catch {
        // 記錄失敗不影響 Agent Harness 主流程
      }
    }
  }

  /// 將 latest.jsonl 軟連結指向目前的 session 日誌檔。
  /// 每次寫入新 trace 資料後都重新建立連結，確保一律固定指向最新一筆 trace 紀錄，
  /// 避免單一 latest.jsonl 無限累積導致檔案過大。
  private func updateLatestSymlink() {
    do {
      let relativeSessionPath = sessionLogURL.lastPathComponent
      if let currentDest = try? FileManager.default.destinationOfSymbolicLink(
        atPath: latestLogURL.path),
        currentDest == relativeSessionPath
      {
        return
      }
      // 若 latest.jsonl 已存在（舊檔案或舊連結），先移除
      if FileManager.default.fileExists(atPath: latestLogURL.path)
        || (try? FileManager.default.attributesOfItem(atPath: latestLogURL.path)) != nil
      {
        try? FileManager.default.removeItem(at: latestLogURL)
      }

      // 建立相對軟連結，指向目前的 session 日誌檔
      try FileManager.default.createSymbolicLink(
        atPath: latestLogURL.path,
        withDestinationPath: relativeSessionPath)
    } catch {
      // 連結失敗不影響主流程，latest.jsonl 可由讀取 session 檔案取代
    }
  }

  /// 遮蔽字典中的機密鍵值（api_key, authorization 等），供 TraceLogger 與 TraceViewRenderer 共用。
  static func sanitize(_ dict: [String: Any]) -> [String: Any] {
    var sanitized: [String: Any] = [:]
    for (k, v) in dict {
      let lower = k.lowercased()
      if lower == "authorization" || lower == "api_key" || lower == "apikey" {
        if let str = v as? String, str.count > 10 {
          sanitized[k] = String(str.prefix(7)) + "...***"
        } else {
          sanitized[k] = "***"
        }
      } else {
        sanitized[k] = sanitizeAny(v)
      }
    }
    return sanitized
  }

  private static func sanitizeAny(_ obj: Any) -> Any {
    if let dict = obj as? [String: Any] {
      return sanitize(dict)
    } else if let arr = obj as? [Any] {
      return arr.map { sanitizeAny($0) }
    }
    return obj
  }

  private func parsePayload(_ raw: String) -> Any {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let data = trimmed.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data)
    {
      return Self.sanitizeAny(json)
    }
    return trimmed
  }

  private func extractField(from title: String, prefix: String) -> String? {
    guard let range = title.range(of: prefix) else { return nil }
    let rest = title[range.upperBound...]
    if let spaceOrBracket = rest.firstIndex(where: { $0 == " " || $0 == "[" }) {
      return String(rest[..<spaceOrBracket]).trimmingCharacters(in: .whitespaces)
    }
    return String(rest).trimmingCharacters(in: .whitespaces)
  }

  private func extractStatusCode(from title: String) -> Int? {
    guard let httpRange = title.range(of: "HTTP ") else { return nil }
    let rest = title[httpRange.upperBound...]
    let digits = rest.prefix(while: { $0.isNumber })
    return Int(digits)
  }

  private func extractDurationMs(from title: String) -> Int? {
    guard let durRange = title.range(of: "duration: ") else { return nil }
    let rest = title[durRange.upperBound...]
    let digits = rest.prefix(while: { $0.isNumber })
    return Int(digits)
  }
}
