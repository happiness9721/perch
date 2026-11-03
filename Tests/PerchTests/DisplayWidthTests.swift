import Foundation
import PerchCLI
import Testing

@Suite("文字終端機顯示寬度測試 (East Asian Display Width)")
struct DisplayWidthTests {

  @Test("✅ ASCII 英數與符號顯示寬度為 1")
  func testAsciiDisplayWidth() {
    #expect("a".displayWidth == 1)
    #expect("Z".displayWidth == 1)
    #expect("1".displayWidth == 1)
    #expect(">".displayWidth == 1)
    #expect("hello".displayWidth == 5)
  }

  @Test("✅ 中文字元與全形標點顯示寬度為 2")
  func testChineseCharactersDisplayWidth() {
    #expect("中".displayWidth == 2)
    #expect("文".displayWidth == 2)
    #expect("你好".displayWidth == 4)
    #expect("，".displayWidth == 2)
    #expect("。".displayWidth == 2)
  }

  @Test("✅ 表情符號 (Emoji) 顯示寬度為 2")
  func testEmojiDisplayWidth() {
    #expect("🎉".displayWidth == 2)
    #expect("🐦".displayWidth == 2)
  }

  @Test("✅ 中英混排顯示寬度精準計算")
  func testMixedDisplayWidth() {
    let text = "你好 world"
    // "你好" (4) + " " (1) + "world" (5) = 10
    #expect(text.displayWidth == 10)
  }

  @Test("✅ displayPrefixWidth 前綴寬度計算確保游標精確對齊")
  func testDisplayPrefixWidthForCursor() {
    let text = "你好 world"
    // 游標在第 0 個字元 (最開頭): 寬度 0
    #expect(text.displayPrefixWidth(upTo: 0) == 0)

    // 游標在第 1 個字元 ("你" 後面): 寬度 2
    #expect(text.displayPrefixWidth(upTo: 1) == 2)

    // 游標在第 2 個字元 ("你好" 後面): 寬度 4
    #expect(text.displayPrefixWidth(upTo: 2) == 4)

    // 游標在第 3 個字元 ("你好 " 後面): 寬度 5
    #expect(text.displayPrefixWidth(upTo: 3) == 5)

    // 游標在第 4 個字元 ("你好 w" 後面): 寬度 6
    #expect(text.displayPrefixWidth(upTo: 4) == 6)
  }
}
