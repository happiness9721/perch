import Foundation
import PerchCLI
import PerchCore
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite("通訊追蹤功能測試 (Tracing)")
struct TracingTests {

  @Test("✅ formatTraceBox 正確產生視覺化外框與標題")
  func testFormatTraceBox() {
    let box = PerchTheme.formatTraceBox(
      title: "TRACE → MODEL: test-model",
      content: "{\n  \"message\": \"test\"\n}",
      maxCols: 60
    )

    #expect(box.contains("TRACE → MODEL: test-model"))
    #expect(box.contains("┌──"))
    #expect(box.contains("│"))
    #expect(box.contains("└──"))
  }

  @Test("✅ OpenAIClient 於呼叫時觸發 traceHandler 輸出發送與接收內容")
  func testOpenAIClientTracer() async throws {
    let testId = UUID().uuidString
    let mockSession = {
      let config = URLSessionConfiguration.ephemeral
      config.protocolClasses = [MockOpenAIURLProtocol.self]
      return URLSession(configuration: config)
    }()

    MockOpenAIURLProtocol.register(testId: testId) { request in
      let json = """
        {
          "id": "chatcmpl-trace-test",
          "choices": [
            {
              "index": 0,
              "message": {
                "role": "assistant",
                "content": "Trace response"
              },
              "finish_reason": "stop"
            }
          ]
        }
        """
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, Data(json.utf8))
    }
    defer { MockOpenAIURLProtocol.unregister(testId: testId) }

    final class TraceRecorder: @unchecked Sendable {
      var traces: [(title: String, content: String)] = []
      let lock = NSLock()
      func record(title: String, content: String) {
        lock.lock()
        traces.append((title, content))
        lock.unlock()
      }
    }

    let recorder = TraceRecorder()

    let client = OpenAIClient(
      modelId: "test-model",
      baseUrl: "https://api.test.com/v1",
      apiKey: "test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession,
      traceHandler: { title, content in
        recorder.record(title: title, content: content)
      }
    )

    let resp = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Hello trace")],
      tools: []
    )

    #expect(resp == .message("Trace response"))
    #expect(recorder.traces.count == 2)
    #expect(recorder.traces[0].title.contains("TRACE → MODEL"))
    #expect(recorder.traces[0].content.contains("Hello trace"))
    #expect(recorder.traces[1].title.contains("TRACE ← MODEL"))
    #expect(recorder.traces[1].content.contains("Trace response"))
  }

  @Test("✅ 指令選單包含 /tracing, /tracing on, /tracing off")
  func testTracingCommandMenu() {
    var menu = CommandMenuState()
    menu.update(query: "/tracing")
    #expect(menu.isVisible)
    let names = menu.filteredCommands.map { $0.name }
    #expect(names.contains("/tracing"))
    #expect(names.contains("/tracing on"))
    #expect(names.contains("/tracing off"))
  }

  @Test(
    "✅ TraceLogger 正確輸出結構化 JSONL 檔案至家目錄 ~/.perch/agent/sessions/<workspace>/tracing/latest.jsonl (軟連結)"
  )
  func testTraceLoggerWritesStructuredJSONL() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_\(UUID().uuidString)")
    let homeDir = tempDir.appendingPathComponent("home")
    let wsDir = homeDir.appendingPathComponent("Documents/project")
    try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = TraceLogger(workspaceURL: wsDir, isEnabled: true, homeURL: homeDir)
    let handler = logger.makeTraceHandler()

    #expect(
      logger.relativeLatestLogPath
        == "~/.perch/agent/sessions/-Documents-project/tracing/latest.jsonl")

    // 1. 記錄發送請求
    handler(
      "TRACE → MODEL: gpt-4o",
      "{\"model\":\"gpt-4o\",\"messages\":[{\"role\":\"user\",\"content\":\"analyze timeout\"}]}"
    )

    // 2. 記錄逾時錯誤
    handler(
      "TRACE ✖ ERROR: gpt-4o [duration: 60005ms]",
      "The request timed out."
    )

    // 3. 記錄重試事件
    logger.logRetry(model: "gpt-4o", attempt: 1, maxRetries: 3, reason: "連線請求逾時")

    // 4. 記錄模型成功回應
    handler(
      "TRACE ← MODEL: gpt-4o [HTTP 200, duration: 1250ms]",
      "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"analysis complete\"}}]}"
    )

    #expect(logger.entryCount == 4)
    #expect(FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
    // 確保專案目錄底下不會產生 .perch 資料夾
    #expect(!FileManager.default.fileExists(atPath: wsDir.appendingPathComponent(".perch").path))

    // latest.jsonl 應為軟連結，指向 session 日誌檔
    let isSymlink =
      try URL(fileURLWithPath: logger.latestLogURL.path)
      .resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink ?? false
    #expect(isSymlink == true)

    // 軟連結的目標應等於 session 檔案的檔名
    let dest = try FileManager.default.destinationOfSymbolicLink(
      atPath: logger.latestLogURL.path)
    #expect(dest == logger.sessionLogURL.lastPathComponent)

    // 透過 latest.jsonl 讀取應取得與 session 檔案相同內容
    let latestContent = try String(contentsOf: logger.latestLogURL, encoding: .utf8)
    let sessionContent = try String(contentsOf: logger.sessionLogURL, encoding: .utf8)
    #expect(latestContent == sessionContent)

    let lines = latestContent.components(separatedBy: "\n").filter { !$0.isEmpty }
    #expect(lines.count == 4)

    // 驗證第 1 行 Request
    let line1 = try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any]
    #expect(line1?["event"] as? String == "request")
    #expect(line1?["model"] as? String == "gpt-4o")
    #expect(line1?["direction"] as? String == "outgoing")

    // 驗證第 2 行 Error (Timeout)
    let line2 = try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any]
    #expect(line2?["event"] as? String == "error")
    #expect(line2?["error_type"] as? String == "timeout")
    #expect(line2?["duration_ms"] as? Int == 60005)
    #expect((line2?["error"] as? String)?.contains("timed out") == true)

    // 驗證第 3 行 Retry
    let line3 = try JSONSerialization.jsonObject(with: Data(lines[2].utf8)) as? [String: Any]
    #expect(line3?["event"] as? String == "retry")
    #expect(line3?["attempt"] as? Int == 1)
    #expect(line3?["max_retries"] as? Int == 3)
    #expect(line3?["reason"] as? String == "連線請求逾時")

    // 驗證第 4 行 Response
    let line4 = try JSONSerialization.jsonObject(with: Data(lines[3].utf8)) as? [String: Any]
    #expect(line4?["event"] as? String == "response")
    #expect(line4?["status_code"] as? Int == 200)
    #expect(line4?["duration_ms"] as? Int == 1250)
    #expect(line4?["direction"] as? String == "incoming")
  }

  @Test("🔗 TraceLogger latest.jsonl 軟連結應始終指向最新 session 檔案")
  func testTraceLoggerLatestSymlinkPointsToNewestSession() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_symlink_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 第一個 session (較早的時間戳)
    let logger1 = TraceLogger(
      workspaceURL: tempDir,
      isEnabled: true,
      sessionDate: Date(timeIntervalSince1970: 0),
      homeURL: tempDir
    )
    logger1.log(title: "TRACE → MODEL: model-a", content: "session A")

    // 第二個 session (較晚的時間戳)
    let logger2 = TraceLogger(
      workspaceURL: tempDir,
      isEnabled: true,
      homeURL: tempDir
    )
    logger2.log(title: "TRACE → MODEL: model-b", content: "session B")

    // latest.jsonl 應指向較晚的 session (logger2 的 session)
    let dest = try FileManager.default.destinationOfSymbolicLink(
      atPath: logger2.latestLogURL.path)
    #expect(dest == logger2.sessionLogURL.lastPathComponent)
    #expect(dest != logger1.sessionLogURL.lastPathComponent)

    let latestContent = try String(contentsOf: logger2.latestLogURL, encoding: .utf8)
    #expect(latestContent.contains("session B"))
  }

  @Test("🛡️ TraceLogger 自動遮蔽機密 API Keys 與 Authorization 標頭")
  func testTraceLoggerMasksCredentials() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_sec_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = TraceLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    let rawPayload = """
      {
        "api_key": "sk-real-super-secret-host-token-12345",
        "authorization": "Bearer sk-real-super-secret-host-token-12345",
        "model": "nvidia/llama-3.1-70b-instruct"
      }
      """
    logger.log(title: "TRACE → MODEL: nvidia", content: rawPayload)

    let latestContent = try String(contentsOf: logger.latestLogURL, encoding: .utf8)
    #expect(!latestContent.contains("sk-real-super-secret-host-token-12345"))
    #expect(latestContent.contains("***"))
  }

  @Test("✅ TraceLogger 停用 (isEnabled = false) 時不寫入任何日誌")
  func testTraceLoggerDisabled() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_off_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = TraceLogger(workspaceURL: tempDir, isEnabled: false, homeURL: tempDir)
    logger.log(title: "TRACE → MODEL: gpt-4o", content: "{\"msg\":\"should not log\"}")

    #expect(logger.entryCount == 0)
    #expect(!FileManager.default.fileExists(atPath: logger.latestLogURL.path))
  }

  @Test("🗑️ TraceLogger.clearAllLogs() 移除所有追蹤日誌檔案與最新連結")
  func testTraceLoggerClearAllLogs() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_clear_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = TraceLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    logger.log(title: "TRACE → MODEL: gpt-4o", content: "{\"msg\":\"hello\"}")
    logger.log(title: "TRACE ← MODEL: gpt-4o", content: "{\"msg\":\"world\"}")

    #expect(logger.entryCount == 2)
    #expect(FileManager.default.fileExists(atPath: logger.latestLogURL.path))
    #expect(FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
    #expect(FileManager.default.fileExists(atPath: logger.logsDirectoryURL.path))

    // 執行清除
    try logger.clearAllLogs()

    // 日誌目錄應被移除
    #expect(!FileManager.default.fileExists(atPath: logger.logsDirectoryURL.path))
    // 最新連結應不存在
    #expect(!FileManager.default.fileExists(atPath: logger.latestLogURL.path))
    // session 檔案應不存在
    #expect(!FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
    // 計數應重置
    #expect(logger.entryCount == 0)
  }

  @Test("🗑️ TraceLogger.clearAllLogs() 於日誌目錄不存在時不應拋出錯誤")
  func testTraceLoggerClearAllLogsWhenNoLogsDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_trace_clear_none_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = TraceLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)

    // 不存在時呼叫 clearAllLogs 應不拋出錯誤
    try logger.clearAllLogs()
    #expect(logger.entryCount == 0)
  }
}
