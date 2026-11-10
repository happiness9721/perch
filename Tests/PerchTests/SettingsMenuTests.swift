import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("SettingsMenu 設定選單與指令調整測試 (SettingsMenuTests)")
struct SettingsMenuTests {

  @Test("✅ formatMenu 正確格式化包含欄位名稱、說明與預設值")
  func testFormatMenu() {
    var settings = AgentSettings()
    settings.defaultModel = "gpt-4o"
    settings.enableSandboxedBash = true

    let menu = SettingsMenuFormatter.formatMenu(settings: settings, filePath: "/tmp/settings.json")
    #expect(menu.contains("Perch Settings"))
    #expect(menu.contains("defaultModel"))
    #expect(menu.contains("gpt-4o"))
    #expect(menu.contains("enableSandboxedBash"))
    #expect(menu.contains("1."))
    #expect(menu.contains("8."))
    #expect(menu.contains("9."))
    #expect(menu.contains("maxOutputLines"))
  }

  @Test("✅ handleInput 支援 'exit' 與 'q' 退出選單")
  func testHandleInputExit() {
    var settings = AgentSettings()
    #expect(SettingsMenuFormatter.handleInput("q", settings: &settings) == .exit)
    #expect(SettingsMenuFormatter.handleInput("exit", settings: &settings) == .exit)
    #expect(SettingsMenuFormatter.handleInput("/settings", settings: &settings) == .exit)
  }

  @Test("✅ handleInput 支援布林值切換 (輸入編號直接 toggle)")
  func testHandleInputToggleBoolean() {
    var settings = AgentSettings()
    settings.enableTracing = false

    // 項目 4 為 enableTracing
    let res1 = SettingsMenuFormatter.handleInput("4", settings: &settings)
    #expect(res1 == .updated(key: "enableTracing", displayValue: "true"))
    #expect(settings.enableTracing == true)

    let res2 = SettingsMenuFormatter.handleInput("4", settings: &settings)
    #expect(res2 == .updated(key: "enableTracing", displayValue: "false"))
    #expect(settings.enableTracing == false)
  }

  @Test("✅ handleInput 支援一次設定項目與值 (例: '1 gpt-4o' 或 'language en')")
  func testHandleInputDirectSet() {
    var settings = AgentSettings()

    let res1 = SettingsMenuFormatter.handleInput("1 claude-3-5-sonnet", settings: &settings)
    #expect(res1 == .updated(key: "defaultModel", displayValue: "claude-3-5-sonnet"))
    #expect(settings.defaultModel == "claude-3-5-sonnet")

    let res2 = SettingsMenuFormatter.handleInput("language ja", settings: &settings)
    #expect(res2 == .updated(key: "language", displayValue: "ja"))
    #expect(settings.language == "ja")
  }

  @Test("✅ handleInput 支援 'unset' 清除欄位")
  func testHandleInputUnset() {
    var settings = AgentSettings()
    settings.defaultModel = "gpt-4o"
    settings.language = "zh-TW"

    let res1 = SettingsMenuFormatter.handleInput("unset 1", settings: &settings)
    #expect(res1 == .updated(key: "defaultModel", displayValue: nil))
    #expect(settings.defaultModel == nil)

    let res2 = SettingsMenuFormatter.handleInput("language unset", settings: &settings)
    #expect(res2 == .updated(key: "language", displayValue: nil))
    #expect(settings.language == nil)
  }

  @Test("✅ handleInput 文字欄位單獨輸入時回傳 promptValue 提示")
  func testHandleInputPromptValue() {
    var settings = AgentSettings()
    let res = SettingsMenuFormatter.handleInput("1", settings: &settings)
    if case .promptValue(let key, _) = res {
      #expect(key == "defaultModel")
    } else {
      Issue.record("預期回傳 .promptValue")
    }
  }

  @Test("✅ CommandMenu 包含 /settings 項目")
  func testCommandMenuContainsSettings() {
    let menu = CommandMenuState()
    let hasSettings = menu.allCommands.contains(where: { $0.name == "/settings" })
    #expect(hasSettings)
  }
}
