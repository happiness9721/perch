import Foundation
import PerchCore

/// Question 互動畫面使用者動作回傳值
public enum QuestionScreenAction: Equatable, Sendable {
  case continueRunning
  case answered(String)
  case dismiss
}

/// 負責在 REPL 中以 TUI 互動選單展示模型提供的選項給使用者挑選。
/// 採用 Perch 本專案標準無邊框子選單設計，支援：
/// - 上下鍵（↑ / ↓）：導覽選項（支援循環導航）
/// - 數字鍵（1-9）：快速選取對應選項
/// - 空白鍵（Space）：多選模式下切換勾選狀態
/// - 自行輸入選項：選項最末項提供自訂答案輸入功能
/// - Enter：確認選取的選項或送出自訂答案
/// - Esc / Ctrl+C：取消離開或退出自訂輸入模式
public final class QuestionScreenController: @unchecked Sendable {
  public let question: String
  public let options: [String]
  public let isMultiSelect: Bool
  public let isMasked: Bool
  public let allowCustomInput: Bool
  public var selectedIndex: Int
  public var checkedIndices: Set<Int>
  public let language: String?

  /// 自行輸入答案相關狀態
  public var isCustomInputMode: Bool = false
  public var customInputBuffer: String = ""
  public var cursorIndex: Int = 0

  /// 實際是否允許自行輸入（若無選項則強制為 true 進入輸入模式）
  public var effectiveAllowCustomInput: Bool {
    allowCustomInput || options.isEmpty
  }

  /// 總可選項目數（模型選項 + 最末之自行輸入選項，若不允許自行輸入則僅為模型選項數）
  public var totalOptionsCount: Int {
    effectiveAllowCustomInput ? options.count + 1 : options.count
  }

  /// 自行輸入選項之索引（若不允許自行輸入則為 nil）
  public var customOptionIndex: Int? {
    effectiveAllowCustomInput ? options.count : nil
  }

  public init(
    question: String,
    options: [String],
    isMultiSelect: Bool = false,
    isMasked: Bool = false,
    allowCustomInput: Bool = true,
    language: String? = nil
  ) {
    self.question = question
    self.options = options
    self.isMultiSelect = isMultiSelect
    self.isMasked = isMasked
    self.allowCustomInput = allowCustomInput
    self.selectedIndex = 0
    self.checkedIndices = []
    self.language = language
    if options.isEmpty {
      self.isCustomInputMode = true
    }
  }

  /// 處理按鍵輸入
  public func handleKey(_ key: TerminalKey) -> QuestionScreenAction {
    // 處於自行輸入答案狀態
    if isCustomInputMode {
      switch key {
      case .char(let ch):
        let idx = customInputBuffer.index(customInputBuffer.startIndex, offsetBy: cursorIndex)
        customInputBuffer.insert(ch, at: idx)
        cursorIndex += 1
        return .continueRunning

      case .paste(let text):
        let clean = text.replacingOccurrences(of: "\n", with: " ")
        let idx = customInputBuffer.index(customInputBuffer.startIndex, offsetBy: cursorIndex)
        customInputBuffer.insert(contentsOf: clean, at: idx)
        cursorIndex += clean.count
        return .continueRunning

      case .backspace:
        if cursorIndex > 0 {
          cursorIndex -= 1
          let idx = customInputBuffer.index(customInputBuffer.startIndex, offsetBy: cursorIndex)
          customInputBuffer.remove(at: idx)
        }
        return .continueRunning

      case .left:
        if cursorIndex > 0 {
          cursorIndex -= 1
        }
        return .continueRunning

      case .right:
        if cursorIndex < customInputBuffer.count {
          cursorIndex += 1
        }
        return .continueRunning

      case .home, .ctrlA:
        cursorIndex = 0
        return .continueRunning

      case .end, .ctrlE:
        cursorIndex = customInputBuffer.count
        return .continueRunning

      case .ctrlU:
        customInputBuffer.removeAll()
        cursorIndex = 0
        return .continueRunning

      case .ctrlW:
        var before = String(customInputBuffer.prefix(cursorIndex))
        let after = String(customInputBuffer.dropFirst(cursorIndex))
        while let last = before.last, last.isWhitespace {
          before.removeLast()
        }
        while let last = before.last, !last.isWhitespace {
          before.removeLast()
        }
        customInputBuffer = before + after
        cursorIndex = before.count
        return .continueRunning

      case .enter:
        let trimmed = customInputBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
          isCustomInputMode = false
          cursorIndex = 0
          return .continueRunning
        }
        if isMultiSelect {
          var answers: [String] = []
          for idx in checkedIndices.sorted() where idx < options.count {
            answers.append(options[idx])
          }
          answers.append(trimmed)
          return .answered(answers.joined(separator: "; "))
        } else {
          return .answered(trimmed)
        }

      case .escape, .ctrlC:
        if options.isEmpty {
          return .dismiss
        }
        isCustomInputMode = false
        cursorIndex = customInputBuffer.count
        return .continueRunning

      default:
        return .continueRunning
      }
    }

    // 一般選項選取模式
    switch key {
    case .up:
      if totalOptionsCount > 0 {
        selectedIndex = (selectedIndex - 1 + totalOptionsCount) % totalOptionsCount
      }
      return .continueRunning

    case .down:
      if totalOptionsCount > 0 {
        selectedIndex = (selectedIndex + 1) % totalOptionsCount
      }
      return .continueRunning

    case .char(let ch):
      if let digit = Int(String(ch)), digit >= 1, digit <= totalOptionsCount {
        let index = digit - 1
        selectedIndex = index
        if let customIdx = customOptionIndex, index == customIdx {
          isCustomInputMode = true
          cursorIndex = customInputBuffer.count
          return .continueRunning
        } else if isMultiSelect {
          if checkedIndices.contains(index) {
            checkedIndices.remove(index)
          } else {
            checkedIndices.insert(index)
          }
          return .continueRunning
        } else {
          return .answered(options[index])
        }
      } else if ch == " " && isMultiSelect {
        if let customIdx = customOptionIndex, selectedIndex == customIdx {
          isCustomInputMode = true
          cursorIndex = customInputBuffer.count
          return .continueRunning
        } else {
          if checkedIndices.contains(selectedIndex) {
            checkedIndices.remove(selectedIndex)
          } else {
            checkedIndices.insert(selectedIndex)
          }
          return .continueRunning
        }
      }
      return .continueRunning

    case .enter:
      if let customIdx = customOptionIndex, selectedIndex == customIdx {
        isCustomInputMode = true
        cursorIndex = customInputBuffer.count
        return .continueRunning
      } else if isMultiSelect {
        if checkedIndices.isEmpty {
          guard selectedIndex < options.count else { return .dismiss }
          return .answered(options[selectedIndex])
        } else {
          let selected = options.enumerated()
            .filter { checkedIndices.contains($0.offset) }
            .map { $0.element }
            .joined(separator: "; ")
          return .answered(selected)
        }
      } else {
        guard selectedIndex < options.count else { return .dismiss }
        return .answered(options[selectedIndex])
      }

    case .escape, .ctrlC, .ctrlD:
      return .dismiss

    default:
      return .continueRunning
    }
  }

  /// 渲染整個 Question 選擇介面字串（本專案標準無邊框子選單樣式）
  public func render(cols: Int = 80) -> String {
    renderWithCursor(cols: cols).rendered
  }

  /// 渲染整個 Question 選擇介面字串，並在自訂輸入模式下回傳終端機游標之精確所在 (row, col)
  public func renderWithCursor(cols: Int = 80)
    -> (rendered: String, cursorPosition: (row: Int, col: Int)?)
  {
    var finalRows: [String] = []
    let maxCols = max(20, cols - 1)
    var cursorPosition: (row: Int, col: Int)? = nil

    // 1. 標題列（滿寬分隔線風格）
    let titlePrefix = LocalizedString.localized(
      "question.title", language: language)
    let dashWidth = max(1, Character("─").displayWidth)
    let fillDashes = max(3, (maxCols - titlePrefix.visibleDisplayWidth) / dashWidth)
    let titleLine = titlePrefix + String(repeating: "─", count: fillDashes)
    finalRows.append(
      contentsOf: PromptRenderState.splitIntoTerminalRows(titleLine.bold.blue, maxCols: maxCols))

    // 2. 問題文字（縮排呈現）
    let questionLines = question.components(separatedBy: "\n")
    for ql in questionLines {
      let trimmed = ql.trimmingCharacters(in: .whitespaces)
      if !trimmed.isEmpty {
        finalRows.append(
          contentsOf: PromptRenderState.splitIntoTerminalRows("  " + trimmed.bold, maxCols: maxCols)
        )
      }
    }
    finalRows.append("")

    // 3. 模型提供的選項清單
    for (idx, opt) in options.enumerated() {
      let isSelected = (idx == selectedIndex)
      let prefix = isSelected ? "❯ ".blue.bold : "  "

      let checkPrefix: String
      if isMultiSelect {
        let isChecked = checkedIndices.contains(idx)
        checkPrefix = isChecked ? "[✔] ".green : "[ ] ".dim
      } else {
        checkPrefix = ""
      }

      let numPrefix = "\(idx + 1). "
      let optText: String
      if isSelected {
        optText = "\(prefix)\(checkPrefix)\(numPrefix)\(opt.bold.blue)"
      } else {
        optText = "\(prefix)\(checkPrefix)\(numPrefix)\(opt)"
      }
      finalRows.append(
        contentsOf: PromptRenderState.splitIntoTerminalRows(optText, maxCols: maxCols))
    }

    // 4. 自行輸入答案選項（固定置於最末項，若允許）
    if effectiveAllowCustomInput {
      let isCustomSelected = (selectedIndex == customOptionIndex)
      let customPrefix = isCustomSelected ? "❯ ".blue.bold : "  "
      let customNum = "\(options.count + 1). "

      if isCustomInputMode {
        let prefixStyled: String
        let prefixPlainWidth: Int
        if options.isEmpty {
          prefixStyled = "❯ ".blue.bold
          prefixPlainWidth = "❯ ".visibleDisplayWidth
        } else {
          let label = LocalizedString.localized(
            "question.customAnswerPrefix", language: language)
          prefixStyled = "\(customPrefix)\(customNum)\(label.bold.blue)"
          prefixPlainWidth = "\(customPrefix)\(customNum)\(label)".visibleDisplayWidth
        }

        let displayBuffer =
          isMasked ? String(repeating: "•", count: customInputBuffer.count) : customInputBuffer
        let inputLine = "\(prefixStyled)\(displayBuffer)"

        let startRow = finalRows.count
        let textBeforeCursor = String(displayBuffer.prefix(cursorIndex))
        let totalVisualOffset = prefixPlainWidth + textBeforeCursor.visibleDisplayWidth

        let wrapped = PromptRenderState.splitIntoTerminalRows(inputLine, maxCols: maxCols)

        // 計算游標落在第幾個 wrapped sub-row 與對應 column
        var remainingOffset = totalVisualOffset
        var targetSubRow = 0
        var targetCol = 1
        for (subIdx, chunk) in wrapped.enumerated() {
          let chunkWidth = chunk.visibleDisplayWidth
          if subIdx == wrapped.count - 1 || remainingOffset < chunkWidth {
            targetSubRow = subIdx
            targetCol = 1 + remainingOffset
            break
          }
          remainingOffset -= chunkWidth
        }

        cursorPosition = (row: startRow + targetSubRow, col: targetCol)
        finalRows.append(contentsOf: wrapped)
      } else {
        let customLabel =
          customInputBuffer.isEmpty
          ? LocalizedString.localized("question.typeCustomEmpty", language: language)
          : LocalizedString.format(
            "question.customAnswerFilled", language: language, customInputBuffer)
        let lineText: String
        if isCustomSelected {
          lineText = "\(customPrefix)\(customNum)\(customLabel.bold.blue)"
        } else {
          lineText = "\(customPrefix)\(customNum)\(customLabel.dim)"
        }
        finalRows.append(
          contentsOf: PromptRenderState.splitIntoTerminalRows(lineText, maxCols: maxCols))
      }
    }

    finalRows.append("")

    // 5. 底部操作快捷列提示
    let legend: String
    if isCustomInputMode {
      legend = LocalizedString.localized("question.legend.customInput", language: language)
    } else if isMultiSelect {
      legend = LocalizedString.format(
        "question.legend.multiSelect", language: language, min(9, totalOptionsCount))
    } else {
      legend = LocalizedString.format(
        "question.legend.singleSelect", language: language, min(9, totalOptionsCount))
    }
    finalRows.append(
      contentsOf: PromptRenderState.splitIntoTerminalRows(legend.dim, maxCols: maxCols))

    return (rendered: finalRows.joined(separator: "\n"), cursorPosition: cursorPosition)
  }
}
