import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("SettingsScreen TUI 互動操作測試 (SettingsScreenTests)")
struct SettingsScreenTests {

  @Test("✅ 初始化狀態正確包含 10 項標準設定且未處於確認儲存狀態")
  func testInitialState() {
    let settings = AgentSettings()
    let controller = SettingsScreenController(settings: settings)

    #expect(controller.items.count == 10)
    #expect(controller.selectedIndex == 0)
    if case .editing = controller.mode {
    } else {
      #expect(Bool(false), "預期為 editing 模式")
    }
    #expect(controller.items.map(\.key) == SettingsScreenController.standardItemKeys)
    #expect(controller.items.map(\.key) == AgentSettings.propertyOrder)
  }

  @Test("✅ enabledModels 正確過濾 defaultModel 可選之候選模型清單")
  func testEnabledModelsFilterCandidates() {
    var settings = AgentSettings()
    settings.enabledModels = ["custom-model-a", "custom-model-b"]
    let controller = SettingsScreenController(settings: settings)

    let defaultModelItem = controller.items.first { $0.key == "defaultModel" }
    #expect(defaultModelItem != nil)
    let candidates = (defaultModelItem?.candidates as? [String]) ?? []
    #expect(candidates.contains("custom-model-a"))
    #expect(candidates.contains("custom-model-b"))
    #expect(!candidates.contains("mock-local"))
  }

  @Test("✅ 上下鍵（↑ / ↓）切換要修改的參數並支援循環")
  func testNavigationUpDown() {
    let controller = SettingsScreenController(settings: AgentSettings())

    #expect(controller.selectedIndex == 0)

    // 向下移動
    _ = controller.handleKey(.down)
    #expect(controller.selectedIndex == 1)

    _ = controller.handleKey(.down)
    #expect(controller.selectedIndex == 2)

    // 向上移動
    _ = controller.handleKey(.up)
    #expect(controller.selectedIndex == 1)

    // 在頂部向上循環至最末項
    _ = controller.handleKey(.up)
    #expect(controller.selectedIndex == 0)
    _ = controller.handleKey(.up)
    #expect(controller.selectedIndex == 9)

    // 在底部向下循環至首項
    _ = controller.handleKey(.down)
    #expect(controller.selectedIndex == 0)
  }

  @Test("✅ 左右鍵（← / →）直接修改/循環切換參數值（不需按 Enter 即可直接修改）")
  func testLeftRightDirectAdjustment() {
    let controller = SettingsScreenController(settings: AgentSettings())

    // 移動到 enableTracing 項目
    let tracingIdx = controller.items.firstIndex(where: { $0.key == "enableTracing" }) ?? 4
    controller.selectedIndex = tracingIdx
    #expect(controller.settings.enableTracing == nil)

    // 左右鍵直接調整布林值
    _ = controller.handleKey(.right)
    #expect(controller.settings.enableTracing == true)

    _ = controller.handleKey(.right)
    #expect(controller.settings.enableTracing == false)

    _ = controller.handleKey(.left)
    #expect(controller.settings.enableTracing == true)

    // 移動到 reasoningTier 項目
    let reasoningIdx = controller.items.firstIndex(where: { $0.key == "reasoningTier" }) ?? 3
    controller.selectedIndex = reasoningIdx
    #expect(controller.settings.reasoningTier == nil)

    _ = controller.handleKey(.right)
    #expect(controller.settings.reasoningTier == "low")

    _ = controller.handleKey(.right)
    #expect(controller.settings.reasoningTier == "medium")

    // 移動到 maxOutputLines 項目
    let linesIdx = controller.items.firstIndex(where: { $0.key == "maxOutputLines" }) ?? 9
    controller.selectedIndex = linesIdx
    #expect(controller.settings.maxOutputLines == nil)

    _ = controller.handleKey(.right)
    #expect(controller.settings.maxOutputLines == 20)

    _ = controller.handleKey(.right)
    #expect(controller.settings.maxOutputLines == 50)

    // 向左循環應可切換至 5 行選項
    _ = controller.handleKey(.backspace)
    #expect(controller.settings.maxOutputLines == nil)
    _ = controller.handleKey(.left)
    #expect(controller.settings.maxOutputLines == 5)
  }

  @Test("✅ 按下 Backspace 恢復為預設值 (nil) 並以灰色字顯示預設值內容")
  func testBackspaceResetsToDefault() {
    var settings = AgentSettings()
    settings.enableSandboxedBash = false
    settings.defaultModel = "claude-3-5-sonnet"

    let controller = SettingsScreenController(settings: settings)

    // 項目 1: defaultModel
    controller.selectedIndex = 0
    #expect(controller.settings.defaultModel == "claude-3-5-sonnet")

    _ = controller.handleKey(.backspace)
    #expect(controller.settings.defaultModel == nil)

    // enableSandboxedBash 項目
    let bashIdx = controller.items.firstIndex(where: { $0.key == "enableSandboxedBash" }) ?? 8
    controller.selectedIndex = bashIdx
    #expect(controller.settings.enableSandboxedBash == false)

    _ = controller.handleKey(.backspace)
    #expect(controller.settings.enableSandboxedBash == nil)

    // 驗證渲染時以「(預設)」標記呈現預設值
    let output = controller.render(cols: 80)
    #expect(output.contains("true (預設)"))
    let expectedDefaultModel = ModelRegistry.shared.loadedModels.first?.id ?? "mock-local"
    #expect(output.contains("\(expectedDefaultModel) (預設)"))
  }

  @Test("✅ 模型勾選選單：Space 切換勾選、A 全選/反選、Enter 儲存並更新 defaultModel 候選")
  func testModelChecklistSpaceToggleAndEnterSave() {
    let controller = SettingsScreenController(settings: AgentSettings())

    // 移動至 enabledModels 項目並開啟清單
    let enabledModelsIdx = controller.items.firstIndex(where: { $0.key == "enabledModels" }) ?? 1
    controller.selectedIndex = enabledModelsIdx

    // 按下 Space 開啟清單
    _ = controller.handleKey(.char(" "))
    if case .modelChecklist(let items, _, _, _) = controller.mode {
      #expect(!items.isEmpty)
    } else {
      #expect(Bool(false), "預期為 modelChecklist 模式")
    }

    // 渲染清單確認包含指示與勾選框
    let checklistRender = controller.render(cols: 80)
    #expect(checklistRender.contains("Enabled Models") || checklistRender.contains("已啟用模型"))

    // 清空勾選（按 A 全反選）
    _ = controller.handleKey(.char("a"))
    #expect(controller.checkedModelIds.isEmpty)

    // 在項目 0 按 Space 勾選
    controller.modelChecklistIndex = 0
    _ = controller.handleKey(.char(" "))
    let firstModelId = controller.modelChecklistItems[0].id
    #expect(controller.checkedModelIds.contains(firstModelId))

    // 再次按 Space 取消勾選
    _ = controller.handleKey(.char(" "))
    #expect(!controller.checkedModelIds.contains(firstModelId))

    // 重新勾選第 0 個模型
    _ = controller.handleKey(.char(" "))
    #expect(controller.checkedModelIds.contains(firstModelId))

    // 按下 Enter 儲存勾選變更
    _ = controller.handleKey(.enter)
    if case .editing = controller.mode {
    } else {
      #expect(Bool(false), "預期回到 editing 模式")
    }
    #expect(controller.settings.enabledModels == [firstModelId])

    // 確認 defaultModel 的可選名單即時同步更新為僅包含勾選的模型
    let defaultModelItem = controller.items.first { $0.key == "defaultModel" }
    let candidates = (defaultModelItem?.candidates as? [String]) ?? []
    #expect(candidates == [firstModelId])
  }

  @Test("✅ 模型勾選選單：Esc 取消時不儲存變更")
  func testModelChecklistEscapeCancelsChanges() {
    var settings = AgentSettings()
    settings.enabledModels = ["mock-local"]
    let controller = SettingsScreenController(settings: settings)

    controller.openModelChecklist()
    if case .modelChecklist = controller.mode {
    } else {
      #expect(Bool(false), "預期處於 modelChecklist 模式")
    }

    // 清空所有勾選
    _ = controller.handleKey(.char("a"))

    // 按 Esc 放棄返回
    _ = controller.handleKey(.escape)
    if case .editing = controller.mode {
    } else {
      #expect(Bool(false), "預期回到 editing 模式")
    }
    // 設定保持原本值
    #expect(controller.settings.enabledModels == ["mock-local"])
  }

  @Test("✅ 畫面無冗餘預設值欄位，單一數值欄位清楚呈現目前值與預設值")
  func testRenderCleanTableWithSingleValueColumn() {
    var settings = AgentSettings()
    settings.defaultModel = "gpt-4o"
    settings.enableSandboxedBash = true

    let controller = SettingsScreenController(settings: settings)
    let output = controller.render(cols: 80)

    #expect(output.contains("Perch"))
    #expect(output.contains("defaultModel"))
    #expect(output.contains("gpt-4o"))
    #expect(output.contains("enableSandboxedBash"))
    #expect(output.contains("true"))
    // 未設定欄位（如 language）呈現預設值
    #expect(output.contains("zh-TW (預設)"))
    // 表頭無獨立的「預設值 (Default)」欄位
    #expect(!output.contains("預設值 (Default)"))
    #expect(output.contains("目前數值"))
  }

  @Test("✅ 目前選定項目以左右標記 ◄ ► 突顯")
  func testRenderSelectionArrows() {
    let controller = SettingsScreenController(settings: AgentSettings())
    controller.selectedIndex = 0

    let output = controller.render(cols: 80)
    #expect(output.contains("◄"))
    #expect(output.contains("►"))
  }

  @Test("✅ 按下 Esc 進入儲存確認 (y/N)")
  func testEscapeAsksSaveConfirmation() {
    let controller = SettingsScreenController(settings: AgentSettings())

    if case .editing = controller.mode {
    } else {
      #expect(Bool(false), "預期為 editing 模式")
    }

    let action = controller.handleKey(.escape)
    #expect(action == .continueRunning)
    #expect(controller.isConfirmingSave == true)

    let output = controller.render(cols: 80)
    #expect(output.contains("要儲存設定變更嗎？"))
    #expect(output.contains("(y/N)"))
  }

  @Test("✅ 儲存確認下輸入 'y' 儲存退出，輸入 'n' 或 Enter 捨棄退出，輸入 Esc 取消確認")
  func testSaveConfirmationChoices() {
    // 選擇 y
    let c1 = SettingsScreenController(settings: AgentSettings())
    c1.settings.defaultModel = "gpt-4o"
    _ = c1.handleKey(.escape)
    let a1 = c1.handleKey(.char("y"))
    #expect(a1 == .saveAndExit(c1.settings))

    // 選擇 n
    let c2 = SettingsScreenController(settings: AgentSettings())
    _ = c2.handleKey(.escape)
    let a2 = c2.handleKey(.char("n"))
    #expect(a2 == .discardAndExit)

    // 按 Enter (預設為 N)
    let c3 = SettingsScreenController(settings: AgentSettings())
    _ = c3.handleKey(.escape)
    let a3 = c3.handleKey(.enter)
    #expect(a3 == .discardAndExit)

    // 按 Esc 取消確認對話
    let c4 = SettingsScreenController(settings: AgentSettings())
    _ = c4.handleKey(.escape)
    if case .confirmingSave = c4.mode {
    } else {
      #expect(Bool(false), "預期為 confirmingSave 模式")
    }
    let a4 = c4.handleKey(.escape)
    #expect(a4 == .continueRunning)
    if case .editing = c4.mode {
    } else {
      #expect(Bool(false), "預期回到 editing 模式")
    }
  }

  @Test("✅ 變更語言後設定畫面與標題欄位立即切換為對應語系")
  func testImmediateLanguageSwitchInSettingsScreen() {
    let controller = SettingsScreenController(settings: AgentSettings())

    // 初始為預設繁體中文
    let outputZh = controller.render(cols: 80)
    #expect(outputZh.contains("設定項目"))
    #expect(outputZh.contains("目前數值"))
    #expect(outputZh.contains("預設模型"))
    #expect(outputZh.contains("(預設)"))

    // 切換至項目 (language) 並調整為 "en"
    let langIdx = controller.items.firstIndex(where: { $0.key == "language" }) ?? 2
    controller.selectedIndex = langIdx
    _ = controller.handleKey(.right)  // 從 zh-TW 調整為 en
    #expect(controller.settings.language == "en")

    // 驗證畫面立即響應切換為全英文
    let outputEn = controller.render(cols: 80)
    #expect(outputEn.contains("Setting"))
    #expect(outputEn.contains("Current Value"))
    #expect(outputEn.contains("Default Model"))
    #expect(outputEn.contains("(default)"))
    #expect(outputEn.contains("Status: Use ↑/↓ to navigate"))

    // 再按右鍵切換為 "zh-CN"
    _ = controller.handleKey(.right)
    #expect(controller.settings.language == "zh-CN")
    let outputZhAgain = controller.render(cols: 80)
    #expect(outputZhAgain.contains("設定項目"))
    #expect(outputZhAgain.contains("(預設)"))
  }

  @Test("✅ CommandMenu 支援依語言即時更新指令說明文字")
  func testCommandMenuLanguageSwitch() {
    var menu = CommandMenuState()

    // 預設繁中說明
    menu.updateLanguage("zh-TW")
    let settingsCmdZh = menu.allCommands.first(where: { $0.name == "/settings" })
    #expect(settingsCmdZh?.description == "開啟設定選單調整設定項目")

    // 切換為英文
    menu.updateLanguage("en")
    let settingsCmdEn = menu.allCommands.first(where: { $0.name == "/settings" })
    #expect(settingsCmdEn?.description == "Open interactive settings menu to adjust configuration")
  }
}
