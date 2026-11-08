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
  public var selectedIndex: Int
  public var checkedIndices: Set<Int>
  public let language: String?

  /// 自行輸入答案相關狀態
  public var isCustomInputMode: Bool = false
  public var customInputBuffer: String = ""
  public var cursorIndex: Int = 0

  /// 總可選項目數（模型選項 + 最末之自行輸入選項）
  public var totalOptionsCount: Int {
    options.count + 1
  }

  /// 自行輸入選項之索引
  public var customOptionIndex: Int {
    options.count
  }

  public init(
    question: String,
    options: [String],
    isMultiSelect: Bool = false,
    language: String? = nil
  ) {
    self.question = question
    self.options = options
    self.isMultiSelect = isMultiSelect
    self.selectedIndex = 0
    self.checkedIndices = []
    self.language = language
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
        if index == customOptionIndex {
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
        if selectedIndex == customOptionIndex {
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
      if selectedIndex == customOptionIndex {
        isCustomInputMode = true
        cursorIndex = customInputBuffer.count
        return .continueRunning
      } else if isMultiSelect {
        if checkedIndices.isEmpty {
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
    let isEn = language?.lowercased().hasPrefix("en") == true
    var finalRows: [String] = []
    let maxCols = max(20, cols - 1)
    var cursorPosition: (row: Int, col: Int)? = nil

    // 1. 標題列（滿寬分隔線風格）
    let titlePrefix =
      isEn
      ? "─── ❓ Clarification Question "
      : "─── ❓ 需求釐清問題 "
    let dashWidth = max(1, Character("─").displayWidth)
    let fillDashes = max(3, (maxCols - titlePrefix.visibleDisplayWidth) / dashWidth)
    let titleLine = titlePrefix + String(repeating: "─", count: fillDashes)
    finalRows.append(
      contentsOf: PromptRenderState.splitIntoTerminalRows(titleLine.bold.cyan, maxCols: maxCols))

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
      let prefix = isSelected ? "❯ ".cyan.bold : "  "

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
        optText = "\(prefix)\(checkPrefix)\(numPrefix)\(opt.bold.cyan)"
      } else {
        optText = "\(prefix)\(checkPrefix)\(numPrefix)\(opt)"
      }
      finalRows.append(
        contentsOf: PromptRenderState.splitIntoTerminalRows(optText, maxCols: maxCols))
    }

    // 4. 自行輸入答案選項（固定置於最末項）
    let isCustomSelected = (selectedIndex == customOptionIndex)
    let customPrefix = isCustomSelected ? "❯ ".cyan.bold : "  "
    let customNum = "\(options.count + 1). "

    if isCustomInputMode {
      let label = isEn ? "Custom answer: " : "自行輸入答案: "
      let prefixStyled = "\(customPrefix)\(customNum)\(label.bold.cyan)"
      let inputLine = "\(prefixStyled)\(customInputBuffer)"

      let startRow = finalRows.count
      let prefixPlainWidth = "\(customPrefix)\(customNum)\(label)".visibleDisplayWidth
      let textBeforeCursor = String(customInputBuffer.prefix(cursorIndex))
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
        isEn
        ? (customInputBuffer.isEmpty
          ? "Type a custom answer... (Press Enter to type)"
          : "Custom answer: \"\(customInputBuffer)\"")
        : (customInputBuffer.isEmpty
          ? "自行輸入其他答案... (按 Enter 開始輸入)"
          : "自訂答案:「\(customInputBuffer)」")
      let lineText: String
      if isCustomSelected {
        lineText = "\(customPrefix)\(customNum)\(customLabel.bold.cyan)"
      } else {
        lineText = "\(customPrefix)\(customNum)\(customLabel.dim)"
      }
      finalRows.append(
        contentsOf: PromptRenderState.splitIntoTerminalRows(lineText, maxCols: maxCols))
    }

    finalRows.append("")

    // 5. 底部操作快捷列提示
    let legend: String
    if isCustomInputMode {
      legend =
        isEn
        ? "  [Enter] Submit answer  [Esc] Back to options"
        : "  [Enter] 送出答案  [Esc] 返回選項列表"
    } else if isMultiSelect {
      legend =
        isEn
        ? "  [↑/↓] Select  [Space] Toggle  [1-\(min(9, totalOptionsCount))] Pick  [Enter] Confirm  [Esc] Cancel"
        : "  [↑/↓] 選擇  [空白] 勾選  [1-\(min(9, totalOptionsCount))] 快速選取  [Enter] 確認  [Esc] 取消"
    } else {
      legend =
        isEn
        ? "  [↑/↓] Select  [1-\(min(9, totalOptionsCount))] Pick  [Enter] Confirm  [Esc] Cancel"
        : "  [↑/↓] 選擇  [1-\(min(9, totalOptionsCount))] 快速選取  [Enter] 確認  [Esc] 取消"
    }
    finalRows.append(
      contentsOf: PromptRenderState.splitIntoTerminalRows(legend.dim, maxCols: maxCols))

    return (rendered: finalRows.joined(separator: "\n"), cursorPosition: cursorPosition)
  }
}
