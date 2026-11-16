import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("執行狀態與 Spinner 同步測試 (ExecutionStatus)", .serialized)
struct ExecutionStatusTests {
  private func makeSession(isInteractive: Bool = false) throws -> (InteractiveSession, URL) {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch-exec-status-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let skillRegistry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let context = try ToolContext(workspaceURL: tempDir, skillRegistry: skillRegistry)
    let session = InteractiveSession(
      context: context,
      model: "mock-local",
      reasoning: "standard",
      tracing: false,
      debugLog: false,
      tokens: false,
      contextWindow: 128_000,
      isInteractive: isInteractive
    )
    return (session, tempDir)
  }

  @Test(
    "✅ beginExecution / setExecutionStatusMessage / clearExecutionStatus / finishExecution 狀態生命週期")
  func testExecutionStatusLifecycle() throws {
    let (session, tempDir) = try makeSession(isInteractive: false)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 未開始執行前，setExecutionStatusMessage 應被忽略
    session.setExecutionStatusMessage("Running bash...")
    #expect(session.isExecuting == false)
    #expect(session.executionStatus == nil)

    // 開始執行
    session.beginExecution(status: "Thinking...")
    #expect(session.isExecuting == true)
    #expect(session.executionStatus == "Thinking...")

    // 工具開始時立即同步更新狀態文字
    session.setExecutionStatusMessage("Running bash...")
    #expect(session.isExecuting == true)
    #expect(session.executionStatus == "Running bash...")

    // 輸出 assistantMessage 前清除狀態文字，但尚未結束整個 turn
    session.clearExecutionStatus()
    #expect(session.isExecuting == true)
    #expect(session.executionStatus == nil)

    // 若同 turn 後續再次進入思考或工具呼叫，仍可恢復狀態文字
    session.setExecutionStatusMessage("Thinking...")
    #expect(session.isExecuting == true)
    #expect(session.executionStatus == "Thinking...")

    // 結束執行
    session.finishExecution(render: false)
    #expect(session.isExecuting == false)
    #expect(session.executionStatus == nil)
  }

  @Test("✅ 上方有附件導致 previousTopHeight > 1 時，updateExecutionStatus 仍會同步更新 executionStatus")
  func testUpdateExecutionStatusWhenTopHeightExceedsOne() throws {
    let (session, tempDir) = try makeSession(isInteractive: false)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    session.beginExecution(status: "Thinking...")
    session.promptState.previousHeight = 6
    session.promptState.previousTopHeight = 2

    session.updateExecutionStatus("⠋ Running read...")
    #expect(session.executionStatus == "⠋ Running read...")
  }

  private final class TickBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    func append(_ value: String) {
      lock.withLock { items.append(value) }
    }

    var snapshot: [String] {
      lock.withLock { items }
    }
  }

  @Test("✅ TerminalSpinner 在 stop() 後呼叫 start(message:) 可重新啟動並輸出新訊息")
  func testTerminalSpinnerRestartsAfterStop() async throws {
    TerminalWindow.forceTTY = true
    defer { TerminalWindow.forceTTY = nil }

    let tickBox = TickBox()

    let spinner = TerminalSpinner(message: "Thinking...") { tick in
      tickBox.append(tick)
    }

    spinner.start(message: "Thinking...")
    try await Task.sleep(nanoseconds: 120_000_000)
    spinner.stop()

    let countAfterFirstStop = tickBox.snapshot.count
    #expect(countAfterFirstStop >= 1)

    // 停止後再次啟動並切換訊息（模擬 assistantMessage 後同 turn 繼續工具/思考）
    spinner.start(message: "Running bash...")
    try await Task.sleep(nanoseconds: 120_000_000)
    spinner.stop()

    let finalTicks = tickBox.snapshot
    #expect(finalTicks.contains { $0.contains("Running bash...") })
  }
}
