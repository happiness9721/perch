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
    let logsDir = tempDir.appendingPathComponent(".perch/logs")
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let renderer = TraceViewRenderer(workspaceURL: tempDir)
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

    let logsDir = tempDir.appendingPathComponent(".perch/logs")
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

    let renderer = TraceViewRenderer(workspaceURL: tempDir)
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

    let logsDir = tempDir.appendingPathComponent(".perch/logs")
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

    let renderer = TraceViewRenderer(workspaceURL: tempDir)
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

    // 不建立 .perch/logs 目錄
    let renderer = TraceViewRenderer(workspaceURL: tempDir)

    #expect(throws: TraceViewRendererError.self) {
      try renderer.renderHTML()
    }
  }

  @Test("✅ TraceViewRenderer HTML 包含遮蔽後的金鑰（不洩漏完整 API Key）")
  func testRenderMasksCredentials() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_view_mask_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logsDir = tempDir.appendingPathComponent(".perch/logs")
    try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

    let sessionLog = logsDir.appendingPathComponent("trace_20261105_000000.jsonl")
    let jsonlLine =
      #"{"timestamp":"2026-11-05T00:00:00.000Z","title":"TRACE → MODEL: gpt-4o","event":"request","direction":"outgoing","model":"gpt-4o","payload":{"api_key":"sk-real-secret-1234567890","authorization":"Bearer sk-real-secret-1234567890"}}"#
    try jsonlLine.data(using: .utf8)?.write(to: sessionLog)

    let latestJSONL = logsDir.appendingPathComponent("latest.jsonl")
    try FileManager.default.createSymbolicLink(
      atPath: latestJSONL.path, withDestinationPath: sessionLog.lastPathComponent)

    let renderer = TraceViewRenderer(workspaceURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)

    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(!html.contains("sk-real-secret-1234567890"))
    #expect(html.contains("***") || html.contains("...***"))
  }
}
