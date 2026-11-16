import Foundation
import PerchCore
import Testing

@Suite("除錯日誌功能測試 (DebugLogger)")
struct DebugLoggerTests {

  @Test("✅ DebugLogger 寫入 .log 副檔名日誌檔案至 ~/.perch/agent/sessions/<workspace>/tracing/")
  func testDebugLoggerWritesLogFile() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_\(UUID().uuidString)")
    let homeDir = tempDir.appendingPathComponent("home")
    let wsDir = homeDir.appendingPathComponent("Documents/project")
    try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: wsDir, isEnabled: true, homeURL: homeDir)
    logger.log("模型請求開始", category: "model")
    logger.log("步驟 1 執行中", category: "step")

    #expect(logger.isEnabled == true)
    #expect(
      logger.relativeLatestLogPath
        == "~/.perch/agent/sessions/-Documents-project/tracing/latest.log")
    #expect(!FileManager.default.fileExists(atPath: wsDir.appendingPathComponent(".perch").path))
    #expect(FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
    #expect(logger.sessionLogURL.pathExtension == "log")

    let content = try String(contentsOf: logger.sessionLogURL, encoding: .utf8)
    #expect(content.contains("模型請求開始"))
    #expect(content.contains("步驟 1 執行中"))
  }

  @Test("🔗 DebugLogger latest.log 軟連結應始終指向最新 session 檔案")
  func testDebugLoggerLatestSymlinkPointsToNewestSession() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_symlink_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger1 = DebugLogger(
      workspaceURL: tempDir,
      isEnabled: true,
      sessionDate: Date(timeIntervalSince1970: 0),
      homeURL: tempDir
    )
    logger1.log("session A", category: "debug")

    let logger2 = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    logger2.log("session B", category: "debug")

    let dest = try FileManager.default.destinationOfSymbolicLink(
      atPath: logger2.latestLogURL.path)
    #expect(dest == logger2.sessionLogURL.lastPathComponent)
    #expect(dest != logger1.sessionLogURL.lastPathComponent)

    let latestContent = try String(contentsOf: logger2.latestLogURL, encoding: .utf8)
    #expect(latestContent.contains("session B"))
  }

  @Test("🛡️ DebugLogger 停用時不寫入任何日誌")
  func testDebugLoggerDisabled() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_off_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: false, homeURL: tempDir)
    logger.log("should not log", category: "debug")

    #expect(!FileManager.default.fileExists(atPath: logger.latestLogURL.path))
    #expect(!FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
  }

  @Test("🗑️ DebugLogger.clearAllLogs() 移除所有除錯日誌檔案與最新連結")
  func testDebugLoggerClearAllLogs() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_clear_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    logger.log("step start", category: "step")
    logger.log("step end", category: "step")

    #expect(FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
    #expect(FileManager.default.fileExists(atPath: logger.logsDirectoryURL.path))

    try logger.clearAllLogs()

    #expect(!FileManager.default.fileExists(atPath: logger.logsDirectoryURL.path))
    #expect(!FileManager.default.fileExists(atPath: logger.latestLogURL.path))
    #expect(!FileManager.default.fileExists(atPath: logger.sessionLogURL.path))
  }

  @Test("🗑️ DebugLogger.clearAllLogs() 於日誌目錄不存在時不應拋出錯誤")
  func testDebugLoggerClearAllLogsWhenNoLogsDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_clear_none_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    try logger.clearAllLogs()
  }

  @Test("✅ DebugLogger 記錄模型請求與回應事件")
  func testDebugLoggerModelEvents() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_model_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    logger.logModelRequestStarted(model: "gpt-4o")
    logger.logModelResponseFinished(model: "gpt-4o", durationMs: 1250)

    let content = try String(contentsOf: logger.sessionLogURL, encoding: .utf8)
    #expect(content.contains("Model request started: gpt-4o"))
    #expect(content.contains("Model response finished: gpt-4o (1250ms)"))
  }

  @Test("✅ DebugLogger 記錄工具呼叫與重試事件")
  func testDebugLoggerToolAndRetryEvents() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_tool_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    logger.logToolCallStarted(toolName: "read", summary: "README.md")
    logger.logToolCallFinished(toolName: "read", success: true, durationMs: 45)
    logger.logRetry(attempt: 1, maxRetries: 3, reason: "連線請求逾時")
    logger.logTimeout(url: "https://api.test.com", attempts: 3)

    let content = try String(contentsOf: logger.sessionLogURL, encoding: .utf8)
    #expect(content.contains("Tool call started: read | README.md"))
    #expect(content.contains("Tool call finished: read | success: true | 45ms"))
    #expect(content.contains("Retry 1/3: 連線請求逾時"))
    #expect(content.contains("Request timeout: https://api.test.com (attempts: 3)"))
  }

  @Test("✅ DebugLogger 記錄錯誤與取消事件")
  func testDebugLoggerErrorAndCancelEvents() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_error_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    logger.logError("連線中斷")
    logger.logCancelled()
    logger.logTaskCompleted()

    let content = try String(contentsOf: logger.sessionLogURL, encoding: .utf8)
    #expect(content.contains("Error: 連線中斷"))
    #expect(content.contains("Task cancelled by user"))
    #expect(content.contains("Task completed"))
  }

  @Test("✅ BashTool 執行時透過 ToolContext 中的 DebugLogger 輸出詳細行程與輸出日誌")
  func testBashToolOutputsDiagnosticLogs() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_debug_bash_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = DebugLogger(workspaceURL: tempDir, isEnabled: true, homeURL: tempDir)
    let context = try ToolContext(
      workspaceURL: tempDir,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true,
      debugLogger: logger
    )

    let tool = BashTool()
    let result = try await tool.execute(
      arguments: ["command": "echo 'Hello Debug'"], context: context)
    #expect(result.success)

    let content = try String(contentsOf: logger.sessionLogURL, encoding: .utf8)
    #expect(content.contains("BashTool: command: 'echo 'Hello Debug''"))
    #expect(content.contains("BashTool: spawned child process PID"))
    #expect(content.contains("BashTool: process PID"))
    #expect(content.contains("exited with status 0"))
    #expect(content.contains("BashTool: captured stdout:"))
  }
}
