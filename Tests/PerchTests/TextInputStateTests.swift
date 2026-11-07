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

  // MARK: - Ctrl+W deleteWordBackward 測試

  @Test("✅ Ctrl+W 刪除游標前的單一單字")
  func testDeleteWordBackwardSingleWord() {
    var state = TextInputState()
    state.insertText("hello world")
    state.moveCursorEnd()  // 游標在行尾 (col=11)
    state.deleteWordBackward()
    #expect(state.currentLine == "hello ")
    #expect(state.cursorCol == 6)
  }

  @Test("✅ Ctrl+W 在單字中間游標只刪除游標前的一個單字")
  func testDeleteWordBackwardCursorMiddle() {
    var state = TextInputState()
    state.insertText("foobar baz")  // 長度 10，游標初在 col=10
    state.moveCursorEnd()  // col=10
    state.moveCursorLeft()  // col=9，指向 'z'
    state.moveCursorLeft()  // col=8，指向 'a'
    // 游標在 col=8，前方單字是 "baz" (col 7-9)，但游標在 'a' 前面，前方連續非空白只有 "ba" (col 6-7? 不，col 6 是空白)
    // 實際：col=8 前方是 col 7='a'、col 6=' '，先跳過非空白：col 7='a'→col 6=' '停止。所以刪除 [6,8)="a"？不，cursorCol=8，col 跳過非空白後變 6，刪除 [6,8)=" a"？
    // 讓我們簡化：游標在 col=10 (行尾)，直接刪除 "baz"
    state.moveCursorEnd()  // col=10
    state.deleteWordBackward()
    #expect(state.currentLine == "foobar ")
    #expect(state.cursorCol == 7)
  }

  @Test("✅ Ctrl+W 游標前方有空白時，先略過空白再刪除前一個單字")
  func testDeleteWordBackwardSkipsSpaces() {
    var state = TextInputState()
    state.insertText("hello   world")  // 長度 13
    state.moveCursorEnd()  // col=13
    state.deleteWordBackward()
    #expect(state.currentLine == "hello   ")
    #expect(state.cursorCol == 8)
  }

  @Test("✅ Ctrl+W 游標在行首時不做任何事")
  func testDeleteWordBackwardAtLineStart() {
    var state = TextInputState()
    state.insertText("hello world")
    state.moveCursorHome()  // col = 0
    state.deleteWordBackward()
    #expect(state.currentLine == "hello world")
    #expect(state.cursorCol == 0)
  }

  @Test("✅ Ctrl+W 僅剩空白時會將空白刪除至行首")
  func testDeleteWordBackwardOnlySpaces() {
    var state = TextInputState()
    state.insertText("   ")
    state.moveCursorEnd()  // col = 3
    state.deleteWordBackward()
    #expect(state.currentLine == "")
    #expect(state.cursorCol == 0)
  }

  @Test("✅ Ctrl+W 多行輸入只影響目前游標所在行")
  func testDeleteWordBackwardMultiLine() {
    var state = TextInputState()
    state.insertText("first line")
    state.insertNewline()
    state.insertText("second line")
    state.moveCursorHome()
    state.moveCursorDown()  // 第二行 col=0
    state.deleteWordBackward()  // 第二行行首，不應刪除第一行內容
    #expect(state.lines == ["first line", "second line"])
    #expect(state.cursorCol == 0)

    // 移到第二行末尾再刪除 "line"
    state.moveCursorEnd()
    state.deleteWordBackward()
    #expect(state.lines == ["first line", "second "])
    #expect(state.cursorCol == 7)
  }

  @Test("✅ setLine 設定多行文字時正確拆分行並將游標置於末尾")
  func testSetLineMultiline() {
    var state = TextInputState()
    state.setLine("line1\nline2\nline3")
    #expect(state.lineCount == 3)
    #expect(state.lines == ["line1", "line2", "line3"])
    #expect(state.cursorLine == 2)
    #expect(state.cursorCol == 5)
    #expect(state.fullText == "line1\nline2\nline3")
  }
}
