import Foundation
import PerchCore

public struct PerchCommandItem: Sendable, Equatable {
  public let name: String
  public let description: String
  public let insertText: String

  public init(name: String, description: String, insertText: String? = nil) {
    self.name = name
    self.description = description
    self.insertText = insertText ?? (name + " ")
  }
}

public struct CommandMenuState: Sendable, Equatable {
  public var allCommands: [PerchCommandItem]
  public var allFileItems: [PerchCommandItem]
  public private(set) var filteredCommands: [PerchCommandItem]
  public private(set) var selectedIndex: Int
  public private(set) var isVisible: Bool
  /// 目前選單觸發模式："/" 指令 或 "@" 檔案
  public private(set) var activeTrigger: Trigger = .none

  public enum Trigger: Sendable, Equatable {
    case none
    case command
    case file
  }

  public static func defaultCommands(for language: String? = nil) -> [PerchCommandItem] {
    [
      PerchCommandItem(
        name: "/model",
        description: LocalizedString.localized("perch.command.model", language: language),
        insertText: "/model "
      ),
      PerchCommandItem(
        name: "/reasoning",
        description: LocalizedString.localized("perch.command.reasoning", language: language),
        insertText: "/reasoning "
      ),
      PerchCommandItem(
        name: "/ask",
        description: LocalizedString.localized("perch.command.ask", language: language),
        insertText: "/ask "
      ),
      PerchCommandItem(
        name: "/todo",
        description: LocalizedString.localized("perch.command.todo", language: language),
        insertText: "/todo "
      ),
      PerchCommandItem(
        name: "/todo run",
        description: LocalizedString.localized("perch.command.todoRun", language: language),
        insertText: "/todo run "
      ),
      PerchCommandItem(
        name: "/todo list",
        description: LocalizedString.localized("perch.command.todoList", language: language),
        insertText: "/todo list"
      ),
      PerchCommandItem(
        name: "/tokens",
        description: LocalizedString.localized("perch.command.tokens", language: language),
        insertText: "/tokens "
      ),
      PerchCommandItem(
        name: "/tokens on",
        description: LocalizedString.localized("perch.command.tokensOn", language: language),
        insertText: "/tokens on"
      ),
      PerchCommandItem(
        name: "/tokens off",
        description: LocalizedString.localized("perch.command.tokensOff", language: language),
        insertText: "/tokens off"
      ),
      PerchCommandItem(
        name: "/tracing",
        description: LocalizedString.localized("perch.command.tracing", language: language),
        insertText: "/tracing "
      ),
      PerchCommandItem(
        name: "/tracing on",
        description: LocalizedString.localized("perch.command.tracingOn", language: language),
        insertText: "/tracing on"
      ),
      PerchCommandItem(
        name: "/tracing off",
        description: LocalizedString.localized("perch.command.tracingOff", language: language),
        insertText: "/tracing off"
      ),
      PerchCommandItem(
        name: "/tracing clear",
        description: LocalizedString.localized("perch.command.tracingClear", language: language),
        insertText: "/tracing clear"
      ),
      PerchCommandItem(
        name: "/tracing view",
        description: LocalizedString.localized("perch.command.tracingView", language: language),
        insertText: "/tracing view"
      ),
      PerchCommandItem(
        name: "/skills",
        description: LocalizedString.localized("perch.command.skills", language: language),
        insertText: "/skills"
      ),
      PerchCommandItem(
        name: "/mcp",
        description: LocalizedString.localized("perch.command.mcp", language: language),
        insertText: "/mcp"
      ),
      PerchCommandItem(
        name: "/mcp reload",
        description: LocalizedString.localized("perch.command.mcpReload", language: language),
        insertText: "/mcp reload"
      ),
      PerchCommandItem(
        name: "/mcp trust",
        description: LocalizedString.localized("perch.command.mcpTrust", language: language),
        insertText: "/mcp trust"
      ),
      PerchCommandItem(
        name: "/login",
        description: LocalizedString.localized("perch.command.login", language: language),
        insertText: "/login "
      ),
      PerchCommandItem(
        name: "/settings",
        description: LocalizedString.localized("perch.command.settings", language: language),
        insertText: "/settings"
      ),
      PerchCommandItem(
        name: "/retry",
        description: LocalizedString.localized("perch.command.retry", language: language),
        insertText: "/retry"
      ),
      PerchCommandItem(
        name: "/help",
        description: LocalizedString.localized("perch.command.help", language: language),
        insertText: "/help"
      ),
      PerchCommandItem(
        name: "/detach",
        description: LocalizedString.localized("perch.command.detach", language: language),
        insertText: "/detach"
      ),
      PerchCommandItem(
        name: "/clear",
        description: LocalizedString.localized("perch.command.clear", language: language),
        insertText: "/clear"
      ),
      PerchCommandItem(
        name: "/new",
        description: LocalizedString.localized("perch.command.new", language: language),
        insertText: "/new"
      ),
      PerchCommandItem(
        name: "/resume",
        description: LocalizedString.localized("perch.command.resume", language: language),
        insertText: "/resume"
      ),
      PerchCommandItem(
        name: "/exit",
        description: LocalizedString.localized("perch.command.exit", language: language),
        insertText: "/exit"
      ),
    ]
  }

  public static let defaultCommands: [PerchCommandItem] = defaultCommands(for: nil)

  public init(commands: [PerchCommandItem] = defaultCommands) {
    self.allCommands = commands
    self.allFileItems = []
    self.filteredCommands = commands
    self.selectedIndex = 0
    self.isVisible = false
    self.activeTrigger = .none
  }

  public mutating func updateLanguage(_ language: String?) {
    let newDefaults = Self.defaultCommands(for: language)
    var updated: [PerchCommandItem] = []
    for def in newDefaults {
      updated.append(def)
    }
    for existing in allCommands {
      if !newDefaults.contains(where: { $0.name == existing.name }) {
        updated.append(existing)
      }
    }
    self.allCommands = updated
    self.filteredCommands = updated
  }

  public mutating func addCommands(_ commands: [PerchCommandItem]) {
    for cmd in commands {
      if !allCommands.contains(where: { $0.name == cmd.name }) {
        allCommands.append(cmd)
      }
    }
    filteredCommands = allCommands
  }

  /// 設定可用於自動補完的檔案清單（相對於 Workspace 的相對路徑）
  /// 選單顯示的 `name` 僅為純檔案路徑（不含 `@`），`@` 僅作為觸發字元與插入文字使用。
  public mutating func setFileItems(_ files: [String]) {
    self.allFileItems = files.map {
      PerchCommandItem(
        name: $0,
        description: "Workspace file",
        insertText: "@\($0) "
      )
    }
  }

  public mutating func update(query: String, cursorCol: Int? = nil) {
    let line = query
    let col = cursorCol ?? line.count
    guard col >= 0, col <= line.count else { return }

    let cursorIndex =
      line.index(line.startIndex, offsetBy: col, limitedBy: line.endIndex) ?? line.endIndex
    let textBeforeCursor = String(line[..<cursorIndex])

    // 檢查 @ 觸發點：游標前的最後一個 @，且 @ 前面必須是空白或行首
    if let atIndex = textBeforeCursor.lastIndex(of: "@") {
      let charBeforeAt: Character? =
        atIndex == textBeforeCursor.startIndex
        ? nil
        : textBeforeCursor[textBeforeCursor.index(before: atIndex)]

      if charBeforeAt?.isWhitespace ?? true {
        let afterAtIndex = textBeforeCursor.index(after: atIndex)
        let tokenAfterAt = textBeforeCursor[afterAtIndex...]

        // 若 @ 與游標之間包含空白，表示該標記已經輸入完畢，不觸發選單
        if !tokenAfterAt.contains(where: { $0.isWhitespace }) {
          activeTrigger = .file
          let fileQuery = "@" + String(tokenAfterAt)

          if fileQuery == "@" {
            // 顯示所有檔案
            filteredCommands = allFileItems
          } else {
            let lowerQuery = fileQuery.lowercased()
            // 查詢字串包含前導 "@"，比較時去掉觸發字元前綴
            let fileQueryLower = lowerQuery.dropFirst()

            filteredCommands = allFileItems.filter { item in
              let lowerName = item.name.lowercased()

              // 1. 完整路徑前綴匹配（向後相容：可一層一層輸入目錄路徑）
              if lowerName.hasPrefix(fileQueryLower) {
                return true
              }

              // 2. 檔名片段匹配（可直接輸入檔名片段，不需從根目錄開始）
              // 例如輸入 "@PerchCommand" 即可匹配 "Sources/PerchCLI/PerchCommand.swift"
              let fileName = URL(fileURLWithPath: item.name).lastPathComponent.lowercased()
              if fileName.contains(fileQueryLower) {
                return true
              }

              return false
            }
          }
          isVisible = !filteredCommands.isEmpty
          if selectedIndex >= filteredCommands.count {
            selectedIndex = max(0, filteredCommands.count - 1)
          }
          return
        }
      }
    }

    // 沒有有效的 @ 觸發點，檢查 / 指令（僅行首）
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("/") else {
      isVisible = false
      filteredCommands = []
      selectedIndex = 0
      activeTrigger = .none
      return
    }

    activeTrigger = .command

    if trimmed == "/" {
      // Only show top-level commands without sub-arguments
      filteredCommands = allCommands.filter { !$0.name.contains(" ") }
    } else if trimmed.hasPrefix("/model ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/model"
      }
    } else if trimmed.hasPrefix("/tokens ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/tokens"
      }
    } else if trimmed.hasPrefix("/tracing ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/tracing"
      }
    } else if trimmed.hasPrefix("/mcp ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/mcp"
      }
    } else {
      let lowerQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(lowerQuery)
      }
    }

    isVisible = !filteredCommands.isEmpty
    if selectedIndex >= filteredCommands.count {
      selectedIndex = max(0, filteredCommands.count - 1)
    }
  }

  /// 根據當前觸發模式與選中項目，計算補完後的行內容與游標新位置
  /// - Parameters:
  ///   - selected: 選中的補完項目
  ///   - currentLine: 當前行文字
  ///   - cursorCol: 游標所在 column（相對於 currentLine）
  /// - Returns: (newLine: 替換後的完整行內容, newCursorCol: 補完後游標位置)
  public func applyCompletion(
    selected: PerchCommandItem,
    currentLine: String,
    cursorCol: Int
  ) -> (newLine: String, newCursorCol: Int) {
    switch activeTrigger {
    case .file:
      let col = max(0, min(cursorCol, currentLine.count))
      let cursorIndex =
        currentLine.index(currentLine.startIndex, offsetBy: col, limitedBy: currentLine.endIndex)
        ?? currentLine.endIndex
      let textBeforeCursor = currentLine[..<cursorIndex]

      if let atIndex = textBeforeCursor.lastIndex(of: "@") {
        let prefix = String(currentLine[..<atIndex])
        let suffix = String(currentLine[cursorIndex...])
        let replacement = selected.insertText
        let newLine = prefix + replacement + suffix
        let newCursorCol = prefix.count + replacement.count
        return (newLine, newCursorCol)
      }
      return (selected.insertText, selected.insertText.count)

    case .command, .none:
      return (selected.insertText, selected.insertText.count)
    }
  }

  public mutating func selectNext() {
    guard isVisible, !filteredCommands.isEmpty else { return }
    selectedIndex = (selectedIndex + 1) % filteredCommands.count
  }

  public mutating func selectPrevious() {
    guard isVisible, !filteredCommands.isEmpty else { return }
    selectedIndex = (selectedIndex - 1 + filteredCommands.count) % filteredCommands.count
  }

  public var selectedCommand: PerchCommandItem? {
    guard isVisible, selectedIndex >= 0, selectedIndex < filteredCommands.count else {
      return nil
    }
    return filteredCommands[selectedIndex]
  }

  public mutating func hide() {
    isVisible = false
  }
}
