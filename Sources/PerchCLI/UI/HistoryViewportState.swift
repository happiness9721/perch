import Foundation

/// 互動模式下的焦點區域
public enum FocusArea: Sendable, Equatable {
  case input
  case history
}

/// Alternate Screen 歷史訊息框的捲動與焦點狀態
public struct HistoryViewportState: Sendable, Equatable {
  public var focus: FocusArea = .input
  /// 距離底部的捲動偏移行數（0 表示貼齊最底部 / Follow 模式）
  public var scrollOffsetFromBottom: Int = 0

  public init(focus: FocusArea = .input, scrollOffsetFromBottom: Int = 0) {
    self.focus = focus
    self.scrollOffsetFromBottom = max(0, scrollOffsetFromBottom)
  }

  public var isAtBottom: Bool {
    scrollOffsetFromBottom == 0
  }

  /// 當處於歷史訊息框焦點，或目前未捲動在最底部時，顯示右上角行數徽章
  public var shouldShowBadge: Bool {
    focus == .history || scrollOffsetFromBottom > 0
  }

  public static func maxScrollOffset(totalLines: Int, visibleRows: Int) -> Int {
    max(0, totalLines - max(0, visibleRows))
  }

  public mutating func clamp(totalLines: Int, visibleRows: Int) {
    let limit = Self.maxScrollOffset(totalLines: totalLines, visibleRows: visibleRows)
    scrollOffsetFromBottom = min(max(0, scrollOffsetFromBottom), limit)
  }

  public mutating func scrollUp(_ lines: Int, totalLines: Int, visibleRows: Int) {
    guard lines > 0 else { return }
    let limit = Self.maxScrollOffset(totalLines: totalLines, visibleRows: visibleRows)
    scrollOffsetFromBottom = min(limit, scrollOffsetFromBottom + lines)
  }

  public mutating func scrollDown(_ lines: Int) {
    guard lines > 0 else { return }
    scrollOffsetFromBottom = max(0, scrollOffsetFromBottom - lines)
  }

  public mutating func scrollToTop(totalLines: Int, visibleRows: Int) {
    scrollOffsetFromBottom = Self.maxScrollOffset(totalLines: totalLines, visibleRows: visibleRows)
  }

  public mutating func scrollToBottom() {
    scrollOffsetFromBottom = 0
  }

  /// 切換焦點區域；切回 `.input` 時自動捲動至最底部
  public mutating func switchFocus(to newFocus: FocusArea) {
    focus = newFocus
    if newFocus == .input {
      scrollToBottom()
    }
  }

  /// 當暫停自動捲動時，新輸出行數加入底部後同步增加偏移量以維持目前閱讀位置不跳動
  public mutating func adjustForNewLines(_ addedRows: Int, totalLines: Int, visibleRows: Int) {
    guard addedRows > 0, scrollOffsetFromBottom > 0 else { return }
    scrollOffsetFromBottom += addedRows
    clamp(totalLines: totalLines, visibleRows: visibleRows)
  }

  /// 產生 `[目前行數/總行數]` 徽章文字（1-based 視窗底端行號 / 總行數）
  public func badgeText(totalLines: Int, visibleRows: Int) -> String {
    guard totalLines > 0 else { return "[0/0]" }
    let clampedOffset = min(
      scrollOffsetFromBottom, Self.maxScrollOffset(totalLines: totalLines, visibleRows: visibleRows)
    )
    let minBottomLine = min(totalLines, max(1, visibleRows))
    let currentBottomLine = max(minBottomLine, totalLines - clampedOffset)
    return "[\(currentBottomLine)/\(totalLines)]"
  }
}
