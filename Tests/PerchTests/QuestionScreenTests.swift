import Foundation
import Testing

@testable import PerchCLI
@testable import PerchCore

@Suite("QuestionScreen TUI 互動操作測試")
struct QuestionScreenTests {

  @Test("✅ 上下鍵循環導覽選項（包含最末之自行輸入選項）")
  func testNavigationUpDown() {
    let screen = QuestionScreenController(
      question: "選擇哪種架構？",
      options: ["選項 1", "選項 2", "選項 3"]
    )

    #expect(screen.selectedIndex == 0)
    #expect(screen.totalOptionsCount == 4)

    // 向下移動
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 1)

    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 2)

    // 移動到最末項（自行輸入選項）
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 3)

    // 循環回到開頭
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 0)

    // 向上移動循環至最末
    _ = screen.handleKey(.up)
    #expect(screen.selectedIndex == 3)
  }

  @Test("✅ 單選模式下按數字鍵直接選取並回傳答案")
  func testNumberKeySelectSingleMode() {
    let screen = QuestionScreenController(
      question: "選擇哪種語言？",
      options: ["Swift", "Rust", "Go"]
    )

    let action = screen.handleKey(.char("2"))
    #expect(action == .answered("Rust"))
  }

  @Test("✅ 單選模式下按 Enter 確認選取")
  func testEnterConfirmSingleMode() {
    let screen = QuestionScreenController(
      question: "選擇何種測試框架？",
      options: ["Swift Testing", "XCTest"]
    )

    _ = screen.handleKey(.down)
    let action = screen.handleKey(.enter)
    #expect(action == .answered("XCTest"))
  }

  @Test("✅ 多選模式下使用空白鍵勾選與 Enter 送出所有選取項")
  func testMultiSelectMode() {
    let screen = QuestionScreenController(
      question: "選擇需要的特性（多選）",
      options: ["WAL 模式", "外鍵約束", "自動快取"],
      isMultiSelect: true
    )

    // 勾選第 1 項 (index 0)
    _ = screen.handleKey(.char(" "))
    #expect(screen.checkedIndices.contains(0))

    // 移動到第 3 項並勾選
    _ = screen.handleKey(.down)
    _ = screen.handleKey(.down)
    _ = screen.handleKey(.char(" "))
    #expect(screen.checkedIndices.contains(2))

    let action = screen.handleKey(.enter)
    #expect(action == .answered("WAL 模式; 自動快取"))
  }

  @Test("✅ 按 Esc / Ctrl+C 取消問答")
  func testDismiss() {
    let screen = QuestionScreenController(
      question: "測試取消",
      options: ["A", "B"]
    )

    let escAction = screen.handleKey(.escape)
    #expect(escAction == .dismiss)

    let ctrlCAction = screen.handleKey(.ctrlC)
    #expect(ctrlCAction == .dismiss)
  }

  @Test("✅ 渲染輸出採用本專案標準無邊框風格，包含問題、選項、自訂選項與操作提示")
  func testRenderOutput() {
    let screen = QuestionScreenController(
      question: "請問你想要哪種配置？",
      options: ["預設配置", "進階配置"]
    )

    let rendered = screen.render(cols: 80)
    #expect(rendered.contains("請問你想要哪種配置？"))
    #expect(rendered.contains("預設配置"))
    #expect(rendered.contains("進階配置"))
    #expect(rendered.contains("自行輸入其他答案"))
    #expect(rendered.contains("需求釐清問題"))

    // 確認無邊框字元
    #expect(!rendered.contains("┌"))
    #expect(!rendered.contains("└"))
    #expect(!rendered.contains("│"))
    #expect(!rendered.contains("├"))
  }

  @Test("✅ 自行輸入其他答案：進入輸入模式、鍵入字元、倒退鍵與送出")
  func testCustomOptionInputMode() {
    let screen = QuestionScreenController(
      question: "請選擇提供者",
      options: ["OpenAI", "Anthropic"]
    )

    // 移動到最末項（自訂選項）並按 Enter 進入自訂輸入模式
    _ = screen.handleKey(.down)
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 2)
    #expect(screen.isCustomInputMode == false)

    _ = screen.handleKey(.enter)
    #expect(screen.isCustomInputMode == true)

    // 輸入 "NVIDIA"
    for ch in "NVIDIA" {
      _ = screen.handleKey(.char(ch))
    }
    #expect(screen.customInputBuffer == "NVIDIA")

    // 倒退鍵
    _ = screen.handleKey(.backspace)
    #expect(screen.customInputBuffer == "NVIDI")

    _ = screen.handleKey(.char("A"))
    #expect(screen.customInputBuffer == "NVIDIA")

    // 按 Enter 送出
    let action = screen.handleKey(.enter)
    #expect(action == .answered("NVIDIA"))
  }

  @Test("✅ 自行輸入模式下按 Esc 取消輸入返回選項選單")
  func testCustomOptionInputModeCancel() {
    let screen = QuestionScreenController(
      question: "請選擇提供者",
      options: ["OpenAI", "Anthropic"]
    )

    // 按數字 3 直接跳到自訂選項並進入輸入模式
    _ = screen.handleKey(.char("3"))
    #expect(screen.isCustomInputMode == true)

    _ = screen.handleKey(.char("X"))
    #expect(screen.customInputBuffer == "X")

    // 按 Esc 退出自訂輸入模式
    let action = screen.handleKey(.escape)
    #expect(action == .continueRunning)
    #expect(screen.isCustomInputMode == false)
  }

  @Test("✅ 自訂輸入模式游標精確定位與左右導航、行首行尾快捷鍵")
  func testCustomOptionCursorPositionAndNavigation() {
    let screen = QuestionScreenController(
      question: "選擇架構決策",
      options: ["選項 1", "選項 2"]
    )

    // 非自訂輸入模式：cursorPosition 為 nil
    let (renderedInit, cursorInit) = screen.renderWithCursor(cols: 80)
    #expect(!renderedInit.isEmpty)
    #expect(cursorInit == nil)

    // 進入自訂輸入模式
    _ = screen.handleKey(.char("3"))
    #expect(screen.isCustomInputMode == true)

    // 輸入 "ABC"
    _ = screen.handleKey(.char("A"))
    _ = screen.handleKey(.char("B"))
    _ = screen.handleKey(.char("C"))
    #expect(screen.customInputBuffer == "ABC")
    #expect(screen.cursorIndex == 3)

    let (_, cursorAfterTyping) = screen.renderWithCursor(cols: 80)
    #expect(cursorAfterTyping != nil)
    guard let cursor1 = cursorAfterTyping else { return }

    // 左移游標並插入 "X" -> "ABXC"
    _ = screen.handleKey(.left)
    #expect(screen.cursorIndex == 2)
    _ = screen.handleKey(.char("X"))
    #expect(screen.customInputBuffer == "ABXC")
    #expect(screen.cursorIndex == 3)

    // Home / Ctrl+A 跳至行首
    _ = screen.handleKey(.home)
    #expect(screen.cursorIndex == 0)

    // End / Ctrl+E 跳至行尾
    _ = screen.handleKey(.end)
    #expect(screen.cursorIndex == 4)

    // 驗證 cursorPosition 在輸入文字後正確定位於該列
    let (_, cursorFinal) = screen.renderWithCursor(cols: 80)
    #expect(cursorFinal != nil)
    #expect(cursorFinal?.row == cursor1.row)
    #expect((cursorFinal?.col ?? 0) > cursor1.col)
  }

  @Test("✅ 渲染輸出絕不包含尾端換行符（防止終端機在最後一行觸發向上捲動）")
  func testRenderOutputDoesNotEndWithNewline() {
    let screen = QuestionScreenController(
      question: "選擇哪種架構？",
      options: ["選項 A", "選項 B"]
    )
    let rendered = screen.render(cols: 80)
    #expect(!rendered.isEmpty)
    #expect(!rendered.hasSuffix("\n"), "QuestionScreen 渲染輸出不應以換行結尾")

    let (withCursorRendered, _) = screen.renderWithCursor(cols: 80)
    #expect(!withCursorRendered.isEmpty)
    #expect(!withCursorRendered.hasSuffix("\n"), "QuestionScreen renderWithCursor 輸出不應以換行結尾")
  }

  @Test("✅ 當 allowCustomInput 為 false 時，不提供自行輸入選項且導覽僅限於既定選項")
  func testDisabledCustomInputOptionsCountAndNavigation() {
    let screen = QuestionScreenController(
      question: "請選擇要登入的模型供應商 (Provider)：",
      options: ["nvidia", "取消"],
      allowCustomInput: false
    )

    #expect(screen.totalOptionsCount == 2)
    #expect(screen.customOptionIndex == nil)
    #expect(screen.effectiveAllowCustomInput == false)
    #expect(screen.selectedIndex == 0)

    // 向下移動至「取消」
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 1)

    // 再次向下移動循環回到「nvidia」（不進入自行輸入選項）
    _ = screen.handleKey(.down)
    #expect(screen.selectedIndex == 0)

    // 向上移動循環至「取消」
    _ = screen.handleKey(.up)
    #expect(screen.selectedIndex == 1)

    // 按下超出範圍的數字鍵（例如 3）維持當前狀態
    _ = screen.handleKey(.char("3"))
    #expect(screen.selectedIndex == 1)
    #expect(screen.isCustomInputMode == false)

    // 按下數字鍵 1 直接選取 nvidia
    let action1 = screen.handleKey(.char("1"))
    #expect(action1 == .answered("nvidia"))

    // 按下數字鍵 2 直接選取 取消
    let action2 = screen.handleKey(.char("2"))
    #expect(action2 == .answered("取消"))
  }

  @Test("✅ 當 allowCustomInput 為 false 時，渲染輸出不包含自行輸入選項與標籤")
  func testDisabledCustomInputRenderOutput() {
    let screen = QuestionScreenController(
      question: "請選擇要登入的模型供應商 (Provider)：",
      options: ["nvidia", "取消"],
      allowCustomInput: false
    )

    let rendered = screen.render(cols: 80)
    #expect(rendered.contains("1. nvidia"))
    #expect(rendered.contains("2. 取消"))
    #expect(!rendered.contains("3."))
    #expect(!rendered.contains("自行輸入"))
    #expect(rendered.contains("1-2"))
  }
}
