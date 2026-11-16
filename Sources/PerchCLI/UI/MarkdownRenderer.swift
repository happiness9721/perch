import Foundation

public struct MarkdownRenderer {
  public static func render(_ markdown: String) -> String {
    let rawLines = markdown.components(separatedBy: "\n")
    var output: [String] = []
    var inCodeBlock = false

    for line in rawLines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)

      // 1. Fenced Code Block delimiters
      if trimmed.hasPrefix("```") {
        inCodeBlock.toggle()
        output.append(line)
        continue
      }

      // 2. Inside Code Block
      if inCodeBlock {
        output.append(line)
        continue
      }

      // 3. Headings
      if trimmed.hasPrefix("# ") {
        let content = String(trimmed.dropFirst(2))
        output.append("■ ".blue.bold + content.bold.blue)
        continue
      }
      if trimmed.hasPrefix("## ") {
        let content = String(trimmed.dropFirst(3))
        output.append("◆ ".blue + content.bold.blue)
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
      if let bulletIndex = line.firstIndex(where: { $0 == "-" || $0 == "*" }),
        line.index(after: bulletIndex) < line.endIndex,
        line[line.index(after: bulletIndex)] == " "
      {
        let content = String(line[line.index(bulletIndex, offsetBy: 2)...])
        output.append(
          String(repeating: " ", count: line.distance(from: line.startIndex, to: bulletIndex))
            + "• ".blue + renderInline(content))
        continue
      }

      // 7. Numbered lists
      if let dotIndex = line.firstIndex(of: "."),
        let num = Int(line[..<dotIndex]),
        line.index(after: dotIndex) < line.endIndex,
        line[line.index(after: dotIndex)] == " "
      {
        let content = String(line[line.index(dotIndex, offsetBy: 2)...])
        output.append(
          String(repeating: " ", count: line.distance(from: line.startIndex, to: dotIndex))
            + "\(num).".blue.bold + " " + renderInline(content))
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
