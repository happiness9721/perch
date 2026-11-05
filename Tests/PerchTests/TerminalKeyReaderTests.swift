import Foundation
import Testing

@testable import PerchCLI

@Suite("終端機輸入與多行貼上測試 (TerminalKeyReader & Bracketed Paste)")
struct TerminalKeyReaderTests {

  @Test("✅ 單一字元讀取測試")
  func testSingleCharacterRead() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    let input = "a"
    input.withCString { ptr in
      _ = write(fds[1], ptr, strlen(ptr))
    }
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .char("a"))
  }

  @Test("✅ 多位元組 UTF-8 字元讀取測試")
  func testMultibyteCharacterRead() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    let input = "你"
    input.withCString { ptr in
      _ = write(fds[1], ptr, strlen(ptr))
    }
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .char("你"))
  }

  @Test("✅ 單獨按下 Enter 鍵回傳 .enter")
  func testStandaloneEnter() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    var enterByte: UInt8 = 13
    _ = write(fds[1], &enterByte, 1)
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .enter)
  }

  @Test("✅ 括號貼上 (Bracketed Paste) 正確解析多行文字為 .paste，不送出")
  func testBracketedPasteMultiline() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    let pastedContent = "line 1\nline 2\nline 3"
    let fullSequence = "\u{001B}[200~" + pastedContent + "\u{001B}[201~"
    fullSequence.withCString { ptr in
      _ = write(fds[1], ptr, strlen(ptr))
    }
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .paste("line 1\nline 2\nline 3"))
  }

  @Test("✅ 括號貼上支援 Windows CRLF 自動正規化為 \\n")
  func testBracketedPasteNormalizesCRLF() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    let fullSequence = "\u{001B}[200~first\r\nsecond\r\n\u{001B}[201~"
    fullSequence.withCString { ptr in
      _ = write(fds[1], ptr, strlen(ptr))
    }
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .paste("first\nsecond\n"))
  }

  @Test("✅ 括號貼上支援中文多行文字與特殊字元")
  func testBracketedPasteChineseContent() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    let pasted = "一次在文字框上貼入多行文字\n第二行測試內容：Hello World! 🚀"
    let fullSequence = "\u{001B}[200~" + pasted + "\u{001B}[201~"
    fullSequence.withCString { ptr in
      _ = write(fds[1], ptr, strlen(ptr))
    }
    close(fds[1])

    let key = reader.readKey(from: fds[0])
    #expect(key == .paste(pasted))
  }

  @Test("✅ 貼上完成後緊接著一般字元，後續字元不遺失 (Buffer 佇列正確)")
  func testBracketedPasteFollowedByCharacter() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    let sequence = "\u{001B}[200~pasted text\u{001B}[201~Z"
    sequence.withCString { ptr in
      _ = write(fds[1], ptr, strlen(ptr))
    }
    close(fds[1])

    let key1 = reader.readKey(from: fds[0])
    #expect(key1 == .paste("pasted text"))

    let key2 = reader.readKey(from: fds[0])
    #expect(key2 == .char("Z"))
  }

  @Test("✅ TextInputState 整合：多行貼上後單純置入文字框，不送出且行數與游標正確")
  func testTextInputStatePasteIntegration() {
    var state = TextInputState()
    #expect(state.isEmpty)

    let pastedText = """
      func greet(name: String) -> String {
        return "Hello, \\(name)!"
      }
      """
    state.insertText(pastedText)

    #expect(!state.isEmpty)
    #expect(state.lineCount == 3)
    #expect(state.cursorLine == 2)
    #expect(state.fullText == pastedText)
    #expect(state.lines[0] == "func greet(name: String) -> String {")
    #expect(state.lines[1] == "  return \"Hello, \\(name)!\"")
    #expect(state.lines[2] == "}")
  }

  @Test("✅ 非括號貼上 (無 200~ 封裝) 連續快速輸入時，換行不被視為 Enter 送出")
  func testNonBracketedFastNewlineFallback() {
    let reader = TerminalKeyReader()
    var fds: [Int32] = [0, 0]
    #expect(pipe(&fds) == 0)
    defer {
      close(fds[0])
    }

    // 模擬貼上字串 "a\nb" 一次性寫入 pipe（\r 後方緊接著 'b'）
    let burst: [UInt8] = [UInt8(ascii: "a"), 13, UInt8(ascii: "b")]
    _ = burst.withUnsafeBufferPointer { ptr in
      write(fds[1], ptr.baseAddress, ptr.count)
    }
    close(fds[1])

    let key1 = reader.readKey(from: fds[0])
    #expect(key1 == .char("a"))

    // 因為後方緊接著 'b'，此處 \r 不應是 .enter（送出），而應被降級為 .newline（換行）
    let key2 = reader.readKey(from: fds[0])
    #expect(key2 == .newline)

    let key3 = reader.readKey(from: fds[0])
    #expect(key3 == .char("b"))
  }
}
