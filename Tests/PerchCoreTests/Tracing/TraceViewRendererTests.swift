import Foundation
import PerchCore
import Testing

@Suite("追蹤檢視 HTML 轉換測試 (TraceViewRenderer)")
struct TraceViewRendererTests {

  @Test("✅ TraceViewRenderer 將空的 latest.jsonl 轉換為 HTML，包含標題與空訊息")
  func testRenderEmptyTraceJSONL() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_empty_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 建立空的 latest.jsonl 軟連結（或直接不建立，測試不存在時的行為）
    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    #expect(FileManager.default.fileExists(atPath: htmlURL.path))
    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("Perch Tracing View"))
    #expect(html.contains("trace_") || html.contains("無追蹤記錄") || html.contains("No trace records"))
  }

  @Test("✅ TraceViewRenderer 解析 request/response/error/retry 事件並呈現於 HTML")
  func testRenderTraceEvents() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_events_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    // 建立 session 日誌
    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLines = [
      #"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"messages":[{"role":"user","content":"Hello"}]}}"#,
      #"{"timestamp":"2026-11-05T00:00:01.500Z","title":"TRACE ← MODEL: gpt-4o [HTTP 200, duration: 1500ms]","event":"response","direction":"incoming","model":"gpt-4o","status_code":200,"duration_ms":1500,"response":{"content":"Hi"}}"#,
      #"{"timestamp":"2026-11-05T00:00:02.000Z","title":"TRACE ✖ ERROR: gpt-4o [duration: 5000ms]","event":"error","error_type":"timeout","error":"Request timed out","duration_ms":5000}"#,
      #"{"timestamp":"2026-11-05T00:00:03.000Z","event":"retry","attempt":1,"max_retries":3,"reason":"連線逾時","model":"gpt-4o"}"#,
    ]
    let jsonlContent = jsonlLines.joined(separator: "\n") + "\n"
    try jsonlContent.data(using: .utf8)?.write(to: sessionLog)

    // 建立 latest.jsonl 軟連結
    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("gpt-4o"))
    #expect(html.contains("request") || html.contains("Request"))
    #expect(html.contains("response") || html.contains("Response"))
    #expect(html.contains("error") || html.contains("Error"))
    #expect(html.contains("retry") || html.contains("Retry"))
    #expect(html.contains("1500") || html.contains("1500ms"))
    #expect(html.contains("5000") || html.contains("5000ms"))
    #expect(html.contains("Hello"))
    #expect(html.contains("Hi"))
    #expect(html.contains("timed out"))
  }

  @Test("✅ TraceViewRenderer 合併 latest.log 的除錯事件於 HTML 時間軸")
  func testRenderMergedDebugLog() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_debug_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    // 建立 debug log
    let debugLog = logsDir.appendingPathComponent("debug_20261105_000000.log")
    let debugContent = """
      [2026-11-05T00:00:00.500Z] [step] Step 1 started
      [2026-11-05T00:00:01.000Z] [model] Model request started: gpt-4o
      [2026-11-05T00:00:02.000Z] [tool] Tool call started: read | README.md
      [2026-11-05T00:00:03.000Z] [error] Error: connection lost
      """
    try debugContent.data(using: .utf8)?.write(to: debugLog)

    // 建立 latest.log 軟連結
    let latestLog = logsDir.appendingPathComponent("latest.log")
    try FileManager.default.createSymbolicLink(
      atPath: latestLog.path, withDestinationPath: debugLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("Step 1 started"))
    #expect(html.contains("Model request started"))
    #expect(html.contains("Tool call started"))
    #expect(html.contains("connection lost"))
    #expect(html.contains("gpt-4o"))
  }

  @Test("🛡️ TraceViewRenderer 於日誌目錄不存在時拋出錯誤")
  func testRenderThrowsWhenLogsDirectoryMissing() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_missing_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 不建立 .perch/tracing 目錄
    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)

    #expect(throws: TraceViewRendererError.self) {
      try renderer.renderHTML()
    }
  }

  @Test("✅ HTML 分為 Trace 與 Debug 兩個 Tab（JSONL 與 log 分離）")
  func testRenderHasSeparateTabs() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_tabs_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      #"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"messages":[{"role":"user","content":"Hello"}]}}"#
    try jsonlLine.data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    // Tab 切換用的 radio input
    #expect(html.contains("tab-trace"))
    #expect(html.contains("tab-debug"))
    // Tab 標籤
    #expect(html.contains("Trace (JSONL)"))
    #expect(html.contains("Debug (Log)"))
    // Tab 面板
    #expect(html.contains("panel-trace"))
    #expect(html.contains("panel-debug"))
  }

  @Test("✅ 每個 row 預設皆為收合狀態（details 沒有 open 屬性）")
  func testRenderRowsAreCollapsedByDefault() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_collapsed_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    // 建立一個 trace event
    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      #"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"messages":[{"role":"user","content":"Hello"}]}}"#
    try jsonlLine.data(using: .utf8)?.write(to: sessionLog)
    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    // 建立一個 debug event
    let debugLog = logsDir.appendingPathComponent("debug_20261105_000000.log")
    let debugContent = "[2026-11-05T00:00:00.500Z] [step] Step 1 started\n"
    try debugContent.data(using: .utf8)?.write(to: debugLog)
    let latestLog = logsDir.appendingPathComponent("latest.log")
    try FileManager.default.createSymbolicLink(
      atPath: latestLog.path, withDestinationPath: debugLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 每個 row 都是 <details class="row">，預設不應有 open 屬性
    let rowCount = html.components(separatedBy: "<details class=\"row").count - 1
    #expect(rowCount == 2, "應有 2 個 row（1 trace + 1 debug），實際 \(rowCount)")

    // 沒有任何 row 應預設展開（不應包含 <details ... open）
    #expect(!html.contains("<details class=\"row\" open"))
    #expect(!html.contains("<details class=\"row trace-row\" open"))
    #expect(!html.contains("<details class=\"row debug-row\" open"))
  }

  @Test("✅ HTML 結構合法且具備正確的獨立 Tab CSS 選擇器與單行精簡預覽")
  func testRenderValidHTMLStructureAndConciseSummary() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_valid_html_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLines = [
      #"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"messages":[{"role":"system","content":"System prompt"},{"role":"user","content":"Fix the tracing view layout"}],"tools":[{"type":"function","function":{"name":"read"}}]}}"#,
      #"{"timestamp":"2026-11-05T00:00:01.200Z","title":"TRACE ← MODEL: gpt-4o [HTTP 200, duration: 1200ms]","event":"response","direction":"incoming","model":"gpt-4o","status_code":200,"duration_ms":1200,"response":{"choices":[{"message":{"role":"assistant","content":null,"tool_calls":[{"id":"call_1","type":"function","function":{"name":"read","arguments":"{\"path\":\"README.md\"}"}}]}}],"usage":{"prompt_tokens":100,"completion_tokens":25,"total_tokens":125}}}"#,
      #"{"timestamp":"2026-11-05T00:00:02.000Z","event":"retry","attempt":1,"max_retries":3,"reason":"Rate limit","model":"gpt-4o"}"#,
    ]
    try (jsonlLines.joined(separator: "\n") + "\n").data(using: .utf8)?.write(to: sessionLog)
    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    // 建立含多行訊息的 debug log
    let debugLog = logsDir.appendingPathComponent("debug_20261105_000000.log")
    let debugContent = """
      [2026-11-05T00:00:00.500Z] [tool] Tool call started: bash | cat << 'EOF'
      line 2 of command
      EOF
      [2026-11-05T00:00:01.000Z] [task] Task completed
      """
    try debugContent.data(using: .utf8)?.write(to: debugLog)
    let latestLog = logsDir.appendingPathComponent("latest.log")
    try FileManager.default.createSymbolicLink(
      atPath: latestLog.path, withDestinationPath: debugLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 1. 不應將 <details> 塞在 <tbody> 內或將 <td> 塞在 <summary> 內（非法 HTML）
    #expect(!html.contains("<summary class=\"row-summary\">  <td"))
    #expect(!html.contains("<td><span class=\"source"))

    // 2. 應針對個別 tab 設定專屬顯示規則，而非通用的 input:checked ~ .tab-panel
    #expect(html.contains("#tab-trace:checked ~ #panel-trace"))
    #expect(html.contains("#tab-debug:checked ~ #panel-debug"))
    #expect(!html.contains(".tabs > input[type=\"radio\"]:checked ~ .tab-panel"))

    // 3. 多行 debug 訊息應合併為同一筆 debug-row（共 2 筆 debug 事件，而非 4 筆）
    let debugRowCount = html.components(separatedBy: "<details class=\"row debug-row").count - 1
    #expect(debugRowCount == 2, "多行 debug log 應合併為 2 筆 debug-row，實際 \(debugRowCount)")

    // 4. 不應包含亂碼字元 𔃲
    #expect(!html.contains("𔃲"))
  }

  @Test("✅ Request 事件提供按鈕可單獨切換顯示 Markdown 語法 Highlight 的 System Content")
  func testRenderSystemContentMarkdownHighlight() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_sys_md_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      ##"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"messages":[{"role":"system","content":"You are Perch."},{"role":"system","content":"# Project Context (AGENTS.md)\n\n> **Project**: `perch`\n\n## Core Tools\n- **read**: Read file\n\n```swift\nlet x = 1\n```"},{"role":"user","content":"Hello"}]}}"##
    try (jsonlLine + "\n").data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 1. 應包含切換顯示 System Content 的按鈕
    #expect(html.contains("system-md-btn"))
    #expect(html.contains("System Content"))

    // 2. 應包含獨立的 System Content Markdown highlight 區塊與語法標記
    #expect(html.contains("system-md-panel"))
    #expect(html.contains("md-heading"))
    #expect(html.contains("md-code-block"))
    #expect(html.contains("md-inline-code"))
    #expect(html.contains("Project Context (AGENTS.md)"))
  }

  @Test("✅ TraceViewRenderer 標示 Tokens 詳細紀錄中的 Cache 數量並計算快取命中率")
  func testRenderTokenCacheDetailsAndHitRate() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_cache_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      #"{"timestamp":"2026-11-05T00:00:01.200Z","title":"TRACE ← MODEL: gpt-4o [HTTP 200, duration: 800ms]","event":"response","direction":"incoming","model":"gpt-4o","status_code":200,"duration_ms":800,"response":{"choices":[{"message":{"role":"assistant","content":"Done"}}],"usage":{"prompt_tokens":1000,"prompt_tokens_details":{"cached_tokens":450},"completion_tokens":200,"total_tokens":1200}}}"#
    try (jsonlLine + "\n").data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 應標出 cached token 數量 (450) 與命中率 (45.0%)
    #expect(html.contains("450"))
    #expect(html.contains("45.0%"))
    #expect(html.contains("cached") || html.contains("Cache") || html.contains("快取"))
  }

  @Test("✅ TraceViewRenderer HTML 包含遮蔽後的金鑰（不洩漏完整 API Key）")
  func testRenderMasksCredentials() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_mask_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      #"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"api_key":"sk-real-secret-1234567890","authorization":"Bearer sk-real-secret-1234567890"}}"#
    try jsonlLine.data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(!html.contains("sk-real-secret-1234567890"))
    #expect(html.contains("***") || html.contains("...***"))
  }

  @Test("✅ Request 包含多筆連續 tool 回傳訊息時，最新輸入訊息完整顯示所有 tool 結果而非僅最後一筆")
  func testRenderMultipleToolMessagesInRequest() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_multi_tool_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      ##"{"timestamp":"2026-11-05T00:00:02.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"messages":[{"role":"system","content":"You are Perch."},{"role":"user","content":"Check repo"},{"role":"assistant","tool_calls":[{"id":"call-1","type":"function","function":{"name":"bash","arguments":"{\"command\":\"git status\"}"}},{"id":"call-2","type":"function","function":{"name":"read","arguments":"{\"path\":\"Package.swift\"}"}}]},{"role":"tool","tool_call_id":"call-1","content":"FIRST_TOOL_RESULT_GIT_STATUS"},{"role":"tool","tool_call_id":"call-2","content":"SECOND_TOOL_RESULT_PACKAGE_SWIFT"}]}}"##
    try (jsonlLine + "\n").data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 展開卡片區 (<pre class="highlight-pre">) 必須同時包含第一筆與第二筆 tool 輸出
    let highlightSections = html.components(separatedBy: "<pre class=\"highlight-pre\">")
      .dropFirst()
    let combinedHighlights = highlightSections.map {
      $0.components(separatedBy: "</pre>").first ?? ""
    }.joined(separator: "\n")

    #expect(combinedHighlights.contains("FIRST_TOOL_RESULT_GIT_STATUS"))
    #expect(combinedHighlights.contains("SECOND_TOOL_RESULT_PACKAGE_SWIFT"))
  }

  @Test("✅ TraceViewRenderer 正確辨識 Request 中的圖片附件並呈現預覽、標籤與統計卡片")
  func testRenderRequestWithImageAttachments() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_image_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = SQLiteStorage.workspaceTracingDirectory(for: tempDir, homeURL: tempDir)
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let fakeBase64 =
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    let dataUrl = "data:image/png;base64,\(fakeBase64)"
    let jsonlLine = """
      {"timestamp":"2026-11-05T00:00:02.000Z","title":"TRACE → MODEL: nemotron-vl","event":"request","direction":"outgoing","model":"nemotron-vl","payload":{"messages":[{"role":"user","content":[{"type":"text","text":"你覺得這個圖片像什麼?"},{"type":"image_url","image_url":{"url":"\(dataUrl)"}}]}]}}
      """
    try (jsonlLine + "\n").data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir, homeURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 1. 頂部 Stats 區塊應包含圖片統計卡片
    #expect(html.contains("圖片附件 (Images)"))
    #expect(html.contains("stat-card accent-pink"))

    // 2. 請求清單列摘要應包含圖片 pill
    #expect(html.contains("image-tag"))
    #expect(html.contains("🖼️ 1 圖片"))

    // 3. 展開內容應包含圖片卡片與 img 標籤預覽
    #expect(html.contains("image-attachment-card"))
    #expect(html.contains("image-thumb"))
    #expect(html.contains("data:image/png;base64,"))
    #expect(html.contains("image/png"))

    // 4. 最新焦點文字應包含圖片提示
    #expect(html.contains("你覺得這個圖片像什麼?"))
    #expect(html.contains("1 張圖片附件"))
  }
}
