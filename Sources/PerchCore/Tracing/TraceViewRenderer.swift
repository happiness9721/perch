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
///
/// HTML 規格：
/// - 以純 CSS Tab 將 Trace (JSONL) 與 Debug (Log) 分離為兩個分頁。
/// - 每筆記錄皆為語意合法且可收合的 `<details>` row（搭配 CSS Grid 對齊欄位），
///   預設皆處於收合狀態，點擊摘要列即可展開查看結構化摘要與完整內容。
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

    // 解析 trace 事件（來自 latest.jsonl）
    var traceEvents: [TraceEvent] = []
    if FileManager.default.fileExists(atPath: traceJSONLURL.path) {
      traceEvents = try parseTraceJSONL(at: traceJSONLURL)
    }

    // 解析 debug log 事件（來自 latest.log）
    var debugEvents: [DebugEvent] = []
    if FileManager.default.fileExists(atPath: debugLogURL.path) {
      debugEvents = try parseDebugLog(at: debugLogURL)
    }

    // 合併時間軸（以時間戳排序，僅供統計區段使用）
    let timeline = mergeTimeline(traceEvents: traceEvents, debugEvents: debugEvents)

    // 產生 HTML 內容（trace 與 debug 分別置於各自 tab）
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

      // 載荷內容（request payload 或 response），遮蔽機密資訊並擷取結構化摘要
      var payloadDisplay: String?
      var rawPayloadDict: [String: Any]?
      if let payload = json["payload"] {
        payloadDisplay = formatPayload(payload)
        if let dict = payload as? [String: Any] {
          rawPayloadDict = TraceLogger.sanitize(dict)
        }
      }
      if let response = json["response"] {
        payloadDisplay = formatPayload(response)
        if let dict = response as? [String: Any] {
          rawPayloadDict = TraceLogger.sanitize(dict)
        }
      }

      let highlights = extractHighlights(event: event, dict: rawPayloadDict)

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
          payloadDisplay: payloadDisplay,
          highlights: highlights
        ))
    }

    return events
  }

  private func extractHighlights(event: String, dict: [String: Any]?) -> TraceHighlights {
    guard let dict = dict else { return TraceHighlights() }

    if event == "request" {
      let messages = dict["messages"] as? [[String: Any]] ?? []
      let tools = dict["tools"] as? [[String: Any]] ?? []
      let messageCount = messages.count
      let toolCount = tools.count

      // 尋找最後一則非 system 訊息作為請求焦點
      var lastRole: String?
      var lastContent: String?
      for msg in messages.reversed() {
        let role = msg["role"] as? String ?? ""
        if role != "system" {
          lastRole = role
          if let text = msg["content"] as? String, !text.isEmpty {
            lastContent = text
          } else if let toolCalls = msg["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
            let names = toolCalls.compactMap {
              ($0["function"] as? [String: Any])?["name"] as? String
            }
            lastContent = "Tool calls: " + names.joined(separator: ", ")
          }
          break
        }
      }

      let oneLine: String
      if let role = lastRole, let content = lastContent {
        let singleLine =
          content
          .replacingOccurrences(of: "\n", with: " ")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = singleLine.count > 96 ? String(singleLine.prefix(96)) + "…" : singleLine
        let roleTag = role == "user" ? "💬 User" : (role == "tool" ? "🔧 Tool" : "📨 \(role)")
        oneLine = "\(roleTag): \(truncated)"
      } else {
        oneLine = "📤 發送模型請求 (\(messageCount) 則訊息, \(toolCount) 個工具)"
      }

      return TraceHighlights(
        summaryLine: oneLine,
        messageCount: messageCount,
        toolCount: toolCount,
        focusedRole: lastRole,
        focusedContent: lastContent
      )
    } else if event == "response" {
      let choices = dict["choices"] as? [[String: Any]] ?? []
      let firstMessage = choices.first?["message"] as? [String: Any]
      let content = firstMessage?["content"] as? String
      let reasoning = firstMessage?["reasoning_content"] as? String
      let toolCalls = firstMessage?["tool_calls"] as? [[String: Any]] ?? []

      var extractedTools: [(name: String, arguments: String)] = []
      for tc in toolCalls {
        if let fn = tc["function"] as? [String: Any] {
          let name = fn["name"] as? String ?? "tool"
          let args = fn["arguments"] as? String ?? "{}"
          extractedTools.append((name: name, arguments: args))
        }
      }

      let usage = dict["usage"] as? [String: Any]
      let totalTokens = usage?["total_tokens"] as? Int
      let promptTokens = usage?["prompt_tokens"] as? Int
      let completionTokens = usage?["completion_tokens"] as? Int

      let oneLine: String
      if !extractedTools.isEmpty {
        let toolDesc = extractedTools.map { tc -> String in
          let compactArgs = tc.arguments
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
          let shortArgs =
            compactArgs.count > 42 ? String(compactArgs.prefix(42)) + "…" : compactArgs
          return "\(tc.name)(\(shortArgs))"
        }.joined(separator: ", ")
        oneLine = "🔧 呼叫工具: \(toolDesc)"
      } else if let text = content, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        let singleLine =
          text
          .replacingOccurrences(of: "\n", with: " ")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = singleLine.count > 96 ? String(singleLine.prefix(96)) + "…" : singleLine
        oneLine = "💬 \(truncated)"
      } else if let reason = reasoning,
        !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        let singleLine =
          reason
          .replacingOccurrences(of: "\n", with: " ")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = singleLine.count > 96 ? String(singleLine.prefix(96)) + "…" : singleLine
        oneLine = "💭 \(truncated)"
      } else {
        oneLine = "📥 接收模型回應"
      }

      return TraceHighlights(
        summaryLine: oneLine,
        assistantContent: content,
        reasoningContent: reasoning,
        toolCalls: extractedTools,
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        totalTokens: totalTokens
      )
    }

    return TraceHighlights()
  }

  private func parseDebugLog(at url: URL) throws -> [DebugEvent] {
    guard let content = try? String(contentsOf: url, encoding: .utf8) else {
      return []
    }

    var events: [DebugEvent] = []
    let rawLines = content.components(separatedBy: "\n")

    // 格式：[2026-11-05T15:31:35.162Z] [debug] message
    let lineRegex = try? NSRegularExpression(
      pattern: #"^\[([^\]]+)\]\s*\[([^\]]+)\]\s*(.*)$"#,
      options: []
    )

    for line in rawLines {
      if line.trimmingCharacters(in: .whitespaces).isEmpty {
        continue
      }
      let nsLine = line as NSString
      let range = NSRange(location: 0, length: nsLine.length)
      guard let match = lineRegex?.firstMatch(in: line, options: [], range: range),
        match.numberOfRanges >= 4
      else {
        // 多行延續內容：若已有前一筆事件，合併至前一筆事件的 message 中
        if !events.isEmpty {
          events[events.count - 1].message += "\n" + line
        } else {
          events.append(
            DebugEvent(
              timestamp: "",
              category: "debug",
              message: line
            ))
        }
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
    let traceRows = buildTraceRows(traceEvents: traceEvents)
    let debugRows = buildDebugRows(debugEvents: debugEvents)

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
            <div class="header-top">
              <div class="brand">
                <span class="brand-icon">🦅</span>
                <div>
                  <h1>Perch Tracing View</h1>
                  <div class="subtitle">Agent Execution &amp; Model Observability</div>
                </div>
              </div>
              <div class="header-meta">
                <div class="meta-pill">
                  <span class="meta-label">Workspace</span>
                  <code>\(workspacePath)</code>
                </div>
                <div class="meta-pill">
                  <span class="meta-label">Generated</span>
                  <span>\(currentTimestampString())</span>
                </div>
              </div>
            </div>
          </header>

          \(stats)

          <div class="tabs">
            <input type="radio" id="tab-trace" name="perch-tracing-tab" checked>
            <input type="radio" id="tab-debug" name="perch-tracing-tab">

            <label for="tab-trace" class="tab-label">
              <span>📋 Trace (JSONL)</span>
              <span class="tab-count">\(traceEvents.count)</span>
            </label>
            <label for="tab-debug" class="tab-label">
              <span>🪵 Debug (Log)</span>
              <span class="tab-count">\(debugEvents.count)</span>
            </label>

            <div class="tab-toolbar">
              <div class="search-box">
                <span class="search-icon">🔍</span>
                <input type="search" id="trace-search" placeholder="搜尋模型、工具或關鍵字..." autocomplete="off">
              </div>
              <button type="button" class="toolbar-btn" id="btn-expand-all">全部展開</button>
              <button type="button" class="toolbar-btn" id="btn-collapse-all">全部收合</button>
            </div>

            <div class="tab-panel" id="panel-trace">
              <div class="list-header trace-grid">
                <div>時間</div>
                <div>事件類型</div>
                <div>模型</div>
                <div>摘要預覽</div>
                <div class="align-right">狀態 / 耗時</div>
                <div></div>
              </div>
              <div class="rows-container">
                \(traceRows.isEmpty ? emptyTraceRow() : traceRows)
              </div>
            </div>

            <div class="tab-panel" id="panel-debug">
              <div class="list-header debug-grid">
                <div>時間</div>
                <div>分類</div>
                <div>訊息預覽</div>
                <div></div>
              </div>
              <div class="rows-container">
                \(debugRows.isEmpty ? emptyDebugRow() : debugRows)
              </div>
            </div>
          </div>

          <footer class="footer">
            <p>由 Perch Agent Harness 自動產生 · 點擊任一列即可展開完整 Payload 與除錯資訊</p>
          </footer>
        </div>
        <script>
          \(buildScript())
        </script>
      </body>
      </html>
      """
  }

  private func emptyTraceRow() -> String {
    """
    <div class="empty">無追蹤記錄 (No trace records)。請先啟用 tracing（/tracing on）並執行至少一輪對話。</div>
    """
  }

  private func emptyDebugRow() -> String {
    """
    <div class="empty">無除錯記錄 (No debug records)。</div>
    """
  }

  private func buildScript() -> String {
    """
    (function() {
      const searchInput = document.getElementById('trace-search');
      const expandBtn = document.getElementById('btn-expand-all');
      const collapseBtn = document.getElementById('btn-collapse-all');
      const tabTrace = document.getElementById('tab-trace');

      function activePanel() {
        return (tabTrace && tabTrace.checked)
          ? document.getElementById('panel-trace')
          : document.getElementById('panel-debug');
      }

      if (searchInput) {
        searchInput.addEventListener('input', function() {
          const q = this.value.trim().toLowerCase();
          const rows = document.querySelectorAll('details.row');
          rows.forEach(function(row) {
            if (!q) {
              row.style.display = '';
              return;
            }
            const text = row.textContent.toLowerCase();
            row.style.display = text.includes(q) ? '' : 'none';
          });
        });
      }

      if (expandBtn) {
        expandBtn.addEventListener('click', function() {
          const panel = activePanel();
          if (!panel) return;
          panel.querySelectorAll('details.row').forEach(function(r) {
            if (r.style.display !== 'none') r.open = true;
          });
        });
      }

      if (collapseBtn) {
        collapseBtn.addEventListener('click', function() {
          const panel = activePanel();
          if (!panel) return;
          panel.querySelectorAll('details.row').forEach(function(r) {
            r.open = false;
          });
        });
      }

      document.querySelectorAll('.copy-btn').forEach(function(btn) {
        btn.addEventListener('click', function(e) {
          e.stopPropagation();
          const pre = this.closest('.content-section')?.querySelector('.content-pre');
          if (!pre || !navigator.clipboard) return;
          const original = this.textContent;
          navigator.clipboard.writeText(pre.textContent).then(() => {
            this.textContent = '✓ 已複製';
            setTimeout(() => { this.textContent = original; }, 1500);
          });
        });
      });
    })();
    """
  }

  private func buildCSS() -> String {
    return """
        :root {
          --bg-page: #f1f5f9;
          --bg-surface: #ffffff;
          --bg-subtle: #f8fafc;
          --bg-code: #0f172a;
          --text-primary: #0f172a;
          --text-secondary: #475569;
          --text-muted: #64748b;
          --border-color: #e2e8f0;
          --border-hover: #cbd5e1;
          --accent: #2563eb;
          --accent-soft: #eff6ff;
          --radius-lg: 14px;
          --radius-md: 10px;
          --radius-sm: 6px;
        }
        * { box-sizing: border-box; }
        body {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
          background: var(--bg-page);
          color: var(--text-primary);
          margin: 0;
          padding: 28px 20px;
          line-height: 1.5;
          -webkit-font-smoothing: antialiased;
        }
        .container {
          max-width: 1360px;
          margin: 0 auto;
          background: var(--bg-surface);
          border-radius: var(--radius-lg);
          box-shadow: 0 10px 30px -5px rgba(15, 23, 42, 0.07), 0 4px 12px -2px rgba(15, 23, 42, 0.04);
          border: 1px solid var(--border-color);
          overflow: hidden;
        }

        /* ---- Header ---- */
        .header {
          background: linear-gradient(135deg, #0f172a 0%, #1e293b 60%, #1e3a8a 100%);
          color: #ffffff;
          padding: 24px 32px;
        }
        .header-top {
          display: flex;
          align-items: center;
          justify-content: space-between;
          flex-wrap: wrap;
          gap: 16px;
        }
        .brand {
          display: flex;
          align-items: center;
          gap: 14px;
        }
        .brand-icon {
          font-size: 28px;
          line-height: 1;
          background: rgba(255, 255, 255, 0.1);
          border: 1px solid rgba(255, 255, 255, 0.16);
          width: 48px;
          height: 48px;
          border-radius: 12px;
          display: flex;
          align-items: center;
          justify-content: center;
        }
        .header h1 {
          margin: 0;
          font-size: 22px;
          font-weight: 700;
          letter-spacing: -0.02em;
        }
        .subtitle {
          font-size: 12px;
          color: #94a3b8;
          margin-top: 2px;
          font-weight: 500;
        }
        .header-meta {
          display: flex;
          flex-wrap: wrap;
          gap: 10px;
        }
        .meta-pill {
          display: inline-flex;
          align-items: center;
          gap: 8px;
          background: rgba(15, 23, 42, 0.45);
          border: 1px solid rgba(255, 255, 255, 0.14);
          padding: 6px 12px;
          border-radius: 8px;
          font-size: 12px;
          color: #e2e8f0;
        }
        .meta-label {
          color: #94a3b8;
          font-weight: 600;
          text-transform: uppercase;
          font-size: 10px;
          letter-spacing: 0.05em;
        }
        .meta-pill code {
          background: transparent;
          color: #93c5fd;
          padding: 0;
          font-size: 12px;
        }

        /* ---- Stats Dashboard ---- */
        .stats {
          display: grid;
          grid-template-columns: repeat(auto-fit, minmax(170px, 1fr));
          gap: 14px;
          padding: 18px 32px;
          background: var(--bg-subtle);
          border-bottom: 1px solid var(--border-color);
        }
        .stat-card {
          background: var(--bg-surface);
          border: 1px solid var(--border-color);
          border-radius: var(--radius-md);
          padding: 14px 16px;
          position: relative;
          overflow: hidden;
          box-shadow: 0 1px 2px rgba(15, 23, 42, 0.03);
        }
        .stat-card::before {
          content: "";
          position: absolute;
          top: 0;
          left: 0;
          right: 0;
          height: 3px;
          background: var(--card-accent, #64748b);
        }
        .stat-card.accent-blue { --card-accent: #3b82f6; }
        .stat-card.accent-green { --card-accent: #10b981; }
        .stat-card.accent-red { --card-accent: #ef4444; }
        .stat-card.accent-amber { --card-accent: #f59e0b; }
        .stat-card.accent-purple { --card-accent: #8b5cf6; }
        .stat-card.accent-indigo { --card-accent: #6366f1; }
        .stat-card .label {
          font-size: 11px;
          font-weight: 600;
          color: var(--text-muted);
          text-transform: uppercase;
          letter-spacing: 0.04em;
          margin-bottom: 6px;
        }
        .stat-card .value {
          font-size: 22px;
          font-weight: 700;
          color: var(--text-primary);
          font-variant-numeric: tabular-nums;
          line-height: 1.2;
        }
        .stat-card .subvalue {
          font-size: 11px;
          color: var(--text-muted);
          font-weight: 500;
          margin-left: 4px;
        }

        /* ---- Tabs & Toolbar ---- */
        .tabs {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          background: var(--bg-subtle);
        }
        .tabs > input[type="radio"] {
          display: none;
        }
        .tab-label {
          display: inline-flex;
          align-items: center;
          gap: 8px;
          padding: 14px 24px;
          font-size: 13px;
          font-weight: 600;
          color: var(--text-muted);
          background: transparent;
          cursor: pointer;
          border-bottom: 2px solid transparent;
          border-right: 1px solid var(--border-color);
          user-select: none;
          white-space: nowrap;
          transition: all 0.15s ease;
        }
        .tab-label:hover {
          color: var(--text-primary);
          background: rgba(255, 255, 255, 0.6);
        }
        .tab-count {
          font-size: 11px;
          font-weight: 700;
          padding: 1px 7px;
          border-radius: 999px;
          background: #e2e8f0;
          color: #475569;
        }
        #tab-trace:checked ~ label[for="tab-trace"],
        #tab-debug:checked ~ label[for="tab-debug"] {
          color: var(--accent);
          background: var(--bg-surface);
          border-bottom: 2px solid var(--accent);
        }
        #tab-trace:checked ~ label[for="tab-trace"] .tab-count,
        #tab-debug:checked ~ label[for="tab-debug"] .tab-count {
          background: #dbeafe;
          color: #1d4ed8;
        }
        .tab-toolbar {
          margin-left: auto;
          display: flex;
          align-items: center;
          gap: 8px;
          padding: 8px 24px;
        }
        .search-box {
          position: relative;
          display: flex;
          align-items: center;
        }
        .search-icon {
          position: absolute;
          left: 10px;
          font-size: 12px;
          pointer-events: none;
        }
        .search-box input {
          padding: 6px 12px 6px 30px;
          font-size: 12px;
          border: 1px solid var(--border-color);
          border-radius: 7px;
          background: var(--bg-surface);
          color: var(--text-primary);
          width: 220px;
          outline: none;
          transition: border-color 0.15s, width 0.2s;
        }
        .search-box input:focus {
          border-color: var(--accent);
          width: 280px;
          box-shadow: 0 0 0 3px rgba(37, 99, 235, 0.12);
        }
        .toolbar-btn {
          padding: 6px 12px;
          font-size: 12px;
          font-weight: 600;
          color: var(--text-secondary);
          background: var(--bg-surface);
          border: 1px solid var(--border-color);
          border-radius: 7px;
          cursor: pointer;
          transition: all 0.15s;
        }
        .toolbar-btn:hover {
          background: #f1f5f9;
          color: var(--text-primary);
          border-color: var(--border-hover);
        }
        .tab-panel {
          display: none;
          width: 100%;
          background: var(--bg-surface);
          border-top: 1px solid var(--border-color);
          padding: 20px 32px 28px;
        }
        #tab-trace:checked ~ #panel-trace,
        #tab-debug:checked ~ #panel-debug {
          display: block;
        }

        /* ---- Grid Columns & List Header ---- */
        .trace-grid {
          display: grid;
          grid-template-columns: 118px 106px minmax(150px, 210px) 1fr auto 24px;
          align-items: center;
          gap: 12px;
        }
        .debug-grid {
          display: grid;
          grid-template-columns: 118px 100px 1fr 24px;
          align-items: center;
          gap: 12px;
        }
        .list-header {
          padding: 10px 16px;
          background: var(--bg-subtle);
          border: 1px solid var(--border-color);
          border-radius: 8px;
          font-weight: 700;
          color: var(--text-muted);
          font-size: 11px;
          text-transform: uppercase;
          letter-spacing: 0.05em;
          margin-bottom: 8px;
          position: sticky;
          top: 8px;
          z-index: 5;
          box-shadow: 0 2px 6px rgba(15, 23, 42, 0.04);
        }
        .align-right {
          text-align: right;
        }

        /* ---- Collapsible Rows (details/summary) ---- */
        .rows-container {
          display: flex;
          flex-direction: column;
          gap: 6px;
        }
        details.row {
          border: 1px solid var(--border-color);
          border-left: 3px solid var(--row-accent, #cbd5e1);
          border-radius: 9px;
          background: var(--bg-surface);
          transition: border-color 0.15s, box-shadow 0.15s;
        }
        details.row:hover {
          border-color: var(--border-hover);
          border-left-color: var(--row-accent, #94a3b8);
        }
        details.row.event-request { --row-accent: #3b82f6; }
        details.row.event-response { --row-accent: #10b981; }
        details.row.event-error { --row-accent: #ef4444; }
        details.row.event-retry { --row-accent: #f59e0b; }
        details.row.category-step { --row-accent: #3b82f6; }
        details.row.category-model { --row-accent: #8b5cf6; }
        details.row.category-tool { --row-accent: #0ea5e9; }
        details.row.category-bash { --row-accent: #64748b; }
        details.row.category-error { --row-accent: #ef4444; }
        details.row.category-task { --row-accent: #10b981; }

        details.row[open] {
          box-shadow: 0 4px 14px rgba(15, 23, 42, 0.06);
          border-color: #cbd5e1;
          border-left-color: var(--row-accent, #3b82f6);
        }
        summary.row-summary {
          padding: 10px 16px;
          cursor: pointer;
          outline: none;
          list-style: none;
          font-size: 13px;
          background: var(--bg-surface);
          border-radius: 8px;
          transition: background 0.12s;
        }
        summary.row-summary::-webkit-details-marker {
          display: none;
        }
        summary.row-summary:hover {
          background: #f8fafc;
        }
        details.row[open] > summary.row-summary {
          background: #f8fafc;
          border-bottom: 1px solid var(--border-color);
          border-bottom-left-radius: 0;
          border-bottom-right-radius: 0;
        }
        .cell {
          min-width: 0;
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
        }
        .time {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 12px;
          color: var(--text-muted);
          font-variant-numeric: tabular-nums;
          display: flex;
          align-items: center;
          gap: 6px;
        }
        .row-index {
          font-size: 10px;
          color: #94a3b8;
          min-width: 24px;
        }
        .model {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 11.5px;
          color: var(--text-secondary);
          background: #f1f5f9;
          padding: 2px 7px;
          border-radius: 5px;
          border: 1px solid #e2e8f0;
          display: inline-block;
          max-width: 100%;
          overflow: hidden;
          text-overflow: ellipsis;
          vertical-align: middle;
        }
        .message-preview {
          font-size: 13px;
          color: var(--text-primary);
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
          display: block;
        }
        .meta-pills {
          display: inline-flex;
          align-items: center;
          gap: 6px;
          justify-content: flex-end;
        }
        .meta-tag {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 11px;
          font-weight: 600;
          padding: 2px 7px;
          border-radius: 5px;
          background: #f1f5f9;
          color: var(--text-secondary);
          white-space: nowrap;
        }
        .meta-tag.status-ok {
          background: #ecfdf5;
          color: #047857;
        }
        .meta-tag.status-err {
          background: #fef2f2;
          color: #b91c1c;
        }
        .meta-tag.duration {
          background: #eff6ff;
          color: #1d4ed8;
        }
        .meta-tag.tokens {
          background: #f5f3ff;
          color: #6d28d9;
        }

        /* ---- Badges ---- */
        .badge, .source {
          display: inline-flex;
          align-items: center;
          gap: 4px;
          font-size: 11px;
          font-weight: 700;
          padding: 2px 8px;
          border-radius: 6px;
          text-transform: uppercase;
          letter-spacing: 0.03em;
          white-space: nowrap;
        }
        .badge.request { background: #dbeafe; color: #1e40af; }
        .badge.response { background: #d1fae5; color: #065f46; }
        .badge.error { background: #fee2e2; color: #991b1b; }
        .badge.retry { background: #fef3c7; color: #92400e; }
        .badge.trace { background: #f3e8ff; color: #6b21a8; }

        .source.step { background: #dbeafe; color: #1e40af; }
        .source.model { background: #ede9fe; color: #5b21b6; }
        .source.tool { background: #e0f2fe; color: #0369a1; }
        .source.bash, .source.read, .source.write, .source.edit { background: #f1f5f9; color: #334155; }
        .source.task { background: #d1fae5; color: #065f46; }
        .source.error, .source.timeout, .source.cancel { background: #fee2e2; color: #991b1b; }
        .source.retry { background: #fef3c7; color: #92400e; }
        .source.debug, .source.trace { background: #f1f5f9; color: #475569; }

        .toggle {
          font-size: 10px;
          color: #94a3b8;
          text-align: right;
          transition: transform 0.15s ease;
        }
        details.row[open] .toggle::after {
          content: "▼";
          color: var(--accent);
        }
        details.row:not([open]) .toggle::after {
          content: "▶";
        }

        /* ---- Expanded Row Content ---- */
        .row-content {
          padding: 16px 20px;
          background: #ffffff;
          display: flex;
          flex-direction: column;
          gap: 14px;
        }
        .detail-chips {
          display: flex;
          flex-wrap: wrap;
          gap: 8px;
          align-items: center;
        }
        .detail-chip {
          font-size: 12px;
          background: var(--bg-subtle);
          border: 1px solid var(--border-color);
          padding: 4px 10px;
          border-radius: 6px;
          color: var(--text-secondary);
        }
        .detail-chip strong {
          color: var(--text-primary);
          font-weight: 600;
        }
        .highlight-grid {
          display: grid;
          grid-template-columns: repeat(auto-fit, minmax(300px, 1fr));
          gap: 12px;
        }
        .highlight-card {
          background: var(--bg-subtle);
          border: 1px solid var(--border-color);
          border-radius: 8px;
          padding: 12px 14px;
        }
        .highlight-card.reasoning {
          background: #faf5ff;
          border-color: #e9d5ff;
        }
        .highlight-card.tool-call {
          background: #f0f9ff;
          border-color: #bae6fd;
        }
        .highlight-card.error-card {
          background: #fef2f2;
          border-color: #fecaca;
        }
        .content-section {
          display: flex;
          flex-direction: column;
          gap: 6px;
        }
        .content-header {
          display: flex;
          align-items: center;
          justify-content: space-between;
        }
        .content-label {
          font-size: 11px;
          font-weight: 700;
          color: var(--text-muted);
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }
        .copy-btn {
          font-size: 11px;
          font-weight: 600;
          padding: 3px 9px;
          border-radius: 5px;
          border: 1px solid var(--border-color);
          background: var(--bg-subtle);
          color: var(--text-secondary);
          cursor: pointer;
        }
        .copy-btn:hover {
          background: #e2e8f0;
          color: var(--text-primary);
        }
        .content-pre {
          margin: 0;
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 12px;
          line-height: 1.55;
          background: var(--bg-code);
          color: #e2e8f0;
          padding: 14px 16px;
          border-radius: 8px;
          white-space: pre-wrap;
          word-break: break-word;
          overflow-x: auto;
          max-height: 460px;
          overflow-y: auto;
        }
        .highlight-pre {
          margin: 0;
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 12px;
          line-height: 1.5;
          white-space: pre-wrap;
          word-break: break-word;
          color: var(--text-primary);
          max-height: 220px;
          overflow-y: auto;
        }
        .details {
          font-size: 12px;
          color: var(--text-secondary);
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
        }
        .duration {
          font-weight: 600;
          color: var(--accent);
        }
        .empty {
          padding: 48px 24px;
          text-align: center;
          color: var(--text-muted);
          background: var(--bg-subtle);
          border: 1px dashed var(--border-color);
          border-radius: 10px;
          font-size: 14px;
        }
        code {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 12px;
          background: #f1f5f9;
          padding: 2px 6px;
          border-radius: 4px;
          color: #be123c;
        }
        .footer {
          padding: 16px 32px;
          font-size: 12px;
          color: var(--text-muted);
          background: var(--bg-subtle);
          border-top: 1px solid var(--border-color);
          text-align: center;
        }
        .footer p {
          margin: 0;
        }
        @media (max-width: 900px) {
          .trace-grid {
            grid-template-columns: 95px 90px 1fr 20px;
          }
          .trace-grid > .model-cell,
          .trace-grid > .meta-pills {
            display: none;
          }
          .list-header.trace-grid > div:nth-child(3),
          .list-header.trace-grid > div:nth-child(5) {
            display: none;
          }
        }
      """
  }

  // MARK: - Trace Rows (JSONL tab)

  private func buildTraceRows(traceEvents: [TraceEvent]) -> String {
    return traceEvents.enumerated().map { idx, ev in
      buildTraceRow(index: idx + 1, event: ev)
    }.joined(separator: "\n")
  }

  private func buildTraceRow(index: Int, event: TraceEvent) -> String {
    let time = formatDisplayTime(event.timestamp) ?? "—"
    let (badgeClass, badgeText, modelCell, previewCell, metaPills) = traceSummary(event: event)

    let summary = """
        <div class="cell time"><span class="row-index">#\(index)</span><span>\(time)</span></div>
        <div class="cell"><span class="\(badgeClass)">\(badgeText)</span></div>
        <div class="cell model-cell">\(modelCell)</div>
        <div class="cell"><span class="message-preview">\(previewCell)</span></div>
        <div class="cell meta-pills">\(metaPills)</div>
      """

    let content = buildTraceContent(event: event)

    return """
      <details class="row trace-row event-\(escapedHTML(event.event))">
        <summary class="row-summary trace-grid">\(summary)<span class="toggle"></span></summary>
        <div class="row-content">\(content)</div>
      </details>
      """
  }

  private func traceSummary(event: TraceEvent) -> (
    badgeClass: String, badgeText: String, modelCell: String, preview: String, metaPills: String
  ) {
    let modelHTML =
      event.model.map { "<span class='model' title='\(escapedHTML($0))'>\(escapedHTML($0))</span>" }
      ?? "<span class='details'>—</span>"

    var pills: [String] = []
    if let status = event.statusCode {
      let statusCls = (200..<300).contains(status) ? "status-ok" : "status-err"
      pills.append("<span class='meta-tag \(statusCls)'>HTTP \(status)</span>")
    }
    if let dur = event.durationMs {
      pills.append("<span class='meta-tag duration'>\(dur)ms</span>")
    }
    if let totalTokens = event.highlights.totalTokens {
      pills.append("<span class='meta-tag tokens'>\(totalTokens) tok</span>")
    } else if event.highlights.messageCount > 0 {
      pills.append(
        "<span class='meta-tag'>\(event.highlights.messageCount) msgs · \(event.highlights.toolCount) tools</span>"
      )
    }
    let pillsHTML = pills.joined()

    switch event.event {
    case "request":
      let summaryText = event.highlights.summaryLine ?? "📤 發送模型請求"
      return ("badge request", "↑ Request", modelHTML, escapedHTML(summaryText), pillsHTML)

    case "response":
      let summaryText = event.highlights.summaryLine ?? "📥 接收模型回應"
      return ("badge response", "↓ Response", modelHTML, escapedHTML(summaryText), pillsHTML)

    case "error":
      let preview = "⚠ \(escapedHTML(event.errorMessage ?? event.title))"
      return ("badge error", "✖ Error", modelHTML, preview, pillsHTML)

    case "retry":
      let attemptText = event.attempt.map { "\($0)" } ?? "?"
      let maxText = event.maxRetries.map { "\($0)" } ?? "?"
      let preview = "🔄 重試 \(attemptText)/\(maxText): \(escapedHTML(event.reason ?? "未知原因"))"
      return ("badge retry", "↻ Retry", modelHTML, preview, pillsHTML)

    default:
      let preview = "ℹ \(escapedHTML(event.title))"
      return ("badge trace", "Trace", modelHTML, preview, pillsHTML)
    }
  }

  private func buildTraceContent(event: TraceEvent) -> String {
    var sections: [String] = []

    // 1. 結構化屬性標籤列
    var chips: [String] = []
    chips.append(
      "<span class='detail-chip'><strong>方向:</strong> \(escapedHTML(event.direction ?? "—"))</span>"
    )
    if let model = event.model {
      chips.append("<span class='detail-chip'><strong>模型:</strong> \(escapedHTML(model))</span>")
    }
    if let status = event.statusCode {
      chips.append("<span class='detail-chip'><strong>狀態碼:</strong> HTTP \(status)</span>")
    }
    if let dur = event.durationMs {
      chips.append(
        "<span class='detail-chip'><strong>耗時:</strong> <span class='duration'>\(dur)ms</span></span>"
      )
    }
    if let pTok = event.highlights.promptTokens, let cTok = event.highlights.completionTokens,
      let tTok = event.highlights.totalTokens
    {
      chips.append(
        "<span class='detail-chip'><strong>Tokens:</strong> \(pTok) prompt + \(cTok) completion = \(tTok) total</span>"
      )
    }
    sections.append("<div class=\"detail-chips\">\(chips.joined(separator: "\n"))</div>")

    // 2. 結構化焦點卡片（讓使用者不必在數百行 JSON 中翻找關鍵內容）
    var cards: [String] = []
    if let role = event.highlights.focusedRole, let content = event.highlights.focusedContent {
      cards.append(
        """
        <div class="highlight-card">
          <div class="content-label">最新輸入訊息 (\(escapedHTML(role)))</div>
          <pre class="highlight-pre">\(escapedHTML(content))</pre>
        </div>
        """
      )
    }
    if let reasoning = event.highlights.reasoningContent,
      !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      cards.append(
        """
        <div class="highlight-card reasoning">
          <div class="content-label">💭 Reasoning (思維鏈)</div>
          <pre class="highlight-pre">\(escapedHTML(reasoning))</pre>
        </div>
        """
      )
    }
    if !event.highlights.toolCalls.isEmpty {
      let toolsList = event.highlights.toolCalls.map {
        "• \($0.name): \($0.arguments)"
      }.joined(separator: "\n")
      cards.append(
        """
        <div class="highlight-card tool-call">
          <div class="content-label">🔧 Tool Calls (\(event.highlights.toolCalls.count))</div>
          <pre class="highlight-pre">\(escapedHTML(toolsList))</pre>
        </div>
        """
      )
    }
    if let reply = event.highlights.assistantContent,
      !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      cards.append(
        """
        <div class="highlight-card">
          <div class="content-label">💬 Assistant 回應內容</div>
          <pre class="highlight-pre">\(escapedHTML(reply))</pre>
        </div>
        """
      )
    }
    if let errorMessage = event.errorMessage {
      cards.append(
        """
        <div class="highlight-card error-card">
          <div class="content-label">⚠ 錯誤訊息</div>
          <pre class="highlight-pre" style="color:#b91c1c;">\(escapedHTML(errorMessage))</pre>
        </div>
        """
      )
    }
    if !cards.isEmpty {
      sections.append("<div class=\"highlight-grid\">\(cards.joined(separator: "\n"))</div>")
    }

    // 3. Payload / Response 完整 JSON
    if let payload = event.payloadDisplay {
      sections.append(
        """
        <div class="content-section">
          <div class="content-header">
            <div class="content-label">完整 Payload (JSON)</div>
            <button type="button" class="copy-btn">📋 複製 JSON</button>
          </div>
          <pre class="content-pre">\(escapedHTML(payload))</pre>
        </div>
        """
      )
    }

    return sections.joined(separator: "\n")
  }

  // MARK: - Debug Rows (Log tab)

  private func buildDebugRows(debugEvents: [DebugEvent]) -> String {
    return debugEvents.enumerated().map { idx, ev in
      buildDebugRow(index: idx + 1, event: ev)
    }.joined(separator: "\n")
  }

  private func buildDebugRow(index: Int, event: DebugEvent) -> String {
    let time = formatDisplayTime(event.timestamp) ?? "—"
    let (categoryClass, categoryLabel, icon) = debugCategory(event.category)

    let lines = event.message.components(separatedBy: "\n")
    let firstLine = lines.first ?? event.message
    let extraBadge = lines.count > 1 ? " <span class='meta-tag'>+\(lines.count - 1) 行</span>" : ""

    let summary = """
        <div class="cell time"><span class="row-index">#\(index)</span><span>\(time)</span></div>
        <div class="cell"><span class="\(categoryClass)">\(escapedHTML(categoryLabel))</span></div>
        <div class="cell"><span class="message-preview">\(icon) \(escapedHTML(firstLine))\(extraBadge)</span></div>
      """

    let content = """
      <div class="detail-chips">
        <span class="detail-chip"><strong>類別:</strong> \(escapedHTML(event.category))</span>
        <span class="detail-chip"><strong>時間戳:</strong> \(escapedHTML(event.timestamp.isEmpty ? "—" : event.timestamp))</span>
      </div>
      <div class="content-section">
        <div class="content-header">
          <div class="content-label">完整訊息</div>
          <button type="button" class="copy-btn">📋 複製</button>
        </div>
        <pre class="content-pre">\(escapedHTML(event.message))</pre>
      </div>
      """

    return """
      <details class="row debug-row category-\(escapedHTML(event.category))">
        <summary class="row-summary debug-grid">\(summary)<span class="toggle"></span></summary>
        <div class="row-content">\(content)</div>
      </details>
      """
  }

  private func debugCategory(_ category: String) -> (cssClass: String, label: String, icon: String)
  {
    switch category {
    case "step":
      return ("source step", "step", "👣")
    case "model":
      return ("source model", "model", "🤖")
    case "tool":
      return ("source tool", "tool", "🔧")
    case "bash":
      return ("source bash", "bash", "💻")
    case "read":
      return ("source read", "read", "📖")
    case "write":
      return ("source write", "write", "✏️")
    case "edit":
      return ("source edit", "edit", "🩹")
    case "retry":
      return ("source retry", "retry", "🔄")
    case "timeout":
      return ("source timeout", "timeout", "⏱")
    case "cancel":
      return ("source cancel", "cancel", "✖")
    case "task":
      return ("source task", "task", "✅")
    case "error":
      return ("source error", "error", "⚠")
    default:
      return ("source debug", category, "•")
    }
  }

  // MARK: - Stats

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
    let durationSec = String(format: "%.1fs", Double(totalDuration) / 1000.0)

    return """
      <div class="stats">
        <div class="stat-card accent-blue">
          <div class="label">請求 (Request)</div>
          <div class="value">\(requestCount)</div>
        </div>
        <div class="stat-card accent-green">
          <div class="label">回應 (Response)</div>
          <div class="value">\(responseCount)</div>
        </div>
        <div class="stat-card accent-red">
          <div class="label">錯誤 (Error)</div>
          <div class="value" style="color:#dc2626;">\(errorCount)</div>
        </div>
        <div class="stat-card accent-amber">
          <div class="label">重試 (Retry)</div>
          <div class="value" style="color:#d97706;">\(retryCount)</div>
        </div>
        <div class="stat-card accent-purple">
          <div class="label">除錯記錄 (Debug)</div>
          <div class="value">\(debugCount)</div>
        </div>
        <div class="stat-card accent-indigo">
          <div class="label">總耗時 (Duration)</div>
          <div class="value">\(durationSec)<span class="subvalue">(\(totalDuration) ms)</span></div>
        </div>
      </div>
      """
  }

  // MARK: - Helpers

  private func formatPayload(_ value: Any) -> String {
    if let dict = value as? [String: Any] {
      let sanitized = TraceLogger.sanitize(dict)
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
      let task = Process()
      task.executableURL = URL(fileURLWithPath: "/usr/bin/xdg-open")
      task.arguments = [url.path]
      try? task.run()
    #endif
  }
}

// MARK: - Data Models

private struct TraceHighlights: Sendable {
  var summaryLine: String? = nil
  var messageCount: Int = 0
  var toolCount: Int = 0
  var focusedRole: String? = nil
  var focusedContent: String? = nil
  var assistantContent: String? = nil
  var reasoningContent: String? = nil
  var toolCalls: [(name: String, arguments: String)] = []
  var promptTokens: Int? = nil
  var completionTokens: Int? = nil
  var totalTokens: Int? = nil
}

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
  let highlights: TraceHighlights
}

private struct DebugEvent: Sendable {
  let timestamp: String
  let category: String
  var message: String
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
