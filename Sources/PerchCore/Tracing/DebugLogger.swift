import Foundation

/// 除錯用紀錄器，僅在 tracing 開啟時啟用。
/// 寫入 `~/.perch/agent/sessions/<workspace>/tracing/` 目錄，副檔名為 `.log`，
/// 內容為人類可讀的時間軸事件，用於分析 Running 過程卡住的原因。
public final class DebugLogger: @unchecked Sendable {
  public let workspaceURL: URL
  public let homeURL: URL
  public let logsDirectoryURL: URL
  public let sessionLogURL: URL
  public let latestLogURL: URL

  private let lock = NSLock()
  private var _isEnabled: Bool
  private var sessionFileHandle: FileHandle?
  private let isoFormatter: ISO8601DateFormatter

  public var isEnabled: Bool {
    get { lock.withLock { _isEnabled } }
    set { lock.withLock { _isEnabled = newValue } }
  }

  /// 最新 debug log 檔案的顯示路徑（位於 `~/.perch/agent/sessions/<workspace>/tracing/latest.log`）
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

    self.sessionLogURL = self.logsDirectoryURL.appendingPathComponent("debug_\(timestampStr).log")
    self.latestLogURL = self.logsDirectoryURL.appendingPathComponent("latest.log")

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    self.isoFormatter = iso
  }

  deinit {
    try? sessionFileHandle?.close()
  }

  /// 記錄一條除錯日誌行
  public func log(_ message: String, category: String = "debug") {
    guard isEnabled else { return }

    let timestamp = isoFormatter.string(from: Date())
    let line = "[\(timestamp)] [\(category)] \(message)\n"

    lock.withLock {
      do {
        if !FileManager.default.fileExists(atPath: logsDirectoryURL.path) {
          try FileManager.default.createDirectory(
            at: logsDirectoryURL, withIntermediateDirectories: true)
        }

        if sessionFileHandle == nil {
          if !FileManager.default.fileExists(atPath: sessionLogURL.path) {
            FileManager.default.createFile(atPath: sessionLogURL.path, contents: nil)
          }
          sessionFileHandle = FileHandle(forWritingAtPath: sessionLogURL.path)
          try sessionFileHandle?.seekToEnd()
        }

        if let lineData = line.data(using: .utf8) {
          try sessionFileHandle?.write(contentsOf: lineData)
          try? sessionFileHandle?.synchronize()
        }

        updateLatestSymlink()
      } catch {
        // 記錄失敗不影響 Agent Harness 主流程
      }
    }
  }

  /// 記錄步驟開始
  public func logStepStart(step: Int) {
    log("Step \(step) started", category: "step")
  }

  /// 記錄步驟結束
  public func logStepEnd(step: Int, reason: String) {
    log("Step \(step) ended: \(reason)", category: "step")
  }

  /// 記錄模型請求開始
  public func logModelRequestStarted(model: String) {
    log("Model request started: \(model)", category: "model")
  }

  /// 記錄模型回應結束
  public func logModelResponseFinished(model: String, durationMs: Int) {
    log("Model response finished: \(model) (\(durationMs)ms)", category: "model")
  }

  /// 記錄工具呼叫開始
  public func logToolCallStarted(toolName: String, summary: String) {
    log("Tool call started: \(toolName) | \(summary)", category: "tool")
  }

  /// 記錄工具呼叫結束
  public func logToolCallFinished(
    toolName: String,
    success: Bool,
    durationMs: Int
  ) {
    log(
      "Tool call finished: \(toolName) | success: \(success) | \(durationMs)ms",
      category: "tool")
  }

  /// 記錄重試事件
  public func logRetry(attempt: Int, maxRetries: Int, reason: String) {
    log("Retry \(attempt)/\(maxRetries): \(reason)", category: "retry")
  }

  /// 記錄逾時
  public func logTimeout(url: String, attempts: Int) {
    log("Request timeout: \(url) (attempts: \(attempts))", category: "timeout")
  }

  /// 記錄任務取消
  public func logCancelled() {
    log("Task cancelled by user", category: "cancel")
  }

  /// 記錄任務完成
  public func logTaskCompleted() {
    log("Task completed", category: "task")
  }

  /// 記錄錯誤
  public func logError(_ error: String) {
    log("Error: \(error)", category: "error")
  }

  /// 清除當前工作區對應的所有除錯日誌（包含 `~/.perch/agent/sessions/<workspace>/tracing` 目錄與 `latest.log` 連結）。
  /// 若日誌目錄不存在，則靜默忽略，不拋出錯誤。
  public func clearAllLogs() throws {
    lock.withLock {
      try? sessionFileHandle?.close()
      sessionFileHandle = nil

      if FileManager.default.fileExists(atPath: logsDirectoryURL.path) {
        try? FileManager.default.removeItem(at: logsDirectoryURL)
      }
    }
  }

  // MARK: - Private

  private func updateLatestSymlink() {
    do {
      let relativeSessionPath = sessionLogURL.lastPathComponent
      if let currentDest = try? FileManager.default.destinationOfSymbolicLink(
        atPath: latestLogURL.path),
        currentDest == relativeSessionPath
      {
        return
      }
      if FileManager.default.fileExists(atPath: latestLogURL.path)
        || (try? FileManager.default.attributesOfItem(atPath: latestLogURL.path)) != nil
      {
        try? FileManager.default.removeItem(at: latestLogURL)
      }
      try FileManager.default.createSymbolicLink(
        atPath: latestLogURL.path,
        withDestinationPath: relativeSessionPath)
    } catch {
      // 連結失敗不影響主流程
    }
  }
}
