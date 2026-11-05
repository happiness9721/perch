import Foundation
import PerchCLI
import Testing

@Suite("指令選單與自動補完測試 (CommandMenu)")
struct CommandMenuTests {

  @Test("✅ 輸入 '/' 觸發選單並列出所有可用指令")
  func testMenuActivationOnSlash() {
    var menu = CommandMenuState()
    #expect(!menu.isVisible)

    menu.update(query: "/")
    #expect(menu.isVisible)
    let expectedCount = menu.allCommands.filter { !$0.name.contains(" ") }.count
    #expect(menu.filteredCommands.count == expectedCount)
    #expect(menu.selectedIndex == 0)
    #expect(menu.selectedCommand?.name == "/model")
  }

  @Test("✅ 輸入 '/m' 正確過濾至相符指令 (如 /model)")
  func testMenuFiltering() {
    var menu = CommandMenuState()
    menu.update(query: "/m")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.count == 1)
    #expect(menu.selectedCommand?.name == "/model")
  }

  @Test("✅ 方向鍵循環選取指令 (selectNext, selectPrevious)")
  func testMenuNavigation() {
    var menu = CommandMenuState()
    menu.update(query: "/")
    #expect(menu.selectedIndex == 0)

    menu.selectNext()
    #expect(menu.selectedIndex == 1)
    #expect(menu.selectedCommand?.name == "/reasoning")

    menu.selectPrevious()
    #expect(menu.selectedIndex == 0)
    #expect(menu.selectedCommand?.name == "/model")

    // 向上循環到最後一個
    menu.selectPrevious()
    #expect(menu.selectedIndex == menu.filteredCommands.count - 1)
  }

  @Test("✅ Tab 補完提供相應的插入字串 (insertText)")
  func testTabCompletion() {
    var menu = CommandMenuState()
    menu.update(query: "/mod")
    #expect(menu.isVisible)
    let selected = menu.selectedCommand
    #expect(selected != nil)
    #expect(selected?.insertText == "/model ")
  }

  @Test("✅ 一般文字不顯示選單")
  func testMenuHiddenForNormalText() {
    var menu = CommandMenuState()
    menu.update(query: "hello agent")
    #expect(!menu.isVisible)
    #expect(menu.filteredCommands.isEmpty)
    #expect(menu.selectedCommand == nil)
  }

  @Test("✅ 選單渲染產生乾淨無框線選單與選取指標")
  func testMenuRendering() {
    var menu = CommandMenuState()
    menu.update(query: "/")
    let rendered = PerchTheme.renderCommandMenu(menu: menu, maxCols: 60)
    #expect(!rendered.isEmpty)
    let allText = rendered.joined(separator: "\n")
    #expect(allText.contains("Commands"))
    #expect(allText.contains("❯"))
    #expect(allText.contains("/model"))
    // 不包含易跑版之包圍框線
    #expect(!allText.contains("╭"))
    #expect(!allText.contains("╰"))
    #expect(!allText.contains("│"))
  }

  @Test("✅ 指令選單包含 /skills 技能查詢指令")
  func testMenuContainsSkillsCommand() {
    var menu = CommandMenuState()
    menu.update(query: "/sk")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.contains { $0.name == "/skills" })
  }

  // MARK: - @ 檔案附加自動補完測試

  @Test("✅ 輸入 '@' 觸發檔案附加選單並列出所有 Workspace 檔案")
  func testMenuActivationOnAt() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Sources/PerchCLI/PerchCommand.swift"])
    #expect(!menu.isVisible)

    menu.update(query: "@")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.count == 2)
    #expect(menu.selectedIndex == 0)
    #expect(menu.selectedCommand?.name == "README.md")
    #expect(menu.activeTrigger == .file)
  }

  @Test("✅ 輸入 '@S' 正確過濾至相符檔案")
  func testMenuFilteringOnAt() {
    var menu = CommandMenuState()
    menu.setFileItems([
      "Sources/PerchCLI/PerchCommand.swift",
      "Sources/PerchCLI/UI/CommandMenu.swift",
      "README.md",
    ])
    menu.update(query: "@S")
    #expect(menu.isVisible)
    // 兩個以 S 開頭的檔案：Sources/...
    #expect(menu.filteredCommands.count == 2)
    #expect(menu.activeTrigger == .file)
  }

  @Test("✅ @ 檔案補完提供相應的插入字串 (insertText)")
  func testTabCompletionOnAt() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift"])
    menu.update(query: "@R")
    #expect(menu.isVisible)
    let selected = menu.selectedCommand
    #expect(selected != nil)
    #expect(selected?.name == "README.md")
    #expect(selected?.insertText == "@README.md ")
  }

  @Test("✅ 可直接輸入檔名片段進行 @ 檔案自動補完（不需從根目錄開始）")
  func testAtFilenameFragmentMatching() {
    var menu = CommandMenuState()
    menu.setFileItems([
      "Sources/PerchCLI/PerchCommand.swift",
      "Sources/PerchCLI/UI/CommandMenu.swift",
      "README.md",
    ])
    // 輸入檔名片段（非路徑前綴），應能匹配到對應檔案
    menu.update(query: "@PerchCommand")
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)
    #expect(menu.filteredCommands.contains { $0.name == "Sources/PerchCLI/PerchCommand.swift" })
    #expect(!menu.filteredCommands.contains { $0.name == "README.md" })

    // 輸入副檔名片段也應能匹配
    menu.update(query: "@.swift")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.count == 2)

    // 輸入不存在的檔名片段，選單應隱藏
    menu.update(query: "@NonExistentFile")
    #expect(!menu.isVisible)
    #expect(menu.filteredCommands.isEmpty)
  }

  @Test("✅ 一般 '/' 指令不會與 '@' 檔案選單混淆")
  func testAtDoesNotInterfereWithSlash() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md"])
    menu.update(query: "/")
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .command)
    #expect(menu.filteredCommands.contains { $0.name == "/model" })

    menu.update(query: "@")
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)
    #expect(menu.filteredCommands.contains { $0.name == "README.md" })
  }

  @Test("✅ 清空查詢後選單隱藏並重設觸發模式")
  func testMenuHiddenAfterClearingQuery() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md"])
    menu.update(query: "@")
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)

    menu.update(query: "hello")
    #expect(!menu.isVisible)
    #expect(menu.filteredCommands.isEmpty)
    #expect(menu.activeTrigger == .none)
  }
}
