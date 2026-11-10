import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("TextTruncator 統一文字截斷工具測試")
struct TextTruncatorTests {

  @Test("✅ 文字未超過行數上限時不截斷，原樣回傳")
  func testShortTextNotTruncated() {
    let short = "Line 1\nLine 2\nLine 3"
    let result = TextTruncator.truncateForDisplay(short, maxLines: 10)
    #expect(result == short)
  }

  @Test("✅ 文字超過行數上限時截斷為前 N 行並附上剩餘行數提示")
  func testLongTextTruncated() {
    let long = (1...25).map { "Line \($0)" }.joined(separator: "\n")
    let result = TextTruncator.truncateForDisplay(long, maxLines: 10)
    #expect(result.contains("Line 10"))
    #expect(!result.contains("Line 11"))
    #expect(!result.contains("Line 25"))
    #expect(result.contains("... [15 lines truncated]"))
  }

  @Test("✅ 已包含截斷提示的文字重複調用不會重複截斷")
  func testAlreadyTruncatedNotReTruncated() {
    let already = "Line 1\nLine 2\n  ... [3 lines truncated]"
    let result = TextTruncator.truncateForDisplay(already, maxLines: 10)
    #expect(result == already)
  }

  @Test("✅ 空字串不截斷")
  func testEmptyTextNotTruncated() {
    let result = TextTruncator.truncateForDisplay("", maxLines: 10)
    #expect(result.isEmpty)
  }

  @Test("✅ 當 maxLines 設為 0 時（全部截斷），不顯示任何內容亦不顯示截斷提示文字")
  func testMaxLinesZeroReturnsEmptyWithoutTruncatedNotice() {
    let text = "Line 1\nLine 2\nLine 3"
    let result = TextTruncator.truncateForDisplay(text, maxLines: 0)
    #expect(result.isEmpty)
    #expect(!result.contains("truncated"))
  }

  @Test("✅ 工具輸出未超標時不截斷")
  func testToolOutputShortNotTruncated() {
    let short = "Line 1\nLine 2\nLine 3"
    let result = TextTruncator.truncateToolOutput(short, maxLines: 10, maxBytes: 1024)
    #expect(result == short)
  }

  @Test("✅ 工具輸出超過行數時截斷並附上位元組提示")
  func testToolOutputLineCapped() {
    let manyLines = (1...20).map { "Item \($0)" }.joined(separator: "\n")
    let result = TextTruncator.truncateToolOutput(manyLines, maxLines: 5, maxBytes: 1024)
    #expect(result.contains("Item 1\nItem 2\nItem 3\nItem 4\nItem 5"))
    #expect(!result.contains("Item 6"))
    #expect(result.contains("輸出已自動裁減"))
  }

  @Test("✅ 工具輸出超過位元組數時截斷並附上位元組提示")
  func testToolOutputByteCapped() {
    let manyLines = (1...20).map { "Item \($0)" }.joined(separator: "\n")
    let result = TextTruncator.truncateToolOutput(manyLines, maxLines: 20, maxBytes: 30)
    #expect(result.contains("輸出已自動裁減"))
    #expect(!result.contains("Item 20"))
  }
}
