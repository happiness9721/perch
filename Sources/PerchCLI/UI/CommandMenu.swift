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

/// 指令與檔案自動補完選單狀態機。
///
/// 採用顯式狀態機設計，取代原先離散的 `isVisible`、`activeTrigger`、`filteredCommands` 與 `selectedIndex`
/// 等隱式狀態旗標，確保非法狀態（例如 `isVisible` 為真但觸發模式為 `none`）在型別系統中完全無法被表示。
public struct CommandMenuState: Sendable, Equatable {
  /// 選單的顯式顯示狀態列舉。
  public enum Status: Sendable, Equatable {
    /// 選單隱藏，不顯示任何自動補完選項。
    case hidden

    /// 指令選單顯示中，正在根據使用者的輸入篩選斜線指令。
    case command(
      /// 符合當前查詢條件的指令清單（依顯示順序排列）。
      filteredCommands: [PerchCommandItem],
      /// 目前選取的指令索引。
      selectedIndex: Int
    )

    /// 檔案選單顯示中，正在根據使用者的輸入篩選 Workspace 檔案（@ 觸發）。
    case file(
      /// 符合當前查詢條件的檔案清單（依顯示順序排列）。
      filteredCommands: [PerchCommandItem],
      /// 目前選取的檔案索引。
      selectedIndex: Int
    )
  }

  /// 目前選單之顯式狀態。
  public private(set) var status: Status = .hidden
  /// 所有已註冊的指令清單。
  public var allCommands: [PerchCommandItem]
  /// 所有已註冊的 Workspace 檔案清單。
  public var allFileItems: [PerchCommandItem]

  /// 目前選單觸發模式："/" 指令 或 "@" 檔案。
  public enum Trigger: Sendable, Equatable {
    case none
    case command
    case file
  }

  // MARK: - 顯式狀態衍生計算屬性（向後相容）

  /// 選單是否處於可見顯示狀態。
  public var isVisible: Bool {
    switch status {
    case .hidden:
      return false
    case .command, .file:
      return true
    }
  }

  /// 目前選單觸發模式（衍生自顯式狀態）。
  public var activeTrigger: Trigger {
    switch status {
    case .hidden:
      return .none
    case .command:
      return .command
    case .file:
      return .file
    }
  }

  /// 當前篩選出的指令或檔案清單。
  public var filteredCommands: [PerchCommandItem] {
    switch status {
    case .hidden:
      return []
    case .command(let filtered, _), .file(let filtered, _):
      return filtered
    }
  }

  /// 當前選取的項目索引。
  public var selectedIndex: Int {
    switch status {
    case .hidden:
      return 0
    case .command(_, let idx), .file(_, let idx):
      return idx
    }
  }

  /// 所有註冊的項目（指令與檔案）。
  public var allItems: [PerchCommandItem] {
    allCommands + allFileItems
  }

  /// 當前選取的項目（無論處於指令或檔案模式）。
  public var selectedCommand: PerchCommandItem? {
    switch status {
    case .hidden:
      return nil
    case .command(let filtered, let idx), .file(let filtered, let idx):
      guard filtered.indices.contains(idx) else { return nil }
      return filtered[idx]
    }
  }

  /// 目前選取的檔案項目（若處於檔案模式）。
  public var selectedFile: PerchCommandItem? {
    guard case .file(let filtered, let idx) = status, filtered.indices.contains(idx) else {
      return nil
    }
    return filtered[idx]
  }

  // MARK: - 預設指令集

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

  // MARK: - 初始化方法

  public init(commands: [PerchCommandItem] = defaultCommands) {
    self.allCommands = commands
    self.allFileItems = []
    self.status = .hidden
  }

  // MARK: - 語系與指令管理

  /// 更新語系並即時翻譯指令說明。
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

    if case .command(let filtered, let idx) = status {
      let updatedFiltered = filtered.compactMap { item in
        updated.first(where: { $0.name == item.name }) ?? item
      }
      self.status = .command(
        filteredCommands: updatedFiltered,
        selectedIndex: min(idx, max(0, updatedFiltered.count - 1))
      )
    }
  }

  /// 動態添加新指令。
  public mutating func addCommands(_ commands: [PerchCommandItem]) {
    for cmd in commands {
      if !allCommands.contains(where: { $0.name == cmd.name }) {
        allCommands.append(cmd)
      }
    }
  }

  /// 設定可用於自動補完的檔案清單（相對於 Workspace 的相對路徑）。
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

  // MARK: - 狀態更新與篩選

  /// 依據當前輸入行文字與游標位置更新選單狀態。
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
          let fileQuery = "@" + String(tokenAfterAt)
          let filtered: [PerchCommandItem]

          if fileQuery == "@" {
            // 顯示所有檔案
            filtered = allFileItems
          } else {
            let lowerQuery = fileQuery.lowercased()
            // 查詢字串包含前導 "@"，比較時去掉觸發字元前綴
            let fileQueryLower = lowerQuery.dropFirst()

            filtered = allFileItems.filter { item in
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

          if filtered.isEmpty {
            self.status = .hidden
          } else {
            let prevIdx = selectedIndex
            let nextIdx = min(prevIdx, filtered.count - 1)
            self.status = .file(filteredCommands: filtered, selectedIndex: max(0, nextIdx))
          }
          return
        }
      }
    }

    // 沒有有效的 @ 觸發點，檢查 / 指令（僅行首）
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("/") else {
      self.status = .hidden
      return
    }

    let filtered: [PerchCommandItem]
    if trimmed == "/" {
      // 僅顯示不含子參數的頂層指令
      filtered = allCommands.filter { !$0.name.contains(" ") }
    } else if trimmed.hasPrefix("/model ") {
      let subQuery = trimmed.lowercased()
      filtered = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/model"
      }
    } else if trimmed.hasPrefix("/tokens ") {
      let subQuery = trimmed.lowercased()
      filtered = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/tokens"
      }
    } else if trimmed.hasPrefix("/tracing ") {
      let subQuery = trimmed.lowercased()
      filtered = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/tracing"
      }
    } else if trimmed.hasPrefix("/mcp ") {
      let subQuery = trimmed.lowercased()
      filtered = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/mcp"
      }
    } else {
      let lowerQuery = trimmed.lowercased()
      filtered = allCommands.filter { item in
        item.name.lowercased().hasPrefix(lowerQuery)
      }
    }

    if filtered.isEmpty {
      self.status = .hidden
    } else {
      let prevIdx = selectedIndex
      let nextIdx = min(prevIdx, filtered.count - 1)
      self.status = .command(filteredCommands: filtered, selectedIndex: max(0, nextIdx))
    }
  }

  // MARK: - 自動補完文字計算

  /// 根據當前觸發模式與選中項目，計算補完後的行內容與游標新位置。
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

  // MARK: - 選取導覽

  /// 選取下一個項目（循環切換）。
  public mutating func selectNext() {
    switch status {
    case .hidden:
      break
    case .command(let filtered, let idx):
      guard !filtered.isEmpty else { return }
      let nextIdx = (idx + 1) % filtered.count
      self.status = .command(filteredCommands: filtered, selectedIndex: nextIdx)
    case .file(let filtered, let idx):
      guard !filtered.isEmpty else { return }
      let nextIdx = (idx + 1) % filtered.count
      self.status = .file(filteredCommands: filtered, selectedIndex: nextIdx)
    }
  }

  /// 選取上一個項目（循環切換）。
  public mutating func selectPrevious() {
    switch status {
    case .hidden:
      break
    case .command(let filtered, let idx):
      guard !filtered.isEmpty else { return }
      let prevIdx = (idx - 1 + filtered.count) % filtered.count
      self.status = .command(filteredCommands: filtered, selectedIndex: prevIdx)
    case .file(let filtered, let idx):
      guard !filtered.isEmpty else { return }
      let prevIdx = (idx - 1 + filtered.count) % filtered.count
      self.status = .file(filteredCommands: filtered, selectedIndex: prevIdx)
    }
  }

  /// 隱藏選單並重設狀態。
  public mutating func hide() {
    self.status = .hidden
  }
}

/// 提供指令選單全域命名空間別名（向後相容）。
public enum CommandMenu {
  public static func defaultCommands(for language: String? = nil) -> [PerchCommandItem] {
    CommandMenuState.defaultCommands(for: language)
  }

  public static let defaultCommands: [PerchCommandItem] = CommandMenuState.defaultCommands
}
