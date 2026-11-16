import Foundation
import Testing

@testable import PerchCLI

@Suite("Alternate Screen 歷史訊息框與捲動視窗測試 (HistoryViewport)")
struct HistoryViewportTests {

  @Test("✅ HistoryViewportState 預設狀態：聚焦輸入框、在最底部、不顯示徽章")
  func testDefaultState() {
    let state = HistoryViewportState()
    #expect(state.focus == .input)
    #expect(state.scrollOffsetFromBottom == 0)
    #expect(state.isAtBottom)
    #expect(!state.shouldShowBadge)
  }

  @Test("✅ 捲動邊界限制：總行數小於等於可見列數時無法往上捲動")
  func testScrollClampedWhenContentFits() {
    var state = HistoryViewportState()
    state.focus = .history
    state.scrollUp(10, totalLines: 15, visibleRows: 20)
    #expect(state.scrollOffsetFromBottom == 0)
    #expect(state.isAtBottom)
    #expect(state.shouldShowBadge)
  }

  @Test("✅ 捲動邊界限制：scrollUp / scrollDown / scrollToTop / scrollToBottom 正確夾緊")
  func testScrollBounds() {
    var state = HistoryViewportState()
    state.focus = .history

    state.scrollUp(5, totalLines: 100, visibleRows: 20)
    #expect(state.scrollOffsetFromBottom == 5)
    #expect(!state.isAtBottom)

    state.scrollUp(200, totalLines: 100, visibleRows: 20)
    #expect(state.scrollOffsetFromBottom == 80)

    state.scrollDown(30)
    #expect(state.scrollOffsetFromBottom == 50)

    state.scrollDown(100)
    #expect(state.scrollOffsetFromBottom == 0)
    #expect(state.isAtBottom)

    state.scrollToTop(totalLines: 100, visibleRows: 20)
    #expect(state.scrollOffsetFromBottom == 80)

    state.scrollToBottom()
    #expect(state.scrollOffsetFromBottom == 0)
  }

  @Test("✅ 右上角 [目前行數/總行數] 徽章文字計算正確")
  func testBadgeText() {
    var state = HistoryViewportState()
    state.focus = .history

    #expect(state.badgeText(totalLines: 450, visibleRows: 20) == "[450/450]")

    state.scrollUp(30, totalLines: 450, visibleRows: 20)
    #expect(state.badgeText(totalLines: 450, visibleRows: 20) == "[420/450]")

    state.scrollToTop(totalLines: 450, visibleRows: 20)
    #expect(state.badgeText(totalLines: 450, visibleRows: 20) == "[20/450]")

    #expect(state.badgeText(totalLines: 0, visibleRows: 20) == "[0/0]")
  }

  @Test("✅ 切換回輸入框（switchFocus(to: .input)）時自動捲動至最底部並隱藏徽章")
  func testSwitchFocusToInputAutoScrollsToBottom() {
    var state = HistoryViewportState()
    state.switchFocus(to: .history)
    state.scrollUp(10, totalLines: 100, visibleRows: 20)
    #expect(state.shouldShowBadge)
    #expect(state.scrollOffsetFromBottom == 10)

    state.switchFocus(to: .input)
    #expect(state.focus == .input)
    #expect(state.scrollOffsetFromBottom == 0)
    #expect(state.isAtBottom)
    #expect(!state.shouldShowBadge)
  }

  @Test("✅ 歷史模式下的狀態列在窄螢幕下不會換行跑版，且隱藏輸入游標")
  func testHistoryStatusBarDoesNotWrapOnNarrowTerminal() {
    var promptState = PromptRenderState()
    let seq = PerchTheme.buildPromptRenderSequence(
      rows: 24,
      cols: 100,
      inputLines: [""],
      cursorLine: 0,
      cursorCol: 0,
      modelName: "nvidia/nemotron-3.5-super-vl-120b-a12b",
      reasoningTier: "standard",
      isTracing: true,
      contextUsedTokens: 0,
      contextWindow: 1_000_000,
      isHistoryFocused: true,
      state: &promptState
    )
    #expect(seq.contains("\u{001B}[?25l"))
    // 狀態列是最後一行（\u{001B}[2K... 在 \u{001B}[2A 之前）
    let parts = seq.components(separatedBy: "\u{001B}[2K")
    let statusPart = parts.last?.components(separatedBy: "\u{001B}[").first ?? ""
    // 不應超過 cols (100)
    #expect(statusPart.visibleDisplayWidth <= 100)
  }

  @Test("✅ PromptRenderState 依 scrollOffsetFromBottom 擷取正確的歷史視窗切片")
  func testVisibleOutputWindowWithScrollOffset() {
    var promptState = PromptRenderState()
    for i in 1...30 {
      promptState.recordOutput("line \(i)", cols: 80)
    }

    // promptHeight = 4, totalRows = 14 -> visibleOutputRows = 10
    let bottomSlice = promptState.visibleOutputWindowLines(
      forPromptHeight: 4, totalRows: 14, scrollOffsetFromBottom: 0)
    #expect(bottomSlice.first == "line 21")
    #expect(bottomSlice.last == "line 30")

    let scrolledSlice = promptState.visibleOutputWindowLines(
      forPromptHeight: 4, totalRows: 14, scrollOffsetFromBottom: 5)
    #expect(scrolledSlice.first == "line 16")
    #expect(scrolledSlice.last == "line 25")
  }

  @Test("✅ 右上角徽章疊加不超過終端機寬度且保留左側內容")
  func testOverlayTopRightBadge() {
    let badge = " [12/50] "
    let rendered = PerchTheme.overlayTopRightBadge(
      on: "Hello world", styledBadge: badge, badgeDisplayWidth: badge.displayWidth, cols: 30)
    #expect(rendered.visibleDisplayWidth == 30)
    #expect(rendered.hasPrefix("Hello world"))
    #expect(rendered.hasSuffix(badge))

    let longLine = String(repeating: "A", count: 40)
    let truncated = PerchTheme.overlayTopRightBadge(
      on: longLine, styledBadge: badge, badgeDisplayWidth: badge.displayWidth, cols: 30)
    #expect(truncated.visibleDisplayWidth == 30)
    #expect(truncated.hasSuffix(badge))
  }

  @Test("✅ TerminalKeyReader 正確解析 PgUp (ESC [ 5 ~) 與 PgDn (ESC [ 6 ~)")
  func testPageUpDownKeyParsing() throws {
    let fds = UnsafeMutablePointer<Int32>.allocate(capacity: 2)
    defer { fds.deallocate() }
    #expect(pipe(fds) == 0)
    let readFd = fds[0]
    let writeFd = fds[1]
    defer {
      close(readFd)
      close(writeFd)
    }

    let reader = TerminalKeyReader()
    let seq: [UInt8] = [
      0x1B, UInt8(ascii: "["), UInt8(ascii: "5"), UInt8(ascii: "~"),
      0x1B, UInt8(ascii: "["), UInt8(ascii: "6"), UInt8(ascii: "~"),
    ]
    _ = seq.withUnsafeBytes { ptr in
      write(writeFd, ptr.baseAddress, ptr.count)
    }

    #expect(reader.readKey(from: readFd) == .pageUp)
    #expect(reader.readKey(from: readFd) == .pageDown)
  }
}
