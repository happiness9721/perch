import Foundation

/// 追蹤檢視 HTML 轉換器錯誤
public enum TraceViewRendererError: Error, Equatable, Sendable {
  /// 日誌目錄不存在
  case logsDirectoryMissing
  /// 找不到 trace jsonl 檔案（latest.jsonl 不存在且無 session 檔案）
  case traceJSONLNotFound
  /// HTML 轉換失敗
  case htmlRenderingFailed(String)
}

/// 將 `.perch/logs/latest.jsonl` 與 `latest.log` 轉換為適合人類閱讀的 HTML，
/// 並自動開啟預設瀏覽器。
public final class TraceViewRenderer: @unchecked Sendable {
  public let workspaceURL: URL
  public let logsDirectoryURL: URL
  public let traceJSONLURL: URL
  public let debugLogURL: URL

  private let isoFormatter: ISO8601DateFormatter
  private let displayFormatter: DateFormatter

  public init(
    workspaceURL: URL,
    logsDirectoryURL: URL? = nil
  ) {
    self.workspaceURL = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
    self.logsDirectoryURL =
      (logsDirectoryURL ?? self.workspaceURL.appendingPathComponent(".perch/logs"))
      .standardizedFileURL.resolvingSymlinksInPath()
    self.traceJSONLURL = self.logsDirectoryURL.appendingPathComponent("latest.jsonl")
    self.debugLogURL = self.logsDirectoryURL.appendingPathComponent("latest.log")

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    self.isoFormatter = iso

    let display = DateFormatter()
    display.dateFormat = "HH:mm:ss.SSS"
    display.locale = Locale(identifier: "en_US_POSIX")
    self.displayFormatter = display
  }

  /// 轉換 tracing jsonl 與 log 檔案為 HTML，並回傳生成的 HTML 檔案 URL。
  /// - Parameter autoOpen: 是否在轉換完成後自動以預設瀏覽器開啟 HTML 檔案（預設為 true）。
  /// - Throws: `TraceViewRendererError` 若日誌目錄不存在或轉換失敗。
  @discardableResult
  public func renderHTML(autoOpen: Bool = true) throws -> URL {
    guard FileManager.default.fileExists(atPath: logsDirectoryURL.path) else {
      throw TraceViewRendererError.logsDirectoryMissing
    }

    // 解析 trace 事件
    var traceEvents: [TraceEvent] = []
    if FileManager.default.fileExists(atPath: traceJSONLURL.path) {
      traceEvents = try parseTraceJSONL(at: traceJSONLURL)
    }

    // 解析 debug log 事件
    var debugEvents: [DebugEvent] = []
    if FileManager.default.fileExists(atPath: debugLogURL.path) {
      debugEvents = try parseDebugLog(at: debugLogURL)
    }

    // 合併時間軸（以時間戳排序）
    let timeline = mergeTimeline(traceEvents: traceEvents, debugEvents: debugEvents)

    // 產生 HTML 內容
    let html = buildHTML(timeline: timeline, traceEvents: traceEvents, debugEvents: debugEvents)

    // 寫入 HTML 檔案至 .perch/logs/trace_view_<timestamp>.html
    let htmlFileName = "trace_view_\(fileNameTimestamp()).html"
    let htmlURL = logsDirectoryURL.appendingPathComponent(htmlFileName)

    do {
      try html.data(using: .utf8)?.write(to: htmlURL, options: .atomic)
    } catch {
      throw TraceViewRendererError.htmlRenderingFailed(error.localizedDescription)
    }

    // 自動開啟 HTML（若啟用）
    if autoOpen {
      openHTML(at: htmlURL)
    }

    return htmlURL
  }

  // MARK: - Private Parsing

  private func parseTraceJSONL(at url: URL) throws -> [TraceEvent] {
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
      return []
    }

    var events: [TraceEvent] = []
    let lines = content.components(separatedBy: "\n").filter {
      !$0.trimmingCharacters(in: .whitespaces).isEmpty
    }

    for line in lines {
      guard let data = line.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      let timestamp = json["timestamp"] as? String ?? ""
      let event = json["event"] as? String ?? "trace"
      let title = json["title"] as? String ?? ""
      let model = json["model"] as? String
      let direction = json["direction"] as? String
      let statusCode = json["status_code"] as? Int
      let durationMs = json["duration_ms"] as? Int
      let errorType = json["error_type"] as? String
      let errorMessage = json["error"] as? String
      let attempt = json["attempt"] as? Int
      let maxRetries = json["max_retries"] as? Int
      let reason = json["reason"] as? String

      // 嘗試從 title 解析模型名稱（若 JSON 中未提供）
      let resolvedModel: String?
      if let model = model, !model.isEmpty {
        resolvedModel = model
      } else if let parsedModel = extractModelFromTitle(title) {
        resolvedModel = parsedModel
      } else {
        resolvedModel = nil
      }

      // 嘗試從 title 解析持續時間（若 JSON 中未提供）
      let resolvedDuration: Int?
      if let durationMs = durationMs {
        resolvedDuration = durationMs
      } else if let parsedDuration = extractDurationFromTitle(title) {
        resolvedDuration = parsedDuration
      } else {
        resolvedDuration = nil
      }

      // 嘗試從 title 解析狀態碼（若 JSON 中未提供）
      let resolvedStatusCode: Int?
      if let statusCode = statusCode {
        resolvedStatusCode = statusCode
      } else if let parsedStatus = extractStatusCodeFromTitle(title) {
        resolvedStatusCode = parsedStatus
      } else {
        resolvedStatusCode = nil
      }

      // 載荷內容（request payload 或 response），遮蔽機密資訊
      var payloadDisplay: String?
      if let payload = json["payload"] {
        payloadDisplay = formatPayload(payload)
      }
      if let response = json["response"] {
        payloadDisplay = formatPayload(response)
      }

      events.append(
        TraceEvent(
          timestamp: timestamp,
          event: event,
          title: title,
          model: resolvedModel,
          direction: direction,
          statusCode: resolvedStatusCode,
          durationMs: resolvedDuration,
          errorType: errorType,
          errorMessage: errorMessage,
          attempt: attempt,
          maxRetries: maxRetries,
          reason: reason,
          payloadDisplay: payloadDisplay
        ))
    }

    return events
  }

  private func parseDebugLog(at url: URL) throws -> [DebugEvent] {
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
      return []
    }

    var events: [DebugEvent] = []
    let lines = content.components(separatedBy: "\n").filter {
      !$0.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // 格式：[2026-11-05T15:31:35.162Z] [debug] message
    let lineRegex = try? NSRegularExpression(
      pattern: #"^\[([^\]]+)\]\s*\[([^\]]+)\]\s*(.*)$"#,
      options: []
    )

    for line in lines {
      let nsLine = line as NSString
      let range = NSRange(location: 0, length: nsLine.length)
      guard let match = lineRegex?.firstMatch(in: line, options: [], range: range),
        match.numberOfRanges >= 4
      else {
        // 非標準格式，直接當作純訊息
        events.append(
          DebugEvent(
            timestamp: "",
            category: "debug",
            message: line
          ))
        continue
      }

      let timestamp = nsLine.substring(with: match.range(at: 1))
      let category = nsLine.substring(with: match.range(at: 2))
      let message = nsLine.substring(with: match.range(at: 3))

      events.append(
        DebugEvent(
          timestamp: timestamp,
          category: category,
          message: message
        ))
    }

    return events
  }

  // MARK: - Timeline Merge

  private func mergeTimeline(
    traceEvents: [TraceEvent],
    debugEvents: [DebugEvent]
  ) -> [TimelineEntry] {
    var entries: [TimelineEntry] = []

    for ev in traceEvents {
      entries.append(
        TimelineEntry(
          timestamp: ev.timestamp,
          source: .trace,
          traceEvent: ev,
          debugEvent: nil
        ))
    }
    for ev in debugEvents {
      entries.append(
        TimelineEntry(
          timestamp: ev.timestamp,
          source: .debug,
          traceEvent: nil,
          debugEvent: ev
        ))
    }

    // 以時間戳排序（空字串排到最後）
    entries.sort { lhs, rhs in
      let l = lhs.timestamp
      let r = rhs.timestamp
      if l.isEmpty { return false }
      if r.isEmpty { return true }
      return l < r
    }

    return entries
  }

  // MARK: - HTML Building

  private func buildHTML(
    timeline: [TimelineEntry],
    traceEvents: [TraceEvent],
    debugEvents: [DebugEvent]
  ) -> String {
    let workspacePath = escapedHTML(workspaceURL.path)

    let stats = buildStatsSection(traceEvents: traceEvents, debugEvents: debugEvents)
    let timelineRows = buildTimelineRows(timeline: timeline)

    return """
      <!DOCTYPE html>
      <html lang="zh-TW">
      <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Perch Tracing View</title>
        <style>
          \(buildCSS())
        </style>
      </head>
      <body>
        <div class="container">
          <header class="header">
            <h1>🔍 Perch Tracing View</h1>
            <div class="workspace">Workspace: <code>\(workspacePath)</code></div>
            <div class="generated">生成時間：\(currentTimestampString())</div>
          </header>

          \(stats)

          <div class="timeline">
            <table>
              <thead>
                <tr>
                  <th>時間</th>
                  <th>來源</th>
                  <th>事件類型</th>
                  <th>模型</th>
                  <th>內容 / 訊息</th>
                  <th>詳情</th>
                </tr>
              </thead>
              <tbody>
                \(timelineRows)
              </tbody>
            </table>
          </div>

          <footer class="footer">
            <p>由 Perch Agent Harness 自動產生。僅供除錯與追蹤使用。</p>
          </footer>
        </div>
      </body>
      </html>
      """
  }

  private func buildCSS() -> String {
    return """
        * { box-sizing: border-box; }
        body {
          font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
          background: #f5f5f7;
          color: #1d1d1f;
          margin: 0;
          padding: 24px;
          line-height: 1.5;
        }
        .container {
          max-width: 1200px;
          margin: 0 auto;
          background: #ffffff;
          border-radius: 12px;
          box-shadow: 0 4px 12px rgba(0,0,0,0.08);
          overflow: hidden;
        }
        .header {
          background: linear-gradient(135deg, #007aff, #005bbb);
          color: #ffffff;
          padding: 24px 32px;
        }
        .header h1 {
          margin: 0 0 8px 0;
          font-size: 24px;
          font-weight: 600;
        }
        .workspace {
          font-size: 14px;
          opacity: 0.9;
          margin-bottom: 4px;
        }
        .generated {
          font-size: 12px;
          opacity: 0.8;
        }
        .stats {
          display: flex;
          gap: 16px;
          padding: 16px 32px;
          background: #f9f9f9;
          border-bottom: 1px solid #e5e5e5;
        }
        .stat-card {
          flex: 1;
          background: #ffffff;
          border: 1px solid #e5e5e5;
          border-radius: 8px;
          padding: 12px 16px;
        }
        .stat-card .label {
          font-size: 12px;
          color: #86868b;
          text-transform: uppercase;
          letter-spacing: 0.5px;
          margin-bottom: 4px;
        }
        .stat-card .value {
          font-size: 20px;
          font-weight: 700;
          color: #1d1d1f;
        }
        .timeline {
          padding: 0;
        }
        table {
          width: 100%;
          border-collapse: collapse;
          font-size: 13px;
        }
        th, td {
          text-align: left;
          padding: 10px 16px;
          border-bottom: 1px solid #e5e5e5;
        }
        th {
          background: #f2f2f2;
          font-weight: 600;
          color: #86868b;
          font-size: 11px;
          text-transform: uppercase;
          letter-spacing: 0.5px;
          position: sticky;
          top: 0;
          z-index: 1;
        }
        tr:hover {
          background: #fafafa;
        }
        .time {
          font-family: "SF Mono", Menlo, Monaco, monospace;
          font-size: 12px;
          color: #6e6e73;
          white-space: nowrap;
        }
        .source {
          font-size: 11px;
          font-weight: 600;
          text-transform: uppercase;
          letter-spacing: 0.4px;
          padding: 2px 8px;
          border-radius: 4px;
        }
        .source.trace { background: #e3f2fd; color: #0d47a1; }
        .source.debug { background: #f3e5f5; color: #4a148c; }
        .badge {
          font-size: 11px;
          font-weight: 600;
          padding: 2px 8px;
          border-radius: 4px;
          text-transform: uppercase;
          letter-spacing: 0.4px;
        }
        .badge.request { background: #bbdefb; color: #0d47a1; }
        .badge.response { background: #c8e6c9; color: #1b5e20; }
        .badge.error { background: #ffcdd2; color: #b71c1c; }
        .badge.retry { background: #fff9c4; color: #f57f17; }
        .badge.trace { background: #e1bee7; color: #4a148c; }
        .model {
          font-family: "SF Mono", Menlo, Monaco, monospace;
          font-size: 12px;
          color: #6e6e73;
        }
        .message {
          font-size: 13px;
          white-space: pre-wrap;
          word-break: break-word;
        }
        .details {
          font-size: 12px;
          color: #86868b;
          font-family: "SF Mono", Menlo, Monaco, monospace;
          white-space: pre-wrap;
          word-break: break-word;
        }
        .details code {
          background: #f5f5f7;
          padding: 1px 4px;
          border-radius: 3px;
        }
        .duration {
          font-weight: 600;
          color: #007aff;
        }
        .footer {
          padding: 16px 32px;
          font-size: 12px;
          color: #86868b;
          border-top: 1px solid #e5e5e5;
          text-align: center;
        }
        code {
          font-family: "SF Mono", Menlo, Monaco, monospace;
          font-size: 12px;
          background: #f5f5f7;
          padding: 2px 6px;
          border-radius: 4px;
          color: #c51847;
        }
        .empty {
          padding: 32px;
          text-align: center;
          color: #86868b;
        }
      """
  }

  private func buildStatsSection(
    traceEvents: [TraceEvent],
    debugEvents: [DebugEvent]
  ) -> String {
    let requestCount = traceEvents.filter { $0.event == "request" }.count
    let responseCount = traceEvents.filter { $0.event == "response" }.count
    let errorCount = traceEvents.filter { $0.event == "error" }.count
    let retryCount = traceEvents.filter { $0.event == "retry" }.count
    let debugCount = debugEvents.count

    let totalDuration = traceEvents.compactMap { $0.durationMs }.reduce(0, +)

    return """
      <div class="stats">
        <div class="stat-card">
          <div class="label">請求 (Request)</div>
          <div class="value">\(requestCount)</div>
        </div>
        <div class="stat-card">
          <div class="label">回應 (Response)</div>
          <div class="value">\(responseCount)</div>
        </div>
        <div class="stat-card">
          <div class="label">錯誤 (Error)</div>
          <div class="value" style="color:#b71c1c;">\(errorCount)</div>
        </div>
        <div class="stat-card">
          <div class="label">重試 (Retry)</div>
          <div class="value" style="color:#f57f17;">\(retryCount)</div>
        </div>
        <div class="stat-card">
          <div class="label">除錯記錄 (Debug)</div>
          <div class="value">\(debugCount)</div>
        </div>
        <div class="stat-card">
          <div class="label">總耗時</div>
          <div class="value">\(totalDuration) ms</div>
        </div>
      </div>
      """
  }

  private func buildTimelineRows(timeline: [TimelineEntry]) -> String {
    guard !timeline.isEmpty else {
      return """
        <tr>
          <td colspan="6" class="empty">無追蹤記錄。請先啟用 tracing（/tracing on）並執行至少一輪對話。</td>
        </tr>
        """
    }

    return timeline.map { entry in
      switch entry.source {
      case .trace:
        guard let ev = entry.traceEvent else { return "" }
        return buildTraceRow(event: ev)
      case .debug:
        guard let ev = entry.debugEvent else { return "" }
        return buildDebugRow(event: ev)
      }
    }.joined(separator: "\n")
  }

  private func buildTraceRow(event: TraceEvent) -> String {
    let time = formatDisplayTime(event.timestamp) ?? "—"
    let badgeClass: String
    let badgeText: String
    let modelCell: String
    let messageCell: String
    let detailsCell: String

    switch event.event {
    case "request":
      badgeClass = "badge request"
      badgeText = "Request"
      modelCell = event.model.map { "<span class='model'>\(escapedHTML($0))</span>" } ?? "—"
      messageCell =
        event.payloadDisplay.map {
          "<span class='message'>📤 \(escapedHTML($0))</span>"
        } ?? "<span class='message'>📤 發送模型請求</span>"
      var details = "方向: 輸出 (outgoing)"
      if let status = event.statusCode {
        details += ", 狀態碼: \(status)"
      }
      if let dur = event.durationMs {
        details += ", 耗時: <span class='duration'>\(dur)ms</span>"
      }
      detailsCell = "<span class='details'>\(details)</span>"

    case "response":
      badgeClass = "badge response"
      badgeText = "Response"
      modelCell = event.model.map { "<span class='model'>\(escapedHTML($0))</span>" } ?? "—"
      messageCell =
        event.payloadDisplay.map {
          "<span class='message'>📥 \(escapedHTML($0))</span>"
        } ?? "<span class='message'>📥 接收模型回應</span>"
      var details = "方向: 輸入 (incoming)"
      if let status = event.statusCode {
        details += ", 狀態碼: \(status)"
      }
      if let dur = event.durationMs {
        details += ", 耗時: <span class='duration'>\(dur)ms</span>"
      }
      detailsCell = "<span class='details'>\(details)</span>"

    case "error":
      badgeClass = "badge error"
      badgeText = "Error"
      modelCell = event.model.map { "<span class='model'>\(escapedHTML($0))</span>" } ?? "—"
      messageCell =
        "<span class='message' style='color:#b71c1c;'>⚠ \(escapedHTML(event.errorMessage ?? event.title))</span>"
      var details = "類型: \(event.errorType ?? "unknown")"
      if let dur = event.durationMs {
        details += ", 耗時: <span class='duration'>\(dur)ms</span>"
      }
      detailsCell = "<span class='details'>\(details)</span>"

    case "retry":
      badgeClass = "badge retry"
      badgeText = "Retry"
      modelCell = event.model.map { "<span class='model'>\(escapedHTML($0))</span>" } ?? "—"
      let attemptText = event.attempt.map { "\($0)" } ?? "?"
      let maxText = event.maxRetries.map { "\($0)" } ?? "?"
      messageCell =
        "<span class='message'>𔃲 重試 \(attemptText)/\(maxText): \(escapedHTML(event.reason ?? "未知原因"))</span>"
      detailsCell = "<span class='details'>模型: \(escapedHTML(event.model ?? "unknown"))</span>"

    default:
      badgeClass = "badge trace"
      badgeText = "Trace"
      modelCell = event.model.map { "<span class='model'>\(escapedHTML($0))</span>" } ?? "—"
      messageCell = "<span class='message'>ℹ \(escapedHTML(event.title))</span>"
      detailsCell = "<span class='details'>\(event.contentDisplay ?? "")</span>"
    }

    return """
      <tr>
        <td class="time">\(time)</td>
        <td><span class="source trace">trace</span></td>
        <td><span class="\(badgeClass)">\(badgeText)</span></td>
        <td>\(modelCell)</td>
        <td>\(messageCell)</td>
        <td>\(detailsCell)</td>
      </tr>
      """
  }

  private func buildDebugRow(event: DebugEvent) -> String {
    let time = formatDisplayTime(event.timestamp) ?? "—"
    let categoryClass: String
    let categoryLabel: String
    let icon: String

    switch event.category {
    case "step":
      categoryClass = "source trace"
      categoryLabel = "step"
      icon = "👣"
    case "model":
      categoryClass = "source debug"
      categoryLabel = "model"
      icon = "🤖"
    case "tool":
      categoryClass = "source debug"
      categoryLabel = "tool"
      icon = "🔧"
    case "retry":
      categoryClass = "source debug"
      categoryLabel = "retry"
      icon = "𔃲"
    case "timeout":
      categoryClass = "source debug"
      categoryLabel = "timeout"
      icon = "⏱"
    case "cancel":
      categoryClass = "source debug"
      categoryLabel = "cancel"
      icon = "✖"
    case "task":
      categoryClass = "source debug"
      categoryLabel = "task"
      icon = "✅"
    case "error":
      categoryClass = "source debug"
      categoryLabel = "error"
      icon = "⚠"
    default:
      categoryClass = "source debug"
      categoryLabel = event.category
      icon = "•"
    }

    return """
      <tr>
        <td class="time">\(time)</td>
        <td><span class="\(categoryClass)">\(categoryLabel)</span></td>
        <td><span class="badge trace">Debug</span></td>
        <td>—</td>
        <td><span class='message'>\(icon) \(escapedHTML(event.message))</span></td>
        <td><span class='details'>類別: \(escapedHTML(event.category))</span></td>
      </tr>
      """
  }

  // MARK: - Helpers

  private func formatPayload(_ value: Any) -> String {
    if let dict = value as? [String: Any] {
      let sanitized = TraceLogger.sanitize(dict)  // 使用 TraceLogger 的 sanitize 邏輯（若可存取）
      do {
        let data = try JSONSerialization.data(
          withJSONObject: sanitized, options: [.sortedKeys, .prettyPrinted])
        if let str = String(data: data, encoding: .utf8) {
          return str
        }
      } catch {}
      return "\(dict)"
    }
    return "\(value)"
  }

  private func formatDisplayTime(_ isoString: String) -> String? {
    guard !isoString.isEmpty,
      let date = isoFormatter.date(from: isoString)
    else { return nil }
    return displayFormatter.string(from: date)
  }

  private func fileNameTimestamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd_HHmmss"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    return formatter.string(from: Date())
  }

  private func currentTimestampString() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    return formatter.string(from: Date())
  }

  private func extractModelFromTitle(_ title: String) -> String? {
    // 格式如: "TRACE → MODEL: gpt-4o" 或 "TRACE ← MODEL: gpt-4o [HTTP 200, duration: 1500ms]"
    let marker = "TRACE → MODEL: "
    if let range = title.range(of: marker) {
      let rest = title[range.upperBound...]
      if let end = rest.firstIndex(where: { $0 == " " || $0 == "[" }) {
        return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
      }
      return String(rest).trimmingCharacters(in: .whitespaces)
    }
    let marker2 = "TRACE ← MODEL: "
    if let range = title.range(of: marker2) {
      let rest = title[range.upperBound...]
      if let end = rest.firstIndex(where: { $0 == " " || $0 == "[" }) {
        return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
      }
      return String(rest).trimmingCharacters(in: .whitespaces)
    }
    let marker3 = "TRACE ✖ ERROR: "
    if let range = title.range(of: marker3) {
      let rest = title[range.upperBound...]
      if let end = rest.firstIndex(where: { $0 == " " || $0 == "[" }) {
        return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
      }
      return String(rest).trimmingCharacters(in: .whitespaces)
    }
    return nil
  }

  private func extractDurationFromTitle(_ title: String) -> Int? {
    guard let range = title.range(of: "duration: ") else { return nil }
    let rest = title[range.upperBound...]
    let digits = rest.prefix(while: { $0.isNumber })
    return Int(digits)
  }

  private func extractStatusCodeFromTitle(_ title: String) -> Int? {
    guard let range = title.range(of: "HTTP ") else { return nil }
    let rest = title[range.upperBound...]
    let digits = rest.prefix(while: { $0.isNumber })
    return Int(digits)
  }

  private func escapedHTML(_ string: String) -> String {
    string
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "'", with: "&#39;")
  }

  private func openHTML(at url: URL) {
    #if canImport(Darwin)
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
      task.arguments = [url.path]
      try? task.run()
    #else
      // Linux: 嘗試 xdg-open
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/xdg-open")
      task.arguments = [url.path]
      try? task.run()
    #endif
  }
}

// MARK: - Data Models

private struct TraceEvent: Sendable {
  let timestamp: String
  let event: String
  let title: String
  let model: String?
  let direction: String?
  let statusCode: Int?
  let durationMs: Int?
  let errorType: String?
  let errorMessage: String?
  let attempt: Int?
  let maxRetries: Int?
  let reason: String?
  let payloadDisplay: String?
  var contentDisplay: String? {
    if let payloadDisplay = payloadDisplay {
      return payloadDisplay
    }
    if let errorMessage = errorMessage {
      return errorMessage
    }
    return title
  }
}

private struct DebugEvent: Sendable {
  let timestamp: String
  let category: String
  let message: String
}

private enum TimelineSource: Sendable {
  case trace
  case debug
}

private struct TimelineEntry: Sendable {
  let timestamp: String
  let source: TimelineSource
  let traceEvent: TraceEvent?
  let debugEvent: DebugEvent?
}

// MARK: - Sanitize Helper (仿照 TraceLogger.sanitizeObject)

extension TraceLogger {
  /// 遮蔽字典中的機密鍵值（api_key, authorization 等），供 TraceViewRenderer 使用。
  fileprivate static func sanitize(_ obj: [String: Any]) -> [String: Any] {
    var sanitized: [String: Any] = [:]
    for (k, v) in obj {
      let lower = k.lowercased()
      if lower == "authorization" || lower == "api_key" || lower == "apikey" {
        if let str = v as? String, str.count > 10 {
          sanitized[k] = String(str.prefix(7)) + "...***"
        } else {
          sanitized[k] = "***"
        }
      } else if let dict = v as? [String: Any] {
        sanitized[k] = sanitize(dict)
      } else if let arr = v as? [Any] {
        sanitized[k] = arr.map { sanitizeAny($0) }
      } else {
        sanitized[k] = v
      }
    }
    return sanitized
  }

  private static func sanitizeAny(_ value: Any) -> Any {
    if let dict = value as? [String: Any] {
      return sanitize(dict)
    } else if let arr = value as? [Any] {
      return arr.map { sanitizeAny($0) }
    }
    return value
  }
}
