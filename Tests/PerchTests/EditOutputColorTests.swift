import Foundation
import PerchCLI
import Testing

@Suite("EditTool 輸出色彩渲染測試 (EditOutputColorTests)", .serialized)
struct EditOutputColorTests {

  @Test("✅ edit 輸出遇到 +/- 開頭行正確上紅色與綠色")
  func testEditOutputColoring() {
    TerminalColor.forceColor = true
    defer { TerminalColor.forceColor = nil }

    let rawOutput = """
      Successfully replaced 1 occurrence(s) in 'file.swift'.
      --- a/file.swift
      +++ b/file.swift
        10 │ let x = 1
      - 11 │ let y = 2
      + 11 │ let y = 3
        12 │ let z = 4
      """

    let formatted = PerchTheme.formatEditOutput(rawOutput)
    let lines = formatted.components(separatedBy: "\n")

    // 第 0 行：摘要說明，不應著色
    #expect(lines[0] == "Successfully replaced 1 occurrence(s) in 'file.swift'.")
    #expect(!lines[0].contains("\u{001B}[31m"))
    #expect(!lines[0].contains("\u{001B}[32m"))

    // 第 1 行：--- 開頭，整行上紅色
    #expect(lines[1] == "\u{001B}[31m--- a/file.swift\u{001B}[0m")

    // 第 2 行：+++ 開頭，整行上綠色
    #expect(lines[2] == "\u{001B}[32m+++ b/file.swift\u{001B}[0m")

    // 第 3 行：上下文行，不應著色
    #expect(lines[3] == "  10 │ let x = 1")
    #expect(!lines[3].contains("\u{001B}[31m"))
    #expect(!lines[3].contains("\u{001B}[32m"))

    // 第 4 行：- 開頭刪除行，整行上紅色
    #expect(lines[4] == "\u{001B}[31m- 11 │ let y = 2\u{001B}[0m")

    // 第 5 行：+ 開頭新增行，整行上綠色
    #expect(lines[5] == "\u{001B}[32m+ 11 │ let y = 3\u{001B}[0m")

    // 第 6 行：上下文行，不應著色
    #expect(lines[6] == "  12 │ let z = 4")
    #expect(!lines[6].contains("\u{001B}[31m"))
    #expect(!lines[6].contains("\u{001B}[32m"))
  }

  @Test("✅ 縮排或帶前導空格的 +/- 行亦正確著色")
  func testEditOutputColoringWithLeadingWhitespace() {
    TerminalColor.forceColor = true
    defer { TerminalColor.forceColor = nil }

    let rawOutput = """
        - indented deletion
        + indented addition
        15 │ normal line
      """

    let formatted = PerchTheme.formatEditOutput(rawOutput)
    let lines = formatted.components(separatedBy: "\n")

    #expect(lines[0] == "\u{001B}[31m  - indented deletion\u{001B}[0m")
    #expect(lines[1] == "\u{001B}[32m  + indented addition\u{001B}[0m")
    #expect(lines[2] == "  15 │ normal line")
  }
}
