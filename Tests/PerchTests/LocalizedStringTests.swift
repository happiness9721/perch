import Foundation
import PerchCore
import Testing

@Suite("LocalizedString 多語系字串載入與格式化測試")
struct LocalizedStringTests {

  @Test("✅ 支援英文與繁體中文語系代碼查找")
  func testLocalizedLookupForEnglishAndTraditionalChinese() {
    let enTitle = LocalizedString.localized("perch.title", language: "en")
    #expect(enTitle == "Perch AI Agent Harness:")

    let zhTwTitle = LocalizedString.localized("perch.title", language: "zh-TW")
    #expect(zhTwTitle == "Perch AI 代理人操作介面：")

    let zhUnderscoreTitle = LocalizedString.localized("perch.title", language: "zh_tw")
    #expect(zhUnderscoreTitle == "Perch AI 代理人操作介面：")
  }

  @Test("✅ 簡體中文代碼目前正確降級回傳繁體中文字串")
  func testSimplifiedChineseFallsBackToTraditionalChinese() {
    let fallback = LocalizedString.localized("screen.escBack", language: "zh-CN")
    #expect(fallback == "  [Esc] 返回輸入框")
  }

  @Test("✅ 找不到對應 key 時回傳原始 key 本身")
  func testMissingKeyReturnsKeyItself() {
    let unknownKey = "nonexistent.localization.key.for.test"
    #expect(LocalizedString.localized(unknownKey, language: "en") == unknownKey)
    #expect(LocalizedString.localized(unknownKey, language: "zh-TW") == unknownKey)
  }

  @Test("✅ format 能正確將參數代入本地化模板字串")
  func testFormatSubstitutesArguments() {
    let enFormatted = LocalizedString.format("resume.sessionNotFound", language: "en", "abc-123")
    #expect(enFormatted.contains("Session not found: abc-123"))

    let zhFormatted = LocalizedString.format("resume.sessionNotFound", language: "zh-TW", "abc-123")
    #expect(zhFormatted.contains("找不到指定的 Session：abc-123"))
  }
}
