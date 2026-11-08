import Foundation
import Testing

@testable import PerchCLI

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

  @Test("✅ 輸入 '/m' 正確過濾至相符指令 (如 /model 與 /mcp 系列)")
  func testMenuFiltering() {
    var menu = CommandMenuState()
    menu.update(query: "/m")
    #expect(menu.isVisible)
    #expect(
      menu.filteredCommands.map(\.name) == ["/model", "/mcp", "/mcp reload", "/mcp trust"]
    )
    #expect(menu.selectedCommand?.name == "/model")

    menu.update(query: "/mo")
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

  @Test("✅ renderCommandMenu 指令名稱以 20 字元寬度 padding 對齊")
  func testMenuRenderingPadding() {
    var menu = CommandMenuState()
    menu.update(query: "/")
    let rendered = PerchTheme.renderCommandMenu(menu: menu, maxCols: 120)
    #expect(!rendered.isEmpty)

    let prefixLen = 5  // "   ❯ " 或空白指標的固定前綴長度
    let nameWidth = 20  // item.name.padding(toLength: 20, withPad: " ", startingAt: 0)

    for line in rendered.dropFirst() {
      let stripped = line.strippingANSI

      // 總行寬度不應超過 maxCols
      #expect(stripped.visibleDisplayWidth <= 120)

      // 名稱欄位應被 padding 到 20 個字符寬度
      guard stripped.count >= prefixLen + nameWidth else { continue }
      let nameField = String(stripped.dropFirst(prefixLen).prefix(nameWidth))
      #expect(nameField.visibleDisplayWidth == nameWidth)
    }
  }

  @Test("✅ 指令選單包含 /skills 技能查詢指令")
  func testMenuContainsSkillsCommand() {
    var menu = CommandMenuState()
    menu.update(query: "/sk")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.contains { $0.name == "/skills" })
  }

  @Test("✅ 指令選單包含 /mcp、/mcp reload 與 /mcp trust 指令")
  func testMenuContainsMCPCommands() {
    var menu = CommandMenuState()
    menu.update(query: "/mcp ")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.contains { $0.name == "/mcp reload" })
    #expect(menu.filteredCommands.contains { $0.name == "/mcp trust" })
  }

  @Test("✅ 指令選單包含 /tracing view 追蹤檢視指令")
  func testMenuContainsTracingViewCommand() {
    var menu = CommandMenuState()
    menu.update(query: "/tracing ")
    #expect(menu.isVisible)
    #expect(menu.filteredCommands.contains { $0.name == "/tracing view" })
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

  @Test("✅ 非行首處，只要前面有空白後輸入 '@' 即觸發檔案選單")
  func testMenuActivationOnAtAfterSpace() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift"])

    // 行中空白後輸入 @
    let query1 = "請幫我看 @"
    menu.update(query: query1, cursorCol: query1.count)
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)
    #expect(menu.filteredCommands.count == 2)

    // 輸入部分檔名過濾
    let query2 = "請幫我看 @REA"
    menu.update(query: query2, cursorCol: query2.count)
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)
    #expect(menu.filteredCommands.count == 1)
    #expect(menu.selectedCommand?.name == "README.md")
  }

  @Test("✅ 非行首處若前面沒有空白，輸入 '@' 不得觸發選單（例如 email）")
  func testMenuNotActivatedOnAtWithoutLeadingSpace() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift"])

    // 前面非空白字元
    let emailQuery = "聯絡 user@example.com"
    menu.update(query: emailQuery, cursorCol: emailQuery.count)
    #expect(!menu.isVisible)
    #expect(menu.activeTrigger == .none)

    let inlineAt = "foo@bar"
    menu.update(query: inlineAt, cursorCol: inlineAt.count)
    #expect(!menu.isVisible)
    #expect(menu.activeTrigger == .none)
  }

  @Test("✅ Tab 補完僅替換游標處之 @query，完整保留前綴與後綴文字")
  func testTabCompletionPreservesPrefixAndSuffix() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift"])

    let fullLine = "請幫我確認 @REA 的內容並回覆"
    // 游標在 @REA 後面（即字串 index 10）
    let cursorCol = "請幫我確認 @REA".count
    menu.update(query: fullLine, cursorCol: cursorCol)
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)

    let selected = menu.selectedCommand
    #expect(selected != nil)
    #expect(selected?.name == "README.md")

    let (newLine, newCursorCol) = menu.applyCompletion(
      selected: selected!,
      currentLine: fullLine,
      cursorCol: cursorCol
    )

    // 補完結果必須保留前綴 "請幫我確認 " 與後綴 " 的內容並回覆"
    #expect(newLine == "請幫我確認 @README.md  的內容並回覆")
    // 游標位置必須落在補完項目末尾（"請幫我確認 " 的長度 + "@README.md " 的長度）
    #expect(newCursorCol == "請幫我確認 ".count + "@README.md ".count)
  }

  @Test("✅ @ 後方已有空白字元時（游標離開標記）選單自動隱藏")
  func testMenuHiddenWhenSpaceAfterAt() {
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift"])

    // 游標在空白後面
    let lineWithSpace = "請看 @README.md "
    menu.update(query: lineWithSpace, cursorCol: lineWithSpace.count)
    #expect(!menu.isVisible)

    // 後續繼續輸入其他文字
    let lineWithMoreText = "請看 @README.md 已經完成"
    menu.update(query: lineWithMoreText, cursorCol: lineWithMoreText.count)
    #expect(!menu.isVisible)
  }

  @Test("✅ 附加檔案提取 (extractAttachedFilePaths) 正確過濾非附件標記並抓取合法檔案路徑")
  func testExtractAttachedFilePathsFiltersEmail() {
    let text = "請寄給 dev@example.com 並參考 @README.md 以及 @Sources/PerchCLI/PerchCommand.swift"
    let paths = InteractiveSession.extractAttachedFilePaths(from: text)
    #expect(paths.count == 2)
    #expect(paths.contains("README.md"))
    #expect(paths.contains("Sources/PerchCLI/PerchCommand.swift"))
    #expect(!paths.contains("example.com"))
  }
}
