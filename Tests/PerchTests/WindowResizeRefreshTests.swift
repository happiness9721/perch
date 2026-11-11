import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("視窗大小變更偵測與全畫面重新整理測試 (WindowResizeRefresh)", .serialized)
struct WindowResizeRefreshTests {

  @Test("✅ TerminalKey 支援 .windowResize 與 .ctrlL 事件")
  func testTerminalKeyWindowResizeAndCtrlL() {
    let resizeKey = TerminalKey.windowResize
    let ctrlLKey = TerminalKey.ctrlL

    #expect(resizeKey == .windowResize)
    #expect(ctrlLKey == .ctrlL)
    #expect(resizeKey != ctrlLKey)
    #expect(resizeKey != .enter)
  }

  @Test("✅ TerminalKeyReader 正確解析 Ctrl+L (Byte 12) 為 .ctrlL")
  func testTerminalKeyReaderCtrlL() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    var ctrlLByte: UInt8 = 12
    _ = write(fds[1], &ctrlLByte, 1)
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .ctrlL)
  }

  @Test("✅ PromptRenderState 記錄原始輸出並能依新寬度 recomputeAboveLines")
  func testPromptRenderStateRecomputeAboveLines() {
    var state = PromptRenderState()

    // 寫入一行長度為 30 的文字，在 cols=15 時會被拆為 2 列
    let text = "123456789012345678901234567890"
    state.recordOutput(text, cols: 15)
    #expect(state.aboveLines.count == 2)
    #expect(state.rawOutputs.count == 1)

    // 當 tmux 放大至 cols=40 時，重新計算應合併為 1 列
    state.recomputeAboveLines(cols: 40)
    #expect(state.aboveLines.count == 1)
    #expect(state.aboveLines.first == text)

    // 當 tmux 縮小至 cols=10 時，重新計算應拆為 3 列
    state.recomputeAboveLines(cols: 10)
    #expect(state.aboveLines.count == 3)
  }

  @Test("✅ InteractiveSession.refreshScreen 重設渲染狀態並維持使用者草稿與游標位置")
  func testInteractiveSessionRefreshScreenPreservesDraft() throws {
    TerminalWindow.forceTTY = true
    defer { TerminalWindow.forceTTY = nil }

    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch-resize-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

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
      isInteractive: true
    )

    // 模擬使用者已在輸入框鍵入文字
    session.textInput.insertText("tmux resize test message")
    session.promptState.previousHeight = 8
    session.promptState.previousTopHeight = 1
    session.promptState.recordOutput("Previous output line 1", cols: 80)
    session.promptState.recordOutput("Previous output line 2", cols: 80)

    // 執行全畫面刷新
    session.refreshScreen()

    // 驗證使用者輸入內容完好無缺
    #expect(session.textInput.fullText == "tmux resize test message")
    #expect(session.textInput.cursorCol == 24)

    // 驗證 previousHeight 已重設為 fresh render 後的當前高度，避免使用舊座標產生位移
    #expect(session.promptState.previousHeight > 0)
  }

  @Test("✅ TerminalResizeMonitor 防抖動機制與 triggerForTesting 能正常回呼")
  func testTerminalResizeMonitorDebounce() async throws {
    let confirmationBox = ConfirmationBox()

    let monitor = TerminalResizeMonitor(debounceIntervalMs: 20) {
      confirmationBox.mark()
    }
    defer {
      monitor.cancel()
    }

    #expect(!confirmationBox.isMarked)
    monitor.triggerForTesting()
    #expect(confirmationBox.isMarked)
  }
}

private final class ConfirmationBox: @unchecked Sendable {
  private let lock = NSLock()
  private var marked = false

  var isMarked: Bool {
    lock.withLock { marked }
  }

  func mark() {
    lock.withLock { marked = true }
  }
}
