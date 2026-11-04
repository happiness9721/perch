import Foundation
import PerchCLI
import Testing

@Suite("文字輸入狀態與多行動態伸縮測試 (TextInputState)")
struct TextInputStateTests {

  @Test("✅ 初始狀態為單行空白且游標在 (0, 0)")
  func testInitialState() {
    let state = TextInputState()
    #expect(state.lineCount == 1)
    #expect(state.cursorLine == 0)
    #expect(state.cursorCol == 0)
    #expect(state.isEmpty)
    #expect(state.fullText == "")
  }

  @Test("✅ 單行字元輸入與游標前進")
  func testCharacterInsertion() {
    var state = TextInputState()
    state.insertCharacter("h")
    state.insertCharacter("i")
    #expect(state.lineCount == 1)
    #expect(state.cursorLine == 0)
    #expect(state.cursorCol == 2)
    #expect(state.currentLine == "hi")
    #expect(state.fullText == "hi")
  }

  @Test("✅ 按下換行 (insertNewline) 輸入框向上生長，行數增加且游標換行")
  func testInsertNewlineExpandsBox() {
    var state = TextInputState()
    state.insertText("line1")
    #expect(state.lineCount == 1)

    // 換行
    state.insertNewline()
    #expect(state.lineCount == 2)
    #expect(state.cursorLine == 1)
    #expect(state.cursorCol == 0)

    state.insertText("line2")
    #expect(state.lineCount == 2)
    #expect(state.cursorLine == 1)
    #expect(state.cursorCol == 5)
    #expect(state.fullText == "line1\nline2")
  }

  @Test("✅ 在第 2 行開頭按 Backspace 合併回上一行，行數減少（輸入框縮回）")
  func testBackspaceMergesLinesAndShrinksBox() {
    var state = TextInputState()
    state.insertText("foo")
    state.insertNewline()
    state.insertText("bar")
    #expect(state.lineCount == 2)

    // 移動游標到第 2 行第 0 欄
    state.moveCursorHome()
    #expect(state.cursorCol == 0)

    // 刪除換行
    state.deleteBackward()
    #expect(state.lineCount == 1)
    #expect(state.cursorLine == 0)
    #expect(state.cursorCol == 3)
    #expect(state.currentLine == "foobar")
  }

  @Test("✅ 多行貼上 (insertText with newlines) 自動切分行數")
  func testPasteMultilineText() {
    var state = TextInputState()
    state.insertText("first\nsecond\nthird")
    #expect(state.lineCount == 3)
    #expect(state.cursorLine == 2)
    #expect(state.cursorCol == 5)
    #expect(state.lines == ["first", "second", "third"])
  }

  @Test("✅ 游標上下左右方向導覽")
  func testCursorNavigation() {
    var state = TextInputState()
    state.insertText("aaa\nbbb")
    #expect(state.cursorLine == 1)
    #expect(state.cursorCol == 3)

    state.moveCursorUp()
    #expect(state.cursorLine == 0)
    #expect(state.cursorCol == 3)

    state.moveCursorLeft()
    #expect(state.cursorCol == 2)

    state.moveCursorDown()
    #expect(state.cursorLine == 1)
    #expect(state.cursorCol == 2)

    state.moveCursorHome()
    #expect(state.cursorCol == 0)

    state.moveCursorEnd()
    #expect(state.cursorCol == 3)
  }

  @Test("✅ Ctrl+U (deleteCurrentLine) 清空目前輸入行內容，空行時移除該行")
  func testDeleteCurrentLine() {
    var state = TextInputState()
    state.insertText("single line to clear")
    state.deleteCurrentLine()
    #expect(state.currentLine == "")
    #expect(state.lineCount == 1)
    #expect(state.cursorCol == 0)

    // 多行測試
    state.insertText("first line")
    state.insertNewline()
    state.insertText("second line")
    #expect(state.lineCount == 2)

    // 第一次按 Ctrl+U 清空第二行文字
    state.deleteCurrentLine()
    #expect(state.currentLine == "")
    #expect(state.lineCount == 2)

    // 第二行已為空行時再次按 Ctrl+U，移除第二行
    state.deleteCurrentLine()
    #expect(state.lineCount == 1)
    #expect(state.currentLine == "first line")
  }
}
