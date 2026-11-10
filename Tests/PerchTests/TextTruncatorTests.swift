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

  @Test("✅ 已包含截斷提示的短文字未超出行數上限時不截斷")
  func testAlreadyTruncatedNotReTruncated() {
    let already = "Line 1\nLine 2\n  ... [3 lines truncated]"
    let result = TextTruncator.truncateForDisplay(already, maxLines: 10)
    #expect(result == already)
  }

  @Test("✅ 內容包含裁減字樣但行數超標時，純粹以行數為依據嚴格裁減")
  func testContentWithTruncatedMarkerStillTruncatedByLineCount() {
    // 模擬原始碼中恰好包含截斷字樣與 ToolResult 截斷提示
    var lines = (1...20).map { "code line \($0)" }
    lines[5] = "  $0.contains(\"... [\") && $0.contains(\"lines truncated]\")"
    lines.append("... [輸出已自動裁減：目前僅顯示前 300 行（共 540 行）] ...")
    let rawText = lines.joined(separator: "\n")

    let result = TextTruncator.truncateForDisplay(rawText, maxLines: 5)
    let outputLines = result.components(separatedBy: "\n")
    #expect(outputLines.count == 6)  // 5 行內容 + 1 行裁減提示
    #expect(outputLines[0] == "code line 1")
    #expect(outputLines[4] == "code line 5")
    #expect(outputLines[5].contains("... [16 lines truncated]"))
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
