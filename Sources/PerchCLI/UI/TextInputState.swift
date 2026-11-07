import Foundation

/// Manages multi-line text input state, including cursor position and text modifications.
public struct TextInputState: Sendable, Equatable {
  public private(set) var lines: [String]
  public private(set) var cursorLine: Int
  public private(set) var cursorCol: Int

  public init() {
    self.lines = [""]
    self.cursorLine = 0
    self.cursorCol = 0
  }

  public var lineCount: Int {
    lines.count
  }

  public var currentLine: String {
    guard cursorLine >= 0, cursorLine < lines.count else { return "" }
    return lines[cursorLine]
  }

  public var fullText: String {
    lines.joined(separator: "\n")
  }

  public var isEmpty: Bool {
    lines.count == 1 && lines[0].isEmpty
  }

  public mutating func insertCharacter(_ char: Character) {
    if char == "\n" || char == "\r" {
      insertNewline()
      return
    }
    var line = currentLine
    let index =
      line.index(line.startIndex, offsetBy: cursorCol, limitedBy: line.endIndex) ?? line.endIndex
    line.insert(char, at: index)
    lines[cursorLine] = line
    cursorCol += 1
  }

  public mutating func insertText(_ text: String) {
    let normalized =
      text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let parts = normalized.components(separatedBy: "\n")
    if parts.count == 1 {
      var line = currentLine
      let index =
        line.index(line.startIndex, offsetBy: cursorCol, limitedBy: line.endIndex) ?? line.endIndex
      line.insert(contentsOf: normalized, at: index)
      lines[cursorLine] = line
      cursorCol += normalized.count
    } else {
      let current = currentLine
      let index =
        current.index(current.startIndex, offsetBy: cursorCol, limitedBy: current.endIndex)
        ?? current.endIndex
      let prefix = String(current[..<index])
      let suffix = String(current[index...])

      var newLines: [String] = []
      newLines.append(prefix + parts[0])
      for i in 1..<(parts.count - 1) {
        newLines.append(parts[i])
      }
      let lastPart = parts.last ?? ""
      newLines.append(lastPart + suffix)

      lines.remove(at: cursorLine)
      lines.insert(contentsOf: newLines, at: cursorLine)
      cursorLine += parts.count - 1
      cursorCol = lastPart.count
    }
  }

  public mutating func insertNewline() {
    let current = currentLine
    let index =
      current.index(current.startIndex, offsetBy: cursorCol, limitedBy: current.endIndex)
      ?? current.endIndex
    let prefix = String(current[..<index])
    let suffix = String(current[index...])

    lines[cursorLine] = prefix
    cursorLine += 1
    lines.insert(suffix, at: cursorLine)
    cursorCol = 0
  }

  public mutating func deleteBackward() {
    if cursorCol > 0 {
      var line = currentLine
      let index = line.index(line.startIndex, offsetBy: cursorCol - 1)
      line.remove(at: index)
      lines[cursorLine] = line
      cursorCol -= 1
    } else if cursorLine > 0 {
      let current = currentLine
      let prev = lines[cursorLine - 1]
      let newCol = prev.count
      lines[cursorLine - 1] = prev + current
      lines.remove(at: cursorLine)
      cursorLine -= 1
      cursorCol = newCol
    }
  }

  public mutating func deleteForward() {
    let current = currentLine
    if cursorCol < current.count {
      var line = current
      let index = line.index(line.startIndex, offsetBy: cursorCol)
      line.remove(at: index)
      lines[cursorLine] = line
    } else if cursorLine < lines.count - 1 {
      let next = lines[cursorLine + 1]
      lines[cursorLine] = current + next
      lines.remove(at: cursorLine + 1)
    }
  }

  /// Ctrl+W：刪除游標前一個單字（連續非空白字元與其前方緊鄰的空白）。
  /// 若游標在行首且無上一行，則不做任何事。
  public mutating func deleteWordBackward() {
    guard cursorLine >= 0, cursorLine < lines.count else { return }

    var line = currentLine
    var col = cursorCol

    // 先跳過游標前方的空白
    while col > 0, line[line.index(line.startIndex, offsetBy: col - 1)].isWhitespace {
      col -= 1
    }

    // 再跳過連續的非空白字元（單字）
    while col > 0, !line[line.index(line.startIndex, offsetBy: col - 1)].isWhitespace {
      col -= 1
    }

    guard col < cursorCol else { return }

    let startIndex = line.index(line.startIndex, offsetBy: col)
    let endIndex = line.index(line.startIndex, offsetBy: cursorCol)
    line.removeSubrange(startIndex..<endIndex)
    lines[cursorLine] = line
    cursorCol = col
  }

  public mutating func moveCursorLeft() {
    if cursorCol > 0 {
      cursorCol -= 1
    } else if cursorLine > 0 {
      cursorLine -= 1
      cursorCol = lines[cursorLine].count
    }
  }

  public mutating func moveCursorRight() {
    if cursorCol < currentLine.count {
      cursorCol += 1
    } else if cursorLine < lines.count - 1 {
      cursorLine += 1
      cursorCol = 0
    }
  }

  public mutating func moveCursorUp() {
    if cursorLine > 0 {
      cursorLine -= 1
      cursorCol = min(cursorCol, lines[cursorLine].count)
    }
  }

  public mutating func moveCursorDown() {
    if cursorLine < lines.count - 1 {
      cursorLine += 1
      cursorCol = min(cursorCol, lines[cursorLine].count)
    }
  }

  public mutating func moveCursorHome() {
    cursorCol = 0
  }

  public mutating func moveCursorEnd() {
    cursorCol = currentLine.count
  }

  public mutating func deleteCurrentLine() {
    if lines.count > 1 && lines[cursorLine].isEmpty {
      lines.remove(at: cursorLine)
      if cursorLine >= lines.count {
        cursorLine = lines.count - 1
      }
      cursorCol = lines[cursorLine].count
    } else {
      lines[cursorLine] = ""
      cursorCol = 0
    }
  }

  public mutating func setLine(_ text: String) {
    let normalized =
      text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let parts = normalized.components(separatedBy: "\n")
    self.lines = parts.isEmpty ? [""] : parts
    self.cursorLine = lines.count - 1
    self.cursorCol = lines.last?.count ?? 0
  }

  /// 替換目前游標所在行的內容（用於自動補完等需要局部替換的情境）
  /// - Parameters:
  ///   - text: 新的行內容
  ///   - cursorOffset: 替換後游標位置（相對於行首的字元偏移，若為 nil 則置於行尾）
  public mutating func replaceCurrentLine(_ text: String, cursorOffset: Int? = nil) {
    guard cursorLine >= 0, cursorLine < lines.count else { return }
    lines[cursorLine] = text
    cursorCol = cursorOffset ?? text.count
  }

  public mutating func clear() {
    lines = [""]
    cursorLine = 0
    cursorCol = 0
  }
}
