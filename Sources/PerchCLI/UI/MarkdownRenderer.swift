import Foundation

public struct MarkdownRenderer {
  public static func render(_ markdown: String) -> String {
    let rawLines = markdown.components(separatedBy: "\n")
    var output: [String] = []
    var inCodeBlock = false
    var codeBlockLang = ""

    for line in rawLines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)

      // 1. Fenced Code Block delimiters
      if trimmed.hasPrefix("```") {
        if inCodeBlock {
          inCodeBlock = false
          output.append("  └──────────────────────────────────────────────".gray)
        } else {
          inCodeBlock = true
          codeBlockLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
          let title = codeBlockLang.isEmpty ? "code" : codeBlockLang
          output.append("  ┌── [\(title)] ────────────────────────────────".gray)
        }
        continue
      }

      // 2. Inside Code Block
      if inCodeBlock {
        output.append("  │ ".gray + line.dim)
        continue
      }

      // 3. Headings
      if trimmed.hasPrefix("# ") {
        let content = String(trimmed.dropFirst(2))
        output.append("\n" + "■ ".cyan.bold + content.bold.cyan)
        continue
      }
      if trimmed.hasPrefix("## ") {
        let content = String(trimmed.dropFirst(3))
        output.append("\n" + "◆ ".cyan + content.bold.cyan)
        continue
      }
      if trimmed.hasPrefix("### ") {
        let content = String(trimmed.dropFirst(4))
        output.append("▸ ".yellow + content.bold.white)
        continue
      }
      if trimmed.hasPrefix("#### ") {
        let content = String(trimmed.dropFirst(5))
        output.append("• ".yellow + content.bold)
        continue
      }

      // 4. Blockquotes
      if trimmed.hasPrefix("> ") {
        let content = String(trimmed.dropFirst(2))
        output.append("  │ ".gray + renderInline(content).dim)
        continue
      }

      // 5. Horizontal rule
      if trimmed == "---" || trimmed == "***" || trimmed == "___" {
        output.append("  ──────────────────────────────────────────────".gray)
        continue
      }

      // 6. Bullet lists
      if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
        let content = String(trimmed.dropFirst(2))
        output.append("  • ".cyan + renderInline(content))
        continue
      }

      // 7. Numbered lists
      if let dotIndex = trimmed.firstIndex(of: "."),
        let num = Int(trimmed[..<dotIndex]),
        trimmed.index(after: dotIndex) < trimmed.endIndex,
        trimmed[trimmed.index(after: dotIndex)] == " "
      {
        let content = String(trimmed[trimmed.index(dotIndex, offsetBy: 2)...])
        output.append("  \(num).".cyan.bold + " " + renderInline(content))
        continue
      }

      // 8. General line with inline formatting
      output.append(renderInline(line))
    }

    return output.joined(separator: "\n")
  }

  // MARK: - Inline Formatting (Bold, Code, Links)

  private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`([^`]+)`"#)
  private static let boldRegex = try? NSRegularExpression(pattern: #"\*\*([^*]+)\*\*"#)

  public static func renderInline(_ text: String) -> String {
    guard text.contains("`") || text.contains("**") else {
      return text
    }
    var result = text

    // Inline code: `code` -> yellow
    if result.contains("`"), let regex = inlineCodeRegex {
      let range = NSRange(result.startIndex..., in: result)
      result = regex.stringByReplacingMatches(
        in: result, range: range, withTemplate: "\u{001B}[33m$1\u{001B}[0m")
    }

    // Bold: **text** -> bold
    if result.contains("**"), let regex = boldRegex {
      let range = NSRange(result.startIndex..., in: result)
      result = regex.stringByReplacingMatches(
        in: result, range: range, withTemplate: "\u{001B}[1m$1\u{001B}[0m")
    }

    return result
  }
}
