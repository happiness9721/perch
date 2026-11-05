import Foundation
import PerchCLI
import Testing

@Suite("ANSI 脫序移除與可見顯示寬度測試 (VisibleDisplayWidth)")
struct VisibleDisplayWidthTests {

  @Test("✅ 純文字不含 ANSI 脫序，寬度應與 displayWidth 相同")
  func testPlainTextVisibleWidth() {
    let text = "hello world"
    #expect(text.visibleDisplayWidth == text.displayWidth)
    #expect(text.visibleDisplayWidth == 11)
  }

  @Test("✅ 移除 ANSI 顏色代碼後，可見寬度不應包含脫序字元")
  func testANSIStrippingRemovesColorCodes() {
    let text = "\u{001B}[33m⚡ tokens: \u{001B}[1m\u{001B}[0m"
    let stripped = text.strippingANSI
    #expect(stripped == "⚡ tokens: ")
    // ⚡ (U+26A1) 寬度為 2，" tokens: " 為 9，總共 11
    #expect(stripped.visibleDisplayWidth == 11)
  }

  @Test("✅ 帶 ANSI 脫序的字串可見寬度等於去除脫序後的寬度")
  func testColoredStringVisibleWidth() {
    let label = "⚡ tokens: "
    // 模擬 .yellow.bold 的 ANSI 脫序
    let colored = "\u{001B}[1;33m\(label)\u{001B}[0m"
    #expect(colored.visibleDisplayWidth == label.displayWidth)
  }

  @Test("✅ 複合 ANSI 脫序（顏色 + 樣式 + 重設）皆被移除")
  func testComplexANSIStripping() {
    let text = "\u{001B}[1;33m⚡\u{001B}[0m \u{001B}[2mtokens:\u{001B}[0m"
    let stripped = text.strippingANSI
    #expect(stripped == "⚡ tokens:")
  }

  @Test("✅ 多段 ANSI 脫序混合中英文可見寬度正確")
  func testMixedANSIWidth() {
    let text = "\u{001B}[33m⚡ tokens: \u{001B}[0m\u{001B}[2m100 in • 50 out • 150 total\u{001B}[0m"
    let expected = "⚡ tokens: 100 in • 50 out • 150 total"
    #expect(text.strippingANSI == expected)
    #expect(text.visibleDisplayWidth == expected.displayWidth)
  }
}
