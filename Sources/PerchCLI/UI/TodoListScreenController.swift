import Foundation
import PerchCore

/// Todo 待辦任務列表互動畫面使用者動作回傳值
public enum TodoListScreenAction: Equatable, Sendable {
  case continueRunning
  case runTask(name: String, prompt: String)
  case printPrompt(name: String, prompt: String)
  case dismiss
}

/// 負責在 REPL 中以 TUI 互動選單展示目前 Workspace 的 Todo 任務清單。
/// 支援：
/// - 上下鍵（↑ / ↓）：導覽任務（支援循環導航）
/// - v：印出選中任務之完整提示詞
/// - Enter：確認並以全新 Session 執行選取的任務
/// - d / Backspace：要求確認刪除 (y/N)
/// - Esc / Ctrl+C：取消離開選單
public final class TodoListScreenController: @unchecked Sendable {
  public let workspacePath: String
  public var todos: [TodoRecord]
  public var selectedIndex: Int
  public var isConfirmingDelete: Bool
  public let language: String?
  public let database: TodoDatabase

  private let dateFormatter: DateFormatter = {
    let df = DateFormatter()
    df.dateFormat = "MM/dd HH:mm"
    return df
  }()

  public init(
    workspacePath: String,
    database: TodoDatabase = .shared,
    language: String? = nil
  ) {
    self.workspacePath = workspacePath
    self.database = database
    self.language = language
    self.todos = database.listTodos(workspacePath: workspacePath)
    self.selectedIndex = 0
    self.isConfirmingDelete = false
  }

  /// 處理按鍵輸入
  public func handleKey(_ key: TerminalKey) -> TodoListScreenAction {
    if isConfirmingDelete {
      switch key {
      case .char("y"), .char("Y"):
        guard selectedIndex < todos.count else {
          isConfirmingDelete = false
          return .continueRunning
        }
        let targetName = todos[selectedIndex].name
        _ = database.deleteTodo(name: targetName, workspacePath: workspacePath)
        todos.remove(at: selectedIndex)
        if selectedIndex >= todos.count, !todos.isEmpty {
          selectedIndex = todos.count - 1
        }
        isConfirmingDelete = false
        if todos.isEmpty {
          return .dismiss
        }
        return .continueRunning

      case .char("n"), .char("N"), .escape:
        isConfirmingDelete = false
        return .continueRunning

      case .ctrlC, .ctrlD:
        isConfirmingDelete = false
        return .dismiss

      default:
        return .continueRunning
      }
    }

    switch key {
    case .up:
      if !todos.isEmpty {
        selectedIndex = (selectedIndex - 1 + todos.count) % todos.count
      }
      return .continueRunning

    case .down:
      if !todos.isEmpty {
        selectedIndex = (selectedIndex + 1) % todos.count
      }
      return .continueRunning

    case .char("v"), .char("V"):
      guard selectedIndex < todos.count else { return .continueRunning }
      let todo = todos[selectedIndex]
      return .printPrompt(name: todo.name, prompt: todo.prompt)

    case .enter:
      guard selectedIndex < todos.count else { return .dismiss }
      let todo = todos[selectedIndex]
      return .runTask(name: todo.name, prompt: todo.prompt)

    case .char("d"), .char("D"), .backspace:
      if !todos.isEmpty {
        isConfirmingDelete = true
      }
      return .continueRunning

    case .escape, .ctrlC, .ctrlD:
      return .dismiss

    default:
      return .continueRunning
    }
  }

  /// 渲染整個 TUI 選單畫面為包含 ANSI 樣式的文字字串
  public func render(cols: Int = 80) -> String {
    var finalRows: [String] = []
    let maxCols = max(20, cols - 1)

    // 1. 滿寬標題列
    let titlePrefix = LocalizedString.format(
      "todo.screen.title", language: language, todos.count)
    let dashWidth = max(1, Character("─").displayWidth)
    let fillDashes = max(3, (maxCols - titlePrefix.visibleDisplayWidth) / dashWidth)
    let titleLine = titlePrefix + String(repeating: "─", count: fillDashes)
    finalRows.append(
      contentsOf: PromptRenderState.splitIntoTerminalRows(titleLine.bold.cyan, maxCols: maxCols))

    if todos.isEmpty {
      let emptyNotice = LocalizedString.localized(
        "todo.screen.empty", language: language)
      finalRows.append(emptyNotice.dim)
      finalRows.append("")
      let escHelp = LocalizedString.localized(
        "screen.escBack", language: language)
      finalRows.append(escHelp.dim)
      return finalRows.joined(separator: "\n")
    }

    // 2. 操作指南
    let guide = LocalizedString.localized(
      "todo.screen.guide", language: language)
    finalRows.append(guide.dim)
    finalRows.append("")

    // 3. 任務列表
    let doneStr = LocalizedString.localized("todo.status.done", language: language)
    let pendingStr = LocalizedString.localized("todo.status.pending", language: language)

    for (idx, todo) in todos.enumerated() {
      let isSelected = (idx == selectedIndex)
      let prefix = isSelected ? "❯ ".cyan.bold : "  "

      let statusMarker = todo.isCompleted ? doneStr.green : pendingStr.yellow

      let dateStr = dateFormatter.string(from: Date(timeIntervalSince1970: todo.createdAt))
      let nameStyled = isSelected ? todo.name.bold.cyan : todo.name.bold

      let promptSnippet =
        todo.prompt.count > 45
        ? String(todo.prompt.prefix(42)).replacingOccurrences(of: "\n", with: " ") + "..."
        : todo.prompt.replacingOccurrences(of: "\n", with: " ")

      let lineText = "\(prefix)\(statusMarker) \(nameStyled) (\(dateStr)) - \(promptSnippet.dim)"
      finalRows.append(
        contentsOf: PromptRenderState.splitIntoTerminalRows(lineText, maxCols: maxCols))

      if isSelected && isConfirmingDelete {
        let confirmText = LocalizedString.format(
          "todo.delete.confirm", language: language, todo.name)
        finalRows.append(confirmText.bold.yellow)
      }
    }

    return finalRows.joined(separator: "\n")
  }
}
