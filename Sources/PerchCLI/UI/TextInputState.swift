import Foundation

/// 文字緩衝區的邏輯編輯狀態。
///
/// 衍生自 `lines` 與游標位置；保持顯式狀態，使呼叫端可直接模式匹配緩衝區結構，無須手動檢查列數。
public enum TextBufferState: Sendable, Equatable {
  /// 緩衝區為空 (`[""]`) 且游標位於 (0, 0)。
  case empty
  /// 恰好一行非空內容；游標位於該行上任一位置。
  case singleLine
  /// 兩行或以上之內容；游標位於緩衝區內任一位置。
  case multiLine
}

/// 文字緩衝區內經過驗證的游標位置。
///
/// 保證 `line` 介於 `0..<lines.count`，且 `col` 介於 `0...lines[line].count`。
public struct CursorPosition: Sendable, Equatable {
  public let line: Int
  public let col: Int

  fileprivate init(line: Int, col: Int) {
    self.line = line
    self.col = col
  }
}

/// 管理多行文字輸入狀態，包含游標位置與文字變更。
///
/// 所有游標變更均經過邊界重新驗證，使緩衝區之隱式狀態顯式化，防止非法游標狀態發生。
public struct TextInputState: Sendable, Equatable {
  public private(set) var lines: [String]
  public private(set) var cursor: CursorPosition

  public init() {
    self.lines = [""]
    self.cursor = CursorPosition(line: 0, col: 0)
  }

  public var lineCount: Int {
    lines.count
  }

  public var cursorLine: Int {
    cursor.line
  }

  public var cursorCol: Int {
    cursor.col
  }

  public var currentLine: String {
    guard cursor.line >= 0, cursor.line < lines.count else { return "" }
    return lines[cursor.line]
  }

  public var fullText: String {
    lines.joined(separator: "\n")
  }

  public var isEmpty: Bool {
    lines.count == 1 && lines[0].isEmpty
  }

  /// 衍生之緩衝區邏輯狀態。
  public var bufferState: TextBufferState {
    if lines.count == 1, lines[0].isEmpty {
      return .empty
    }
    if lines.count == 1 {
      return .singleLine
    }
    return .multiLine
  }

  /// 回傳經邊界驗證之游標位置，若超出邊界則回傳 `nil`。
  private func validatedCursor(line: Int, col: Int) -> CursorPosition? {
    guard line >= 0, line < lines.count else { return nil }
    let maxCol = lines[line].count
    guard col >= 0, col <= maxCol else { return nil }
    return CursorPosition(line: line, col: col)
  }

  /// 將游標移動至指定行與欄位（自動將欄位限制在該行字元數內）。
  /// 若目標行超出邊界則回傳 `false`。
  @discardableResult
  private mutating func moveCursor(to line: Int, preferredCol: Int? = nil) -> Bool {
    guard line >= 0, line < lines.count else { return false }
    let maxCol = lines[line].count
    let col: Int
    if let preferredCol {
      col = min(preferredCol, maxCol)
    } else {
      col = min(self.cursor.col, maxCol)
    }
    self.cursor = CursorPosition(line: line, col: col)
    return true
  }

  public mutating func insertCharacter(_ char: Character) {
    if char == "\n" || char == "\r" {
      insertNewline()
      return
    }
    var line = currentLine
    let index =
      line.index(line.startIndex, offsetBy: cursor.col, limitedBy: line.endIndex) ?? line.endIndex
    line.insert(char, at: index)
    lines[cursor.line] = line
    cursor = CursorPosition(line: cursor.line, col: cursor.col + 1)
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
        line.index(line.startIndex, offsetBy: cursor.col, limitedBy: line.endIndex)
        ?? line.endIndex
      line.insert(contentsOf: normalized, at: index)
      lines[cursor.line] = line
      cursor = CursorPosition(line: cursor.line, col: cursor.col + normalized.count)
    } else {
      let current = currentLine
      let index =
        current.index(current.startIndex, offsetBy: cursor.col, limitedBy: current.endIndex)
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

      lines.remove(at: cursor.line)
      lines.insert(contentsOf: newLines, at: cursor.line)
      let newLine = cursor.line + parts.count - 1
      cursor = CursorPosition(line: newLine, col: lastPart.count)
    }
  }

  public mutating func insertNewline() {
    let current = currentLine
    let index =
      current.index(current.startIndex, offsetBy: cursor.col, limitedBy: current.endIndex)
      ?? current.endIndex
    let prefix = String(current[..<index])
    let suffix = String(current[index...])

    lines[cursor.line] = prefix
    let newLine = cursor.line + 1
    lines.insert(suffix, at: newLine)
    cursor = CursorPosition(line: newLine, col: 0)
  }

  public mutating func deleteBackward() {
    if cursor.col > 0 {
      var line = currentLine
      let index = line.index(line.startIndex, offsetBy: cursor.col - 1)
      line.remove(at: index)
      lines[cursor.line] = line
      cursor = CursorPosition(line: cursor.line, col: cursor.col - 1)
    } else if cursor.line > 0 {
      let current = currentLine
      let prev = lines[cursor.line - 1]
      let newCol = prev.count
      lines[cursor.line - 1] = prev + current
      lines.remove(at: cursor.line)
      cursor = CursorPosition(line: cursor.line - 1, col: newCol)
    }
  }

  public mutating func deleteForward() {
    let current = currentLine
    if cursor.col < current.count {
      var line = current
      let index = line.index(line.startIndex, offsetBy: cursor.col)
      line.remove(at: index)
      lines[cursor.line] = line
    } else if cursor.line < lines.count - 1 {
      let next = lines[cursor.line + 1]
      lines[cursor.line] = current + next
      lines.remove(at: cursor.line + 1)
    }
  }

  /// Ctrl+W：刪除游標前一個單字（連續非空白字元與其前方緊鄰的空白）。
  /// 若游標在行首且無上一行，則不做任何事。
  public mutating func deleteWordBackward() {
    guard cursor.line >= 0, cursor.line < lines.count else { return }

    var line = currentLine
    var col = cursor.col

    // 先跳過游標前方的空白
    while col > 0, line[line.index(line.startIndex, offsetBy: col - 1)].isWhitespace {
      col -= 1
    }

    // 再跳過連續的非空白字元（單字）
    while col > 0, !line[line.index(line.startIndex, offsetBy: col - 1)].isWhitespace {
      col -= 1
    }

    guard col < cursor.col else { return }

    let startIndex = line.index(line.startIndex, offsetBy: col)
    let endIndex = line.index(line.startIndex, offsetBy: cursor.col)
    line.removeSubrange(startIndex..<endIndex)
    lines[cursor.line] = line
    cursor = CursorPosition(line: cursor.line, col: col)
  }

  public mutating func moveCursorLeft() {
    if cursor.col > 0 {
      cursor = CursorPosition(line: cursor.line, col: cursor.col - 1)
    } else if cursor.line > 0 {
      let prevLine = cursor.line - 1
      cursor = CursorPosition(line: prevLine, col: lines[prevLine].count)
    }
  }

  public mutating func moveCursorRight() {
    if cursor.col < currentLine.count {
      cursor = CursorPosition(line: cursor.line, col: cursor.col + 1)
    } else if cursor.line < lines.count - 1 {
      let nextLine = cursor.line + 1
      cursor = CursorPosition(line: nextLine, col: 0)
    }
  }

  public mutating func moveCursorUp() {
    if cursor.line > 0 {
      let prevLine = cursor.line - 1
      cursor = CursorPosition(line: prevLine, col: min(cursor.col, lines[prevLine].count))
    }
  }

  public mutating func moveCursorDown() {
    if cursor.line < lines.count - 1 {
      let nextLine = cursor.line + 1
      cursor = CursorPosition(line: nextLine, col: min(cursor.col, lines[nextLine].count))
    }
  }

  public mutating func moveCursorHome() {
    cursor = CursorPosition(line: cursor.line, col: 0)
  }

  public mutating func moveCursorEnd() {
    cursor = CursorPosition(line: cursor.line, col: currentLine.count)
  }

  public mutating func deleteCurrentLine() {
    if lines.count > 1 && lines[cursor.line].isEmpty {
      lines.remove(at: cursor.line)
      if cursor.line >= lines.count {
        cursor = CursorPosition(line: lines.count - 1, col: lines.last?.count ?? 0)
      } else {
        cursor = CursorPosition(line: cursor.line, col: lines[cursor.line].count)
      }
    } else {
      lines[cursor.line] = ""
      cursor = CursorPosition(line: cursor.line, col: 0)
    }
  }

  public mutating func setLine(_ text: String) {
    let normalized =
      text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let parts = normalized.components(separatedBy: "\n")
    self.lines = parts.isEmpty ? [""] : parts
    let lastLine = lines.count - 1
    cursor = CursorPosition(line: lastLine, col: lines.last?.count ?? 0)
  }

  /// 替換目前游標所在行的內容（用於自動補完等需要局部替換的情境）
  /// - Parameters:
  ///   - text: 新的行內容
  ///   - cursorOffset: 替換後游標位置（相對於行首的字元偏移，若為 nil 則置於行尾）
  public mutating func replaceCurrentLine(_ text: String, cursorOffset: Int? = nil) {
    guard cursor.line >= 0, cursor.line < lines.count else { return }
    lines[cursor.line] = text
    if let cursorOffset {
      cursor = CursorPosition(line: cursor.line, col: min(cursorOffset, text.count))
    } else {
      cursor = CursorPosition(line: cursor.line, col: text.count)
    }
  }

  public mutating func clear() {
    lines = [""]
    cursor = CursorPosition(line: 0, col: 0)
  }
}
