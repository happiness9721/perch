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

/// 將 `~/.perch/agent/sessions/<workspace>/tracing/latest.jsonl` 與 `latest.log` 轉換為適合人類閱讀的 HTML，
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
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
    logsDirectoryURL: URL? = nil
  ) {
    self.workspaceURL = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
    let resolvedLogsDir =
      logsDirectoryURL
      ?? SQLiteStorage.workspaceTracingDirectory(for: self.workspaceURL, homeURL: homeURL)
    self.logsDirectoryURL = resolvedLogsDir.standardizedFileURL.resolvingSymlinksInPath()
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

    // 寫入 HTML 檔案至 ~/.perch/agent/sessions/<workspace>/tracing/trace_view_<timestamp>.html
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

      var systemContents: [String] = []
      var toolCallNamesById: [String: String] = [:]
      for msg in messages {
        let role = msg["role"] as? String ?? ""
        if role == "system", let text = msg["content"] as? String,
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          systemContents.append(text)
        } else if role == "assistant",
          let toolCalls = msg["tool_calls"] as? [[String: Any]]
        {
          for tc in toolCalls {
            if let id = tc["id"] as? String,
              let fn = tc["function"] as? [String: Any],
              let name = fn["name"] as? String
            {
              toolCallNamesById[id] = name
            }
          }
        }
      }

      // 尋找尾端非 system 訊息作為請求焦點：
      // 若尾端是連續多筆 role == "tool"（例如上一輪模型同時發起多個 tool_calls），
      // 應收集整批連續的 tool 回傳訊息並依原始順序呈現。
      var lastRole: String?
      var lastContent: String?
      var focusedInputs: [(label: String, content: String)] = []
      var trailingToolMessages: [[String: Any]] = []

      let images = extractImages(from: dict)

      for msg in messages.reversed() {
        let role = msg["role"] as? String ?? ""
        if role == "system" {
          continue
        }
        if role == "tool" {
          lastRole = "tool"
          trailingToolMessages.append(msg)
          continue
        }
        if !trailingToolMessages.isEmpty {
          // 已收集完尾端所有連續的 tool 訊息，遇到前一則 assistant/user 即停止
          break
        }
        lastRole = role
        if let text = msg["content"] as? String, !text.isEmpty {
          lastContent = text
          focusedInputs.append((label: "最新輸入訊息 (\(role))", content: text))
        } else if let blocks = msg["content"] as? [[String: Any]] {
          var textParts: [String] = []
          var msgImageCount = 0
          for b in blocks {
            if let t = b["text"] as? String, !t.isEmpty {
              textParts.append(t)
            }
            let bType = b["type"] as? String ?? ""
            if bType == "image_url" || bType == "image" || b["image_url"] != nil {
              msgImageCount += 1
            }
          }
          let combinedText = textParts.joined(separator: "\n")
          let labelText =
            msgImageCount > 0
            ? "最新輸入訊息 (\(role) · 🖼️ \(msgImageCount) 張圖片附件)"
            : "最新輸入訊息 (\(role))"
          let contentText = combinedText.isEmpty ? "(附帶 \(msgImageCount) 張圖片附件)" : combinedText
          lastContent = contentText
          focusedInputs.append((label: labelText, content: contentText))
        } else if let toolCalls = msg["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
          let names = toolCalls.compactMap {
            ($0["function"] as? [String: Any])?["name"] as? String
          }
          let summary = "Tool calls: " + names.joined(separator: ", ")
          lastContent = summary
          focusedInputs.append((label: "最新輸入訊息 (\(role))", content: summary))
        }
        break
      }

      if focusedInputs.isEmpty, let contents = dict["contents"] as? [[String: Any]],
        let lastC = contents.last
      {
        let role = (lastC["role"] as? String) ?? "user"
        lastRole = role
        if let parts = lastC["parts"] as? [[String: Any]] {
          var textParts: [String] = []
          var partImageCount = 0
          for p in parts {
            if let t = p["text"] as? String, !t.isEmpty {
              textParts.append(t)
            }
            if p["inlineData"] != nil {
              partImageCount += 1
            }
          }
          let combinedText = textParts.joined(separator: "\n")
          let labelText =
            partImageCount > 0
            ? "最新輸入訊息 (\(role) · 🖼️ \(partImageCount) 張圖片附件)"
            : "最新輸入訊息 (\(role))"
          let contentText = combinedText.isEmpty ? "(附帶 \(partImageCount) 張圖片附件)" : combinedText
          lastContent = contentText
          focusedInputs.append((label: labelText, content: contentText))
        }
      }

      if !trailingToolMessages.isEmpty {
        let orderedTools = Array(trailingToolMessages.reversed())
        let total = orderedTools.count
        var previews: [String] = []
        for (idx, toolMsg) in orderedTools.enumerated() {
          let text = (toolMsg["content"] as? String) ?? ""
          let callId = toolMsg["tool_call_id"] as? String ?? ""
          let toolName = toolCallNamesById[callId]
          let label: String
          if total > 1 {
            if let toolName {
              label = "最新輸入訊息 (tool #\(idx + 1) · \(toolName))"
            } else {
              label = "最新輸入訊息 (tool #\(idx + 1))"
            }
          } else {
            if let toolName {
              label = "最新輸入訊息 (tool · \(toolName))"
            } else {
              label = "最新輸入訊息 (tool)"
            }
          }
          focusedInputs.append((label: label, content: text))
          let compact =
            text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if let toolName {
            previews.append("[\(toolName)] \(compact)")
          } else {
            previews.append(compact)
          }
        }
        lastContent = previews.joined(separator: " | ")
      }

      let oneLine: String
      let imageSummaryTag = images.count > 0 ? " [🖼️ \(images.count) 圖片]" : ""
      if let role = lastRole, let content = lastContent {
        let singleLine =
          content
          .replacingOccurrences(of: "\n", with: " ")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = singleLine.count > 96 ? String(singleLine.prefix(96)) + "…" : singleLine
        let roleTag: String
        if role == "user" {
          roleTag = "💬 User\(imageSummaryTag)"
        } else if role == "tool" {
          roleTag =
            trailingToolMessages.count > 1
            ? "🔧 Tool (\(trailingToolMessages.count))\(imageSummaryTag)"
            : "🔧 Tool\(imageSummaryTag)"
        } else {
          roleTag = "📨 \(role)\(imageSummaryTag)"
        }
        oneLine = "\(roleTag): \(truncated)"
      } else if images.count > 0 {
        oneLine = "📤 發送模型請求 (\(messageCount) 則訊息, 🖼️ \(images.count) 張圖片)"
      } else {
        oneLine = "📤 發送模型請求 (\(messageCount) 則訊息, \(toolCount) 個工具)"
      }

      return TraceHighlights(
        summaryLine: oneLine,
        messageCount: messageCount,
        toolCount: toolCount,
        systemContents: systemContents,
        focusedRole: lastRole,
        focusedContent: lastContent,
        focusedInputs: focusedInputs,
        images: images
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
      let promptDetails = usage?["prompt_tokens_details"] as? [String: Any]
      let cachedTokens =
        (promptDetails?["cached_tokens"] as? Int)
        ?? (usage?["cached_tokens"] as? Int)
        ?? (usage?["prompt_cache_hit_tokens"] as? Int)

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
        totalTokens: totalTokens,
        cachedTokens: cachedTokens
      )
    }

    return TraceHighlights()
  }

  private func extractImages(from dict: [String: Any]) -> [TraceImageInfo] {
    var images: [TraceImageInfo] = []

    // 1. OpenAI / Anthropic 訊息陣列格式: dict["messages"]
    if let messages = dict["messages"] as? [[String: Any]] {
      for msg in messages {
        if let contentArr = msg["content"] as? [[String: Any]] {
          for block in contentArr {
            let blockType = block["type"] as? String ?? ""
            if blockType == "image_url" || block["image_url"] != nil {
              let urlObj = block["image_url"] as? [String: Any]
              let urlStr = (urlObj?["url"] as? String) ?? (block["url"] as? String) ?? ""
              if !urlStr.isEmpty {
                let mime = Self.parseMediaTypeFromDataUrl(urlStr) ?? "image/png"
                let size = Self.estimateBase64ByteSize(from: urlStr)
                images.append(TraceImageInfo(mediaType: mime, byteSize: size, dataUrl: urlStr))
              }
            } else if blockType == "image" {
              let src = block["source"] as? [String: Any]
              let mime = (src?["media_type"] as? String) ?? "image/png"
              let data = (src?["data"] as? String) ?? ""
              let dataUrl = !data.isEmpty ? "data:\(mime);base64,\(data)" : nil
              let size = (data.count * 3) / 4
              images.append(TraceImageInfo(mediaType: mime, byteSize: size, dataUrl: dataUrl))
            }
          }
        }
      }
    }

    // 2. Google Gemini 格式: dict["contents"]
    if let contents = dict["contents"] as? [[String: Any]] {
      for c in contents {
        if let parts = c["parts"] as? [[String: Any]] {
          for p in parts {
            if let inline = p["inlineData"] as? [String: Any] {
              let mime = (inline["mimeType"] as? String) ?? "image/png"
              let data = (inline["data"] as? String) ?? ""
              let dataUrl = !data.isEmpty ? "data:\(mime);base64,\(data)" : nil
              let size = (data.count * 3) / 4
              images.append(TraceImageInfo(mediaType: mime, byteSize: size, dataUrl: dataUrl))
            }
          }
        }
      }
    }

    return images
  }

  private static func parseMediaTypeFromDataUrl(_ dataUrl: String) -> String? {
    guard dataUrl.hasPrefix("data:") else { return nil }
    let rest = dataUrl.dropFirst(5)
    if let semi = rest.firstIndex(of: ";") {
      return String(rest[..<semi])
    }
    return nil
  }

  private static func estimateBase64ByteSize(from dataUrlOrBase64: String) -> Int {
    if let comma = dataUrlOrBase64.firstIndex(of: ",") {
      let base64Part = dataUrlOrBase64[dataUrlOrBase64.index(after: comma)...]
      return (base64Part.count * 3) / 4
    }
    return (dataUrlOrBase64.count * 3) / 4
  }

  private static func formatByteSize(_ bytes: Int) -> String {
    if bytes < 1024 {
      return "\(bytes) B"
    } else if bytes < 1024 * 1024 {
      let kb = Double(bytes) / 1024.0
      return String(format: "%.1f KB", kb)
    } else {
      let mb = Double(bytes) / (1024.0 * 1024.0)
      return String(format: "%.1f MB", mb)
    }
  }

  private func sanitizePayloadForDisplay(_ dict: [String: Any]) -> [String: Any] {
    var sanitized: [String: Any] = [:]
    for (k, v) in dict {
      let lower = k.lowercased()
      if lower == "url", let str = v as? String, str.hasPrefix("data:image/") {
        if str.count > 120 {
          sanitized[k] =
            String(str.prefix(40)) + "... [base64 image data truncated, \(str.count) chars total]"
        } else {
          sanitized[k] = str
        }
      } else if lower == "data" || lower == "inlinedata", let str = v as? String, str.count > 200 {
        sanitized[k] =
          String(str.prefix(40)) + "... [base64 image data truncated, \(str.count) chars total]"
      } else if let nestedDict = v as? [String: Any] {
        sanitized[k] = sanitizePayloadForDisplay(nestedDict)
      } else if let arr = v as? [Any] {
        sanitized[k] = arr.map { (item: Any) -> Any in
          if let d = item as? [String: Any] {
            return sanitizePayloadForDisplay(d)
          }
          return item
        }
      } else {
        sanitized[k] = v
      }
    }
    return sanitized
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
          const container = this.closest('.content-section') || this.closest('.system-md-card');
          const pre = container?.querySelector('.copy-source') || container?.querySelector('.content-pre');
          if (!pre || !navigator.clipboard) return;
          const original = this.textContent;
          navigator.clipboard.writeText(pre.textContent).then(() => {
            this.textContent = '✓ 已複製';
            setTimeout(() => { this.textContent = original; }, 1500);
          });
        });
      });

      document.querySelectorAll('.system-md-btn').forEach(function(btn) {
        btn.addEventListener('click', function(e) {
          e.preventDefault();
          e.stopPropagation();
          const row = this.closest('details.row');
          if (!row) return;
          const panel = row.querySelector('.system-md-panel');
          if (!panel) return;
          if (!row.open) {
            row.open = true;
            panel.classList.add('is-open');
          } else {
            panel.classList.toggle('is-open');
          }
          const isOpen = panel.classList.contains('is-open');
          row.querySelectorAll('.system-md-btn').forEach(function(b) {
            b.classList.toggle('active', isOpen);
            if (b.dataset.labelOpen && b.dataset.labelClosed) {
              b.textContent = isOpen ? b.dataset.labelOpen : b.dataset.labelClosed;
            }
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
          grid-template-columns: repeat(4, 1fr);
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
        .stat-card.accent-pink { --card-accent: #ec4899; }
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
        .meta-tag.cache-hit {
          background: #d1fae5;
          color: #065f46;
        }
        .meta-tag.cache-miss {
          background: #f1f5f9;
          color: #64748b;
        }
        .meta-tag.image-tag {
          background: #fdf2f8;
          color: #be185d;
          border: 1px solid #fbcfe8;
        }
        .detail-chip.image-chip {
          background: #fdf2f8;
          color: #9d174d;
          border-color: #fbcfe8;
        }
        .image-attachment-card {
          margin: 12px 0;
          background: var(--bg-card);
          border: 1px solid #fbcfe8;
          border-radius: 8px;
          overflow: hidden;
        }
        .image-card-header {
          display: flex;
          align-items: center;
          gap: 8px;
          padding: 8px 14px;
          background: #fdf2f8;
          border-bottom: 1px solid #fbcfe8;
          font-size: 12px;
          font-weight: 600;
          color: #9d174d;
        }
        .image-gallery {
          display: flex;
          flex-wrap: wrap;
          gap: 16px;
          padding: 14px;
        }
        .image-item {
          display: flex;
          flex-direction: column;
          align-items: center;
          gap: 6px;
          padding: 8px;
          background: #ffffff;
          border: 1px solid var(--border);
          border-radius: 8px;
          box-shadow: 0 1px 3px rgba(0,0,0,0.05);
        }
        .image-thumb {
          max-height: 160px;
          max-width: 240px;
          object-fit: contain;
          border-radius: 4px;
          border: 1px solid var(--border);
        }
        .image-placeholder {
          width: 140px;
          height: 100px;
          display: flex;
          align-items: center;
          justify-content: center;
          background: #f8fafc;
          border-radius: 4px;
          border: 1px dashed var(--border);
          color: var(--text-secondary);
          font-size: 12px;
        }
        .image-meta {
          font-size: 11px;
          color: var(--text-secondary);
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
        }
        .cache-badge {
          display: inline-flex;
          align-items: center;
          gap: 3px;
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 11px;
          font-weight: 600;
          padding: 1px 7px;
          border-radius: 999px;
          background: #e2e8f0;
          color: #475569;
          margin: 0 2px;
        }
        .cache-badge.hit {
          background: #d1fae5;
          color: #065f46;
          border: 1px solid #a7f3d0;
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
        /* ---- System Content Markdown Viewer ---- */
        .system-md-btn {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          font-size: 11.5px;
          font-weight: 600;
          padding: 4px 10px;
          border-radius: 6px;
          border: 1px solid #c7d2fe;
          background: #eef2ff;
          color: #3730a3;
          cursor: pointer;
          transition: all 0.15s ease;
          white-space: nowrap;
        }
        .system-md-btn:hover {
          background: #e0e7ff;
          border-color: #a5b4fc;
          color: #1e1b4b;
        }
        .system-md-btn.active {
          background: #4f46e5;
          border-color: #4338ca;
          color: #ffffff;
        }
        .system-md-btn.compact {
          padding: 2px 8px;
          font-size: 11px;
        }
        .system-md-panel {
          display: none;
          flex-direction: column;
          gap: 12px;
          background: #f8fafc;
          border: 1px solid #c7d2fe;
          border-left: 4px solid #4f46e5;
          border-radius: 10px;
          padding: 14px 16px;
        }
        .system-md-panel.is-open {
          display: flex;
        }
        .system-md-card {
          background: #ffffff;
          border: 1px solid var(--border-color);
          border-radius: 8px;
          overflow: hidden;
        }
        .system-md-header {
          display: flex;
          align-items: center;
          justify-content: space-between;
          padding: 8px 14px;
          background: #f1f5f9;
          border-bottom: 1px solid var(--border-color);
        }
        .system-md-title {
          font-size: 11.5px;
          font-weight: 700;
          color: #334155;
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .md-body {
          padding: 14px 18px;
          font-size: 13px;
          line-height: 1.65;
          color: #1e293b;
          max-height: 520px;
          overflow-y: auto;
        }
        .md-heading {
          font-weight: 700;
          color: #0f172a;
          margin: 14px 0 6px 0;
          line-height: 1.35;
        }
        .md-heading:first-child {
          margin-top: 0;
        }
        .md-h1 {
          font-size: 17px;
          padding-bottom: 6px;
          border-bottom: 1px solid #e2e8f0;
          color: #1e3a8a;
        }
        .md-h2 {
          font-size: 15px;
          padding-bottom: 4px;
          border-bottom: 1px dashed #e2e8f0;
          color: #1e40af;
        }
        .md-h3 {
          font-size: 13.5px;
          color: #334155;
        }
        .md-syntax {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          color: #6366f1;
          font-weight: 600;
          margin-right: 6px;
          opacity: 0.75;
        }
        .md-p {
          margin: 6px 0;
        }
        .md-quote {
          margin: 8px 0;
          padding: 6px 12px;
          border-left: 3px solid #6366f1;
          background: #eef2ff;
          color: #312e81;
          border-radius: 0 6px 6px 0;
          font-size: 12.5px;
        }
        .md-list-item {
          margin: 3px 0;
          padding-left: 8px;
          display: flex;
          align-items: baseline;
          gap: 8px;
        }
        .md-bullet {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          color: #4f46e5;
          font-weight: 700;
          flex-shrink: 0;
        }
        .md-code-block {
          margin: 10px 0;
          border-radius: 8px;
          overflow: hidden;
          border: 1px solid #1e293b;
          background: #0f172a;
        }
        .md-code-lang {
          padding: 4px 12px;
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 10.5px;
          font-weight: 600;
          color: #93c5fd;
          background: #1e293b;
          text-transform: uppercase;
          letter-spacing: 0.05em;
        }
        .md-code-block pre {
          margin: 0;
          padding: 12px 14px;
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 12px;
          line-height: 1.5;
          color: #e2e8f0;
          white-space: pre-wrap;
          word-break: break-word;
          overflow-x: auto;
        }
        .md-inline-code {
          font-family: "SF Mono", Menlo, Monaco, Consolas, monospace;
          font-size: 12px;
          background: #f1f5f9;
          border: 1px solid #e2e8f0;
          padding: 1px 5px;
          border-radius: 4px;
          color: #be123c;
        }
        .md-bold {
          font-weight: 700;
          color: #0f172a;
        }
        .md-hr {
          border: none;
          border-top: 1px solid #cbd5e1;
          margin: 12px 0;
        }
        .md-table {
          width: 100%;
          border-collapse: collapse;
          margin: 10px 0;
          font-size: 12px;
        }
        .md-table th, .md-table td {
          border: 1px solid #cbd5e1;
          padding: 6px 10px;
          text-align: left;
        }
        .md-table th {
          background: #f1f5f9;
          font-weight: 700;
          color: #334155;
        }
        .copy-source {
          display: none;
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
          .stats {
            grid-template-columns: repeat(2, 1fr);
          }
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
        @media (max-width: 500px) {
          .stats {
            grid-template-columns: 1fr;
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
      if let hitRate = event.highlights.cacheHitRate {
        let cached = event.highlights.cachedTokens ?? 0
        let rateStr = String(format: "%.1f%%", hitRate)
        let cacheCls = cached > 0 ? "cache-hit" : "cache-miss"
        pills.append("<span class='meta-tag \(cacheCls)'>⚡ Cache \(cached) (\(rateStr))</span>")
      }
    } else if event.highlights.messageCount > 0 {
      pills.append(
        "<span class='meta-tag'>\(event.highlights.messageCount) msgs · \(event.highlights.toolCount) tools</span>"
      )
    }
    if !event.highlights.images.isEmpty {
      let count = event.highlights.images.count
      pills.append("<span class='meta-tag image-tag'>🖼️ \(count) 圖片</span>")
    }
    if !event.highlights.systemContents.isEmpty {
      let sysCount = event.highlights.systemContents.count
      pills.append(
        "<button type='button' class='system-md-btn compact' data-label-closed='📖 System (\(sysCount))' data-label-open='📖 隱藏 System'>📖 System (\(sysCount))</button>"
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
      let cached = event.highlights.cachedTokens ?? 0
      let hitRate = pTok > 0 ? (Double(cached) / Double(pTok)) * 100.0 : 0.0
      let rateStr = String(format: "%.1f%%", hitRate)
      let cacheBadgeClass = cached > 0 ? "cache-badge hit" : "cache-badge"
      chips.append(
        "<span class='detail-chip'><strong>Tokens:</strong> \(pTok) prompt <span class='\(cacheBadgeClass)'>⚡ cached: \(cached) · 命中率 \(rateStr)</span> + \(cTok) completion = <strong>\(tTok) total</strong></span>"
      )
    }
    if !event.highlights.images.isEmpty {
      let count = event.highlights.images.count
      chips.append(
        "<span class='detail-chip image-chip'><strong>圖片附件:</strong> 🖼️ \(count) 張已傳送至模型</span>"
      )
    }
    if !event.highlights.systemContents.isEmpty {
      let sysCount = event.highlights.systemContents.count
      chips.append(
        "<button type='button' class='system-md-btn' data-label-closed='📖 檢視 System Content (Markdown · \(sysCount) 則)' data-label-open='📖 隱藏 System Content (Markdown)'>📖 檢視 System Content (Markdown · \(sysCount) 則)</button>"
      )
    }
    sections.append("<div class=\"detail-chips\">\(chips.joined(separator: "\n"))</div>")

    // 1b. 圖片附件卡片展示
    if !event.highlights.images.isEmpty {
      var imageItems: [String] = []
      for (idx, img) in event.highlights.images.enumerated() {
        let sizeStr = img.byteSize.map { " · \(Self.formatByteSize($0))" } ?? ""
        let previewHTML: String
        if let dataUrl = img.dataUrl, !dataUrl.isEmpty {
          previewHTML =
            "<img src=\"\(escapedHTML(dataUrl))\" class=\"image-thumb\" alt=\"圖片 #\(idx + 1)\" />"
        } else {
          previewHTML = "<div class=\"image-placeholder\">🖼️ 無預覽</div>"
        }
        imageItems.append(
          """
          <div class="image-item">
            \(previewHTML)
            <div class="image-meta">#\(idx + 1) · \(escapedHTML(img.mediaType))\(sizeStr)</div>
          </div>
          """)
      }
      sections.append(
        """
        <div class="image-attachment-card">
          <div class="image-card-header">
            <span class="badge trace">🖼️ 圖片附件 (\(event.highlights.images.count))</span>
            <span>此請求包含 \(event.highlights.images.count) 張圖片附件成功傳送給視覺模型</span>
          </div>
          <div class="image-gallery">
            \(imageItems.joined(separator: "\n"))
          </div>
        </div>
        """)
    }

    // 1c. 可切換顯示的 System Content Markdown 語法 Highlight 面板
    if !event.highlights.systemContents.isEmpty {
      let sysCards = event.highlights.systemContents.enumerated().map { idx, sysText in
        let renderedMD = renderMarkdownHighlighted(sysText)
        let charCount = sysText.count
        return """
          <div class="system-md-card">
            <div class="system-md-header">
              <div class="system-md-title">
                <span class="badge trace">System #\(idx + 1)</span>
                <span>System Content · \(charCount) 字元 (Markdown Highlight)</span>
              </div>
              <button type="button" class="copy-btn">📋 複製 Markdown</button>
            </div>
            <pre class="copy-source">\(escapedHTML(sysText))</pre>
            <div class="md-body">\(renderedMD)</div>
          </div>
          """
      }.joined(separator: "\n")

      sections.append(
        """
        <div class="system-md-panel">
          \(sysCards)
        </div>
        """
      )
    }

    // 2. 結構化焦點卡片（讓使用者不必在數百行 JSON 中翻找關鍵內容）
    var cards: [String] = []
    if !event.highlights.focusedInputs.isEmpty {
      for item in event.highlights.focusedInputs {
        cards.append(
          """
          <div class="highlight-card">
            <div class="content-label">\(escapedHTML(item.label))</div>
            <pre class="highlight-pre">\(escapedHTML(item.content))</pre>
          </div>
          """
        )
      }
    } else if let role = event.highlights.focusedRole, let content = event.highlights.focusedContent
    {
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

    let totalPromptTokens = traceEvents.compactMap { $0.highlights.promptTokens }.reduce(0, +)
    let totalCachedTokens = traceEvents.compactMap { $0.highlights.cachedTokens }.reduce(0, +)
    let overallCacheRate =
      totalPromptTokens > 0
      ? (Double(totalCachedTokens) / Double(totalPromptTokens)) * 100.0
      : 0.0
    let overallCacheRateStr = String(format: "%.1f%%", overallCacheRate)

    let totalImages = traceEvents.map { $0.highlights.images.count }.reduce(0, +)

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
        <div class="stat-card accent-pink">
          <div class="label">圖片附件 (Images)</div>
          <div class="value" style="color:#db2777;">🖼️ \(totalImages)</div>
        </div>
        <div class="stat-card accent-indigo">
          <div class="label">總耗時 (Duration)</div>
          <div class="value">\(durationSec)<span class="subvalue">(\(totalDuration) ms)</span></div>
        </div>
        <div class="stat-card accent-green">
          <div class="label">快取命中率 (Cache Hit)</div>
          <div class="value">\(overallCacheRateStr)<span class="subvalue">(\(totalCachedTokens) / \(totalPromptTokens) tok)</span></div>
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
      </div>
      """
  }

  // MARK: - Helpers

  private func formatPayload(_ value: Any) -> String {
    if let dict = value as? [String: Any] {
      let sanitized = sanitizePayloadForDisplay(TraceLogger.sanitize(dict))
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

  /// 將 System Content 的 Markdown 文本轉換為具語法 Highlight 與排版的 HTML
  private func renderMarkdownHighlighted(_ markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    var htmlParts: [String] = []
    var inCodeBlock = false
    var codeLang = ""
    var codeLines: [String] = []
    var tableRows: [[String]] = []

    func flushTable() {
      guard !tableRows.isEmpty else { return }
      var tableHTML = "<table class=\"md-table\">"
      for (rowIdx, cells) in tableRows.enumerated() {
        // 略過純分隔列 (例如 | :--- | :--- |)
        let isSeparator = cells.allSatisfy { cell in
          let trimmed = cell.trimmingCharacters(in: .whitespaces)
          return !trimmed.isEmpty && trimmed.allSatisfy({ $0 == "-" || $0 == ":" || $0 == " " })
        }
        if isSeparator { continue }
        let tag = rowIdx == 0 ? "th" : "td"
        let rowCells = cells.map { "<\(tag)>\(renderInlineMarkdown($0))</\(tag)>" }.joined()
        tableHTML += "<tr>\(rowCells)</tr>"
      }
      tableHTML += "</table>"
      htmlParts.append(tableHTML)
      tableRows.removeAll()
    }

    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)

      if trimmed.hasPrefix("```") {
        flushTable()
        if inCodeBlock {
          let codeContent = escapedHTML(codeLines.joined(separator: "\n"))
          let langHeader =
            codeLang.isEmpty
            ? ""
            : "<div class=\"md-code-lang\">\(escapedHTML(codeLang))</div>"
          htmlParts.append(
            "<div class=\"md-code-block\">\(langHeader)<pre><code>\(codeContent)</code></pre></div>"
          )
          codeLines.removeAll()
          codeLang = ""
          inCodeBlock = false
        } else {
          inCodeBlock = true
          codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        continue
      }

      if inCodeBlock {
        codeLines.append(line)
        continue
      }

      // 表格列 (| ... |)
      if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.count > 2 {
        let inner = String(trimmed.dropFirst().dropLast())
        let cells = inner.components(separatedBy: "|").map {
          $0.trimmingCharacters(in: .whitespaces)
        }
        tableRows.append(cells)
        continue
      } else {
        flushTable()
      }

      if trimmed.isEmpty {
        continue
      }

      // 水平分隔線
      if trimmed == "---" || trimmed == "***" || trimmed == "___" {
        htmlParts.append("<hr class=\"md-hr\">")
        continue
      }

      // 標題 (# / ## / ### / ####)
      if trimmed.hasPrefix("#### ") {
        let text = String(trimmed.dropFirst(5))
        htmlParts.append(
          "<div class=\"md-heading md-h3\"><span class=\"md-syntax\">####</span>\(renderInlineMarkdown(text))</div>"
        )
        continue
      }
      if trimmed.hasPrefix("### ") {
        let text = String(trimmed.dropFirst(4))
        htmlParts.append(
          "<div class=\"md-heading md-h3\"><span class=\"md-syntax\">###</span>\(renderInlineMarkdown(text))</div>"
        )
        continue
      }
      if trimmed.hasPrefix("## ") {
        let text = String(trimmed.dropFirst(3))
        htmlParts.append(
          "<div class=\"md-heading md-h2\"><span class=\"md-syntax\">##</span>\(renderInlineMarkdown(text))</div>"
        )
        continue
      }
      if trimmed.hasPrefix("# ") {
        let text = String(trimmed.dropFirst(2))
        htmlParts.append(
          "<div class=\"md-heading md-h1\"><span class=\"md-syntax\">#</span>\(renderInlineMarkdown(text))</div>"
        )
        continue
      }

      // 引用區塊 (> ...)
      if trimmed.hasPrefix(">") {
        let text = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        htmlParts.append(
          "<blockquote class=\"md-quote\">\(renderInlineMarkdown(text))</blockquote>")
        continue
      }

      // 無序清單 (- / * )
      if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
        let text = String(trimmed.dropFirst(2))
        htmlParts.append(
          "<div class=\"md-list-item\"><span class=\"md-bullet\">•</span><span>\(renderInlineMarkdown(text))</span></div>"
        )
        continue
      }

      // 有序清單 (1. / 2. ...)
      if let dotIndex = trimmed.firstIndex(of: "."),
        trimmed[..<dotIndex].allSatisfy({ $0.isNumber }),
        trimmed.index(after: dotIndex) < trimmed.endIndex,
        trimmed[trimmed.index(after: dotIndex)] == " "
      {
        let numPrefix = String(trimmed[...dotIndex])
        let restStart = trimmed.index(dotIndex, offsetBy: 2)
        let text = String(trimmed[restStart...])
        htmlParts.append(
          "<div class=\"md-list-item\"><span class=\"md-bullet\">\(escapedHTML(numPrefix))</span><span>\(renderInlineMarkdown(text))</span></div>"
        )
        continue
      }

      htmlParts.append("<div class=\"md-p\">\(renderInlineMarkdown(line))</div>")
    }

    flushTable()
    if inCodeBlock && !codeLines.isEmpty {
      let codeContent = escapedHTML(codeLines.joined(separator: "\n"))
      htmlParts.append("<div class=\"md-code-block\"><pre><code>\(codeContent)</code></pre></div>")
    }

    return htmlParts.joined(separator: "\n")
  }

  /// 處理單行內的 Markdown 行內語法（`inline code` 與 **bold**）
  private func renderInlineMarkdown(_ text: String) -> String {
    // 先以反引號 ` 切分出 inline code 區段，避免 code 內容被當成粗體解析
    let parts = text.components(separatedBy: "`")
    var result = ""
    for (idx, part) in parts.enumerated() {
      if idx % 2 == 1 && idx < parts.count - 1 {
        result += "<code class=\"md-inline-code\">\(escapedHTML(part))</code>"
      } else {
        // 偶數段（或最後未閉合段）：處理 **bold**
        let boldParts = part.components(separatedBy: "**")
        for (bIdx, bPart) in boldParts.enumerated() {
          if bIdx % 2 == 1 && bIdx < boldParts.count - 1 {
            result += "<strong class=\"md-bold\">\(escapedHTML(bPart))</strong>"
          } else {
            if bIdx % 2 == 1 {
              result += "**" + escapedHTML(bPart)
            } else {
              result += escapedHTML(bPart)
            }
          }
        }
        if idx % 2 == 1 {
          result = "`" + result
        }
      }
    }
    return result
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

private struct TraceImageInfo: Sendable, Equatable {
  let mediaType: String
  let byteSize: Int?
  let dataUrl: String?
}

private struct TraceHighlights: Sendable {
  var summaryLine: String? = nil
  var messageCount: Int = 0
  var toolCount: Int = 0
  var systemContents: [String] = []
  var focusedRole: String? = nil
  var focusedContent: String? = nil
  var focusedInputs: [(label: String, content: String)] = []
  var images: [TraceImageInfo] = []
  var assistantContent: String? = nil
  var reasoningContent: String? = nil
  var toolCalls: [(name: String, arguments: String)] = []
  var promptTokens: Int? = nil
  var completionTokens: Int? = nil
  var totalTokens: Int? = nil
  var cachedTokens: Int? = nil

  var cacheHitRate: Double? {
    guard let prompt = promptTokens, prompt > 0 else { return nil }
    let cached = cachedTokens ?? 0
    return (Double(cached) / Double(prompt)) * 100.0
  }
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
