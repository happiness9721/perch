import Foundation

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
    let isEn = language?.lowercased().hasPrefix("en") == true
    if isEn {
      return [
        PerchCommandItem(
          name: "/model",
          description: "Switch or view active model (or press Ctrl+P)",
          insertText: "/model "
        ),
        PerchCommandItem(
          name: "/reasoning",
          description: "Set reasoning tier (low/standard/high)",
          insertText: "/reasoning "
        ),
        PerchCommandItem(
          name: "/ask",
          description: "Ask question about workspace in read-only mode (no file edits)",
          insertText: "/ask "
        ),
        PerchCommandItem(
          name: "/todo",
          description: "Plan a task via grill-me interview (saves to todos db)",
          insertText: "/todo "
        ),
        PerchCommandItem(
          name: "/todo run",
          description: "Execute a planned todo task by name",
          insertText: "/todo run "
        ),
        PerchCommandItem(
          name: "/todo list",
          description: "List all planned todo tasks in this workspace",
          insertText: "/todo list"
        ),
        PerchCommandItem(
          name: "/tokens",
          description: "Toggle turn token consumption metrics",
          insertText: "/tokens "
        ),
        PerchCommandItem(
          name: "/tokens on",
          description: "Show token usage (in/out/cache) after each turn",
          insertText: "/tokens on"
        ),
        PerchCommandItem(
          name: "/tokens off",
          description: "Hide token usage after each turn",
          insertText: "/tokens off"
        ),
        PerchCommandItem(
          name: "/tracing",
          description: "Toggle model request/response inspection",
          insertText: "/tracing "
        ),
        PerchCommandItem(
          name: "/tracing on",
          description: "Enable verbose model request/response tracing",
          insertText: "/tracing on"
        ),
        PerchCommandItem(
          name: "/tracing off",
          description: "Disable model request/response tracing",
          insertText: "/tracing off"
        ),
        PerchCommandItem(
          name: "/tracing clear",
          description: "Clear all tracing log files",
          insertText: "/tracing clear"
        ),
        PerchCommandItem(
          name: "/tracing view",
          description: "Generate and open human-readable HTML tracing view",
          insertText: "/tracing view"
        ),
        PerchCommandItem(
          name: "/skills",
          description: "List loaded skills and instructions",
          insertText: "/skills"
        ),
        PerchCommandItem(
          name: "/mcp",
          description: "List loaded MCP servers and tools",
          insertText: "/mcp"
        ),
        PerchCommandItem(
          name: "/mcp reload",
          description: "Reload MCP configuration and restart servers",
          insertText: "/mcp reload"
        ),
        PerchCommandItem(
          name: "/mcp trust",
          description: "Trust and load workspace .mcp.json configuration",
          insertText: "/mcp trust"
        ),
        PerchCommandItem(
          name: "/settings",
          description: "Open interactive settings menu to adjust configuration",
          insertText: "/settings"
        ),
        PerchCommandItem(
          name: "/help",
          description: "Show harness help guide",
          insertText: "/help"
        ),
        PerchCommandItem(
          name: "/detach",
          description: "Clear attached files and media",
          insertText: "/detach"
        ),
        PerchCommandItem(
          name: "/clear",
          description: "Clear conversation history",
          insertText: "/clear"
        ),
        PerchCommandItem(
          name: "/new",
          description: "Start a new conversation (reset chat history)",
          insertText: "/new"
        ),
        PerchCommandItem(
          name: "/resume",
          description: "Resume previous conversation session (or open session menu)",
          insertText: "/resume"
        ),
        PerchCommandItem(
          name: "/exit",
          description: "Exit interactive harness",
          insertText: "/exit"
        ),
      ]
    } else {
      return [
        PerchCommandItem(
          name: "/model",
          description: "檢視或切換使用中的模型（或按 Ctrl+P）",
          insertText: "/model "
        ),
        PerchCommandItem(
          name: "/reasoning",
          description: "切換推理層級（例如 low、standard、high）",
          insertText: "/reasoning "
        ),
        PerchCommandItem(
          name: "/ask",
          description: "以唯讀模式詢問程式碼庫（不會修改檔案）",
          insertText: "/ask "
        ),
        PerchCommandItem(
          name: "/todo",
          description: "透過 grill-me 拷問釐清需求並規劃待辦任務（存入 todos db）",
          insertText: "/todo "
        ),
        PerchCommandItem(
          name: "/todo run",
          description: "依任務名稱開始執行規劃好的待辦任務",
          insertText: "/todo run "
        ),
        PerchCommandItem(
          name: "/todo list",
          description: "列出當前工作區所有規劃完成的待辦任務",
          insertText: "/todo list"
        ),
        PerchCommandItem(
          name: "/tokens",
          description: "檢視並切換 Token 使用量統計",
          insertText: "/tokens "
        ),
        PerchCommandItem(
          name: "/tokens on",
          description: "每輪對話回覆後顯示使用的 Token 數量與快取",
          insertText: "/tokens on"
        ),
        PerchCommandItem(
          name: "/tokens off",
          description: "隱藏每輪對話後的 Token 使用量統計",
          insertText: "/tokens off"
        ),
        PerchCommandItem(
          name: "/tracing",
          description: "檢視或切換通訊追蹤日誌狀態",
          insertText: "/tracing "
        ),
        PerchCommandItem(
          name: "/tracing on",
          description: "開啟詳細通訊追蹤日誌 (latest.jsonl)",
          insertText: "/tracing on"
        ),
        PerchCommandItem(
          name: "/tracing off",
          description: "關閉詳細通訊追蹤日誌",
          insertText: "/tracing off"
        ),
        PerchCommandItem(
          name: "/tracing clear",
          description: "清除所有通訊追蹤紀錄檔案",
          insertText: "/tracing clear"
        ),
        PerchCommandItem(
          name: "/tracing view",
          description: "生成並於瀏覽器開啟可讀 HTML 追蹤檢視頁",
          insertText: "/tracing view"
        ),
        PerchCommandItem(
          name: "/skills",
          description: "列出所有已載入的專案與全域技能",
          insertText: "/skills"
        ),
        PerchCommandItem(
          name: "/mcp",
          description: "列出所有已載入的 MCP 伺服器與工具",
          insertText: "/mcp"
        ),
        PerchCommandItem(
          name: "/mcp reload",
          description: "重新載入 MCP 設定並重啟伺服器",
          insertText: "/mcp reload"
        ),
        PerchCommandItem(
          name: "/mcp trust",
          description: "信任並載入當前專案的 .mcp.json 設定",
          insertText: "/mcp trust"
        ),
        PerchCommandItem(
          name: "/settings",
          description: "開啟設定選單調整設定項目",
          insertText: "/settings"
        ),
        PerchCommandItem(
          name: "/help",
          description: "顯示指令與快捷鍵說明",
          insertText: "/help"
        ),
        PerchCommandItem(
          name: "/detach",
          description: "清除已附加的檔案與圖片媒體",
          insertText: "/detach"
        ),
        PerchCommandItem(
          name: "/clear",
          description: "清除終端機畫面與對話記錄",
          insertText: "/clear"
        ),
        PerchCommandItem(
          name: "/new",
          description: "開啟全新對話（重置對話歷史）",
          insertText: "/new"
        ),
        PerchCommandItem(
          name: "/resume",
          description: "恢復歷史對話 Session（可加 latest 或開啟選單）",
          insertText: "/resume"
        ),
        PerchCommandItem(
          name: "/exit",
          description: "結束 Perch 互動模式",
          insertText: "/exit"
        ),
      ]
    }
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
      let charBeforeAt: Character?
      if atIndex == textBeforeCursor.startIndex {
        charBeforeAt = nil
      } else {
        charBeforeAt = textBeforeCursor[textBeforeCursor.index(before: atIndex)]
      }

      if charBeforeAt == nil || charBeforeAt!.isWhitespace {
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
