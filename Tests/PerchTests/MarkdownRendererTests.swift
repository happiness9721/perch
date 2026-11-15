import Foundation
import PerchCLI
import Testing

@Suite("Markdown 語法高亮與色彩渲染測試 (MarkdownRenderer)", .serialized)
struct MarkdownRendererTests {

  @Test("✅ 標題語法 (Headings) 渲染粗體與前綴符號")
  func testHeadings() {
    TerminalColor.forceColor = false
    defer { TerminalColor.forceColor = nil }
    let md = """
      # Heading 1
      ## Heading 2
      ### Heading 3
      """
    let rendered = MarkdownRenderer.render(md)
    #expect(rendered.contains("■ Heading 1"))
    #expect(rendered.contains("◆ Heading 2"))
    #expect(rendered.contains("▸ Heading 3"))
  }

  @Test("✅ 圍欄程式碼區塊 (Fenced Code Block) 取消格式化，直接顯示原始 raw 文字")
  func testFencedCodeBlock() {
    TerminalColor.forceColor = false
    defer { TerminalColor.forceColor = nil }
    let md = """
      ```swift
      let greeting = "Hello"
      ```
      """
    let rendered = MarkdownRenderer.render(md)
    #expect(!rendered.contains("[swift]"))
    #expect(rendered.contains("```swift"))
    #expect(rendered.contains("let greeting = \"Hello\""))
    #expect(!rendered.contains("  let greeting = \"Hello\""))
    #expect(!rendered.contains("┌──"))
    #expect(!rendered.contains("└──"))
    #expect(!rendered.contains("│"))
  }

  @Test("✅ 未指定語言的圍欄程式碼區塊不顯示 [code] 標籤，直接顯示原始 raw 文字")
  func testFencedCodeBlockDefaultLanguage() {
    TerminalColor.forceColor = false
    defer { TerminalColor.forceColor = nil }
    let md = """
      ```
      echo "No language"
      ```
      """
    let rendered = MarkdownRenderer.render(md)
    #expect(!rendered.contains("[code]"))
    #expect(rendered.contains("```"))
    #expect(rendered.contains("echo \"No language\""))
    #expect(!rendered.contains("  echo \"No language\""))
  }

  @Test("✅ 圍欄程式碼區塊內部保留 raw 原始文字，不進行標題或行內語法格式化")
  func testCodeBlockContentNotFormatted() {
    TerminalColor.forceColor = true
    defer { TerminalColor.forceColor = nil }
    let md = """
      ```python
      # comment
      - 1
      **bold**
      ```
      """
    let rendered = MarkdownRenderer.render(md)
    #expect(rendered.contains("# comment"))
    #expect(!rendered.contains("■"))
    #expect(rendered.contains("- 1"))
    #expect(!rendered.contains("•"))
    #expect(rendered.contains("**bold**"))
    #expect(!rendered.contains("\u{001B}[1m"))
  }

  @Test("✅ 行內程式碼 (Inline Code) 語法渲染色彩標記")
  func testInlineCode() {
    TerminalColor.forceColor = true
    defer { TerminalColor.forceColor = nil }
    let text = "Use `view_file` to inspect files."
    let rendered = MarkdownRenderer.renderInline(text)
    #expect(rendered.contains("\u{001B}[33mview_file\u{001B}[0m"))
  }

  @Test("✅ 清單符號 (Bullet and Numbered Lists) 渲染色彩")
  func testLists() {
    let md = """
      - First item
      * Second item
      1. Numbered item
      """
    let rendered = MarkdownRenderer.render(md)
    #expect(rendered.contains("• First item"))
    #expect(rendered.contains("• Second item"))
    #expect(rendered.contains("1. Numbered item"))
  }

  @Test("✅ 引用區塊 (Blockquotes) 渲染垂直邊條")
  func testBlockquotes() {
    let md = "> This is important notice."
    let rendered = MarkdownRenderer.render(md)
    #expect(rendered.contains("│ This is important notice."))
  }
}
