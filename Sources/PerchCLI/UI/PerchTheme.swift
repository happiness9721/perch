import Foundation
import PerchCore

public struct PromptRenderState: Sendable {
  public var previousHeight: Int = 0
  public var previousTopHeight: Int = 0
  public var previousBottomMenuHeight: Int = 0
  public var previousCursorLine: Int = 0

  public var previousMenuHeight: Int {
    get { previousTopHeight }
    set { previousTopHeight = newValue }
  }

  public init(
    previousHeight: Int = 0,
    previousTopHeight: Int = 0,
    previousBottomMenuHeight: Int = 0,
    previousCursorLine: Int = 0
  ) {
    self.previousHeight = previousHeight
    self.previousTopHeight = previousTopHeight
    self.previousBottomMenuHeight = previousBottomMenuHeight
    self.previousCursorLine = previousCursorLine
  }

  public init(previousHeight: Int, previousMenuHeight: Int, previousCursorLine: Int) {
    self.previousHeight = previousHeight
    self.previousTopHeight = previousMenuHeight
    self.previousBottomMenuHeight = 0
    self.previousCursorLine = previousCursorLine
  }
}

public enum PerchTheme {
  public static let prompt: String = "> ".cyan.bold

  public static let nestLogo: [String] = [
    " ╭─────╮ ".bgSwiftOrange,
    " │ (o> │ ".bgSwiftOrange,
    " │ ═╦═ │ ".bgSwiftOrange,
    " ╰──╨──╯ ".bgSwiftOrange,
  ]

  public static func printHeader(workspacePath: String, sandboxName: String) {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let displayPath =
      workspacePath.hasPrefix(home)
      ? "~" + workspacePath.dropFirst(home.count)
      : workspacePath

    print(
      nestLogo[0] + "  " + "perch".bold.cyan + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
        + "[\(sandboxName)]".gray)
    print(nestLogo[1] + "  " + "Minimalist Sandboxed AI Coding Agent Harness".dim)
    print(
      nestLogo[2] + "  " + "Type ".dim + "/".cyan + " for commands, ".dim + "Tab".cyan
        + " to complete, ".dim + "exit".gray + " to quit.".dim)
    print(nestLogo[3] + "  " + "Workspace locked in sandbox • Zero-trust boundary\n".dim)
  }

  public static func renderCommandMenu(
    menu: CommandMenuState,
    maxCols: Int
  ) -> [String] {
    guard menu.isVisible, !menu.filteredCommands.isEmpty else { return [] }

    let maxVisibleItems = 5
    let totalItems = menu.filteredCommands.count
    let selectedIndex = menu.selectedIndex

    // Calculate the window of items to show so selected item is always visible
    let startIndex: Int
    if totalItems <= maxVisibleItems {
      startIndex = 0
    } else if selectedIndex < maxVisibleItems / 2 {
      // Near the top: show first items
      startIndex = 0
    } else if selectedIndex >= totalItems - maxVisibleItems / 2 {
      // Near the bottom: show last items
      startIndex = totalItems - maxVisibleItems
    } else {
      // In the middle: center the selected item
      startIndex = selectedIndex - maxVisibleItems / 2
    }

    let endIndex = min(startIndex + maxVisibleItems, totalItems)
    let visibleItems = Array(menu.filteredCommands[startIndex..<endIndex])

    var result: [String] = []
    let title = "  Commands (Tab to complete, ↑↓ to navigate)".dim
    result.append(title)

    for (relativeIndex, item) in visibleItems.enumerated() {
      let absoluteIndex = startIndex + relativeIndex
      let isSelected = absoluteIndex == menu.selectedIndex
      let pointer = isSelected ? "❯".cyan.bold : " "

      // 名稱不再固定寬度，採用實際長度，讓子選單寬度可延伸至滿版
      let nameStyled = isSelected ? item.name.bold.cyan : item.name.bold

      // 計算可用於描述的剩餘寬度：扣除前綴、指標、名稱與分隔空格
      let prefixLen = 5  // "   ❯ " 的固定長度（不計 ANSI 轉義）
      let nameLen = item.name.count
      let descMaxLen = max(0, maxCols - prefixLen - nameLen - 1)
      let desc = String(item.description.prefix(descMaxLen)).dim
      let row = "   \(pointer) \(nameStyled) \(desc)"
      result.append(row)
    }

    return result
  }

  // MARK: - Media Attachments Formatter (Antigravity-CLI Style)

  public static func formatFileSize(_ bytes: Int) -> String {
    if bytes < 1024 {
      return "\(bytes) B"
    } else if bytes < 1024 * 1024 {
      let kb = Double(bytes) / 1024.0
      return "\(Int(round(kb))) KB"
    } else {
      let mb = Double(bytes) / (1024.0 * 1024.0)
      return String(format: "%.1f MB", mb)
    }
  }

  public static func renderMediaAttachmentLines(
    attachments: [Attachment],
    isExpanded: Bool,
    includeHints: Bool = true
  ) -> [String] {
    guard !attachments.isEmpty else { return [] }

    let count = attachments.count
    let arrow = isExpanded ? "▾" : "▸"
    let clip = "📎"
    let hint =
      includeHints
      ? (isExpanded ? "   (ctrl+o to collapse)".dim : "   (ctrl+o to expand)".dim)
      : ""

    var lines: [String] = []

    if count == 1, let first = attachments.first {
      let sizeStr = formatFileSize(first.data.count)
      let desc = "1 media attached (file, \(sizeStr), \(first.mimeType))"
      lines.append("  \(arrow) \(clip) \(desc)\(hint)")
    } else {
      let desc = "\(count) media attached"
      lines.append("  \(arrow) \(clip) \(desc)\(hint)")
    }

    if isExpanded {
      for att in attachments {
        let sizeStr = formatFileSize(att.data.count)
        lines.append("    • \(att.relativePath) (\(sizeStr), \(att.mimeType))".dim)
      }
    }

    return lines
  }

  // MARK: - Scrolling Terminal Prompt Renderer (Antigravity-CLI Style)

  public static func renderPrompt(
    inputLines: [String],
    cursorLine: Int,
    cursorCol: Int,
    modelName: String,
    reasoningTier: String,
    isTracing: Bool,
    contextUsedTokens: Int = 0,
    contextWindow: Int = 128_000,
    commandMenu: CommandMenuState?,
    executionStatus: String? = nil,
    expandedPanel: [String]? = nil,
    mediaLines: [String]? = nil,
    hasLastToolOutput: Bool = false,
    isLastOutputExpanded: Bool = false,
    state: inout PromptRenderState
  ) {
    guard TerminalWindow.isTTY else { return }

    let (rows, cols) = TerminalWindow.size()

    // 1. Format Top Lines (Media Attachments, Expanded Panel or Running Status; Command Menu is now below Lower Separator)
    var topLines: [String] = []
    if let media = mediaLines, !media.isEmpty {
      topLines.append(contentsOf: media)
    }
    if let panel = expandedPanel, !panel.isEmpty {
      topLines.append(contentsOf: panel)
    } else if let status = executionStatus {
      topLines.append(" " + status)
    }
    let topHeight = topLines.count

    // Format Submenu Lines (Below the Lower Separator, borderless)
    let submenuLines: [String]
    if executionStatus == nil {
      let rawMenuLines = commandMenu.map { renderCommandMenu(menu: $0, maxCols: cols) } ?? []
      let maxMenuLines = max(0, rows - 7)
      submenuLines = Array(rawMenuLines.prefix(maxMenuLines))
    } else {
      submenuLines = []
    }
    let bottomMenuHeight = submenuLines.count

    let currentHeight = topHeight + inputLines.count + bottomMenuHeight + 3

    // 2. If previously rendered, move cursor up to the top of menu/prompt area
    if state.previousHeight > 0 {
      let linesUp = state.previousTopHeight + 1 + state.previousCursorLine
      TerminalWindow.moveCursorUp(linesUp)
      TerminalWindow.moveCursorToColumn(1)

      // If top area shrunk (e.g. image attachment removed or collapsed), clear old top lines and shift down
      let topShrink = state.previousTopHeight - topHeight
      if topShrink > 0 {
        for _ in 0..<topShrink {
          print("\u{001B}[2K\u{001B}[1B", terminator: "")
        }
      }

      // If bottom submenu shrunk, shift the prompt down so it remains anchored to the bottom!
      let bottomShrink = state.previousBottomMenuHeight - bottomMenuHeight
      if bottomShrink > 0 {
        for _ in 0..<bottomShrink {
          print("\u{001B}[2K\u{001B}[1B", terminator: "")
        }
      }
    }

    // 3. Print Top Lines (Expanded Panel or Running Status)
    for mLine in topLines {
      print("\u{001B}[2K" + mLine)
    }

    // 4. Upper Separator
    let hr = String(repeating: "─", count: max(10, cols)).gray
    print("\u{001B}[2K" + hr)

    // 5. Input Lines (remains clean inside the input box)
    for (idx, inLine) in inputLines.enumerated() {
      let isFirst = idx == 0
      let prefix = isFirst ? prompt : "  "
      print("\u{001B}[2K" + prefix + inLine)
    }

    // 6. Lower Separator
    print("\u{001B}[2K" + hr)

    // 7. Submenu Lines (Commands menu below the lower separator without borders)
    for sLine in submenuLines {
      print("\u{001B}[2K" + sLine)
    }

    // 8. Status Bar (with Context Usage & Percentage)
    let ctxPct =
      contextWindow > 0 ? (Double(contextUsedTokens) / Double(contextWindow) * 100.0) : 0.0
    let pctStr = String(format: "%.1f", ctxPct)
    let ctxStatus =
      "ctx: ".dim + "\(contextUsedTokens.formatTokenCount)/\(contextWindow.formatTokenCount)".cyan
      + " (\(pctStr)%)".yellow
    let tracingStatus = isTracing ? "  •  tracing: ".dim + "ON".bold.magenta : ""
    let ctrlOStatus =
      hasLastToolOutput
      ? (isLastOutputExpanded ? "  •  Ctrl+O: Collapse".cyan : "  •  Ctrl+O: Output".dim)
      : ""

    let leftStatus =
      (executionStatus != nil)
      ? " [Running] Pre-type your next prompt".dim.yellow
      : " /model to switch  •  /skills for skills  •  /help for guide".dim
    let rightStatus =
      ctxStatus + "  •  " + "model: ".dim + modelName.bold.cyan + "  •  " + "reasoning: ".dim
      + reasoningTier.bold.yellow
      + tracingStatus + ctrlOStatus + " "

    let plainTracing = isTracing ? "  •  tracing: ON" : ""
    let plainCtrlO =
      hasLastToolOutput
      ? (isLastOutputExpanded ? "  •  Ctrl+O: Collapse" : "  •  Ctrl+O: Output") : ""
    let plainCtx =
      "ctx: \(contextUsedTokens.formatTokenCount)/\(contextWindow.formatTokenCount) (\(pctStr)%)"
    let plainLeft =
      (executionStatus != nil)
      ? " [Running] Pre-type your next prompt"
      : " /model to switch  •  /skills for skills  •  /help for guide"
    let plainRight =
      "\(plainCtx)  •  model: \(modelName)  •  reasoning: \(reasoningTier)\(plainTracing)\(plainCtrlO) "
    let spaceCount = max(1, cols - plainLeft.count - plainRight.count)
    let statusBar = leftStatus + String(repeating: " ", count: spaceCount) + rightStatus
    print("\u{001B}[2K" + statusBar, terminator: "")

    // 9. If previousHeight was taller than currentHeight, clear trailing lines below status bar
    let topShrink = max(0, state.previousTopHeight - topHeight)
    let bottomShrink = max(0, state.previousBottomMenuHeight - bottomMenuHeight)
    let linesBelow = (state.previousHeight - currentHeight) - topShrink - bottomShrink
    if linesBelow > 0 {
      for _ in 0..<linesBelow {
        print("\u{001B}[1B\u{001B}[2K", terminator: "")
      }
      TerminalWindow.moveCursorUp(linesBelow)
    }
    fflush(stdout)

    // 10. Move cursor back up to active input line
    let linesFromBottom = 2 + bottomMenuHeight + (inputLines.count - 1 - cursorLine)
    TerminalWindow.moveCursorUp(linesFromBottom)

    // 11. Position cursor at active column (always visible for typing)
    print("\u{001B}[?25h", terminator: "")
    let activeLine =
      (cursorLine < inputLines.count) ? inputLines[cursorLine] : ""
    let prefixWidth = activeLine.displayPrefixWidth(upTo: cursorCol)
    let cursorColumn = 1 + 2 + prefixWidth
    TerminalWindow.moveCursorToColumn(cursorColumn)
    fflush(stdout)

    // 12. Update state
    state.previousHeight = currentHeight
    state.previousTopHeight = topHeight
    state.previousBottomMenuHeight = bottomMenuHeight
    state.previousCursorLine = cursorLine
  }

  /// Flicker-free execution spinner update: updates ONLY the status line without touching separators
  public static func updateSpinnerOnly(
    status: String,
    cursorLine: Int,
    cursorColumn: Int = 1,
    state: inout PromptRenderState
  ) {
    guard TerminalWindow.isTTY, state.previousHeight > 0, state.previousTopHeight == 1 else {
      return
    }
    let linesUp = 1 + 1 + cursorLine
    let (_, cols) = TerminalWindow.size()
    let maxStatusLen = max(10, cols - 3)
    let safeStatus =
      (status.count > maxStatusLen) ? String(status.prefix(maxStatusLen)) : status

    TerminalWindow.moveCursorUp(linesUp)
    TerminalWindow.moveCursorToColumn(1)
    print("\u{001B}[2K " + safeStatus, terminator: "")
    TerminalWindow.moveCursorDown(linesUp)
    TerminalWindow.moveCursorToColumn(cursorColumn)
    fflush(stdout)
  }

  public static func clearPrompt(state: inout PromptRenderState) {
    guard TerminalWindow.isTTY, state.previousHeight > 0 else { return }
    print("\u{001B}[?25h", terminator: "")
    let linesUp = state.previousTopHeight + 1 + state.previousCursorLine
    TerminalWindow.moveCursorUp(linesUp)
    TerminalWindow.moveCursorToColumn(1)
    TerminalWindow.clearFromCursorToEnd()
    state.previousHeight = 0
    state.previousTopHeight = 0
    state.previousBottomMenuHeight = 0
    state.previousCursorLine = 0
  }

  // MARK: - Tracing Box Formatter

  public static func formatTraceBox(title: String, content: String, maxCols: Int = 80) -> String {
    let header =
      "┌── [\(title)] ".bold.magenta
      + String(repeating: "─", count: max(0, maxCols - title.count - 8)).magenta
    let lines = content.components(separatedBy: "\n")
    var formatted: [String] = [header]
    for line in lines {
      formatted.append("│ ".magenta + line)
    }
    let footer = "└".magenta + String(repeating: "─", count: max(0, maxCols - 2)).magenta
    formatted.append(footer)
    return formatted.joined(separator: "\n")
  }

  public static func tokenSummaryString(_ usage: TokenUsage, maxCols: Int = 80) -> String {
    let label = "⚡ tokens: "
    let summary = usage.summaryString
    let plain = label + summary
    let width = plain.visibleDisplayWidth
    let padding = max(0, maxCols - width)
    return String(repeating: " ", count: padding) + label.yellow.bold + summary.dim
  }

  /// 將 token 使用量與工具完成耗時合併成單一行（放在模型回覆下方）
  /// completed 靠左對齊（綠色勾勾，比照 successString），tokens 靠右對齊，中間以空白填滿。
  public static func tokenAndCompletionString(
    _ usage: TokenUsage,
    completionMs: Int? = nil,
    maxCols: Int = 80
  ) -> String {
    let label = "⚡ tokens: "
    let summary = usage.summaryString
    let tokenPart = label.yellow.bold + summary.dim

    guard let completionMs = completionMs else {
      // 僅有 token：靠右對齊（保留原本行為）
      let width = tokenPart.visibleDisplayWidth
      let padding = max(0, maxCols - width)
      return String(repeating: " ", count: padding) + tokenPart
    }

    // 有 completed：completed 靠左，token 靠右，中間空白
    let completionPart = "✔".green + " completed in \(completionMs)ms".dim
    let tokenWidth = tokenPart.visibleDisplayWidth
    let completionWidth = completionPart.visibleDisplayWidth
    let padding = max(0, maxCols - tokenWidth - completionWidth)

    return completionPart + String(repeating: " ", count: padding) + tokenPart
  }

  // MARK: - Legacy Fullscreen (retained for backward compatibility)

  public static func renderFullScreen(
    workspacePath: String,
    sandboxName: String,
    modelName: String,
    reasoningTier: String,
    history: [String],
    inputLines: [String] = [""],
    cursorLine: Int = 0,
    cursorCol: Int = 0,
    commandMenu: CommandMenuState? = nil
  ) {
    guard TerminalWindow.isTTY else {
      return
    }

    let (rows, cols) = TerminalWindow.size()
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let displayPath =
      workspacePath.hasPrefix(home)
      ? "~" + workspacePath.dropFirst(home.count)
      : workspacePath

    TerminalWindow.clearAndHome()

    let line1 =
      nestLogo[0] + "  " + "perch".bold.cyan + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
      + "[\(sandboxName)]".gray
    let line2 = nestLogo[1] + "  " + "Minimalist Sandboxed AI Coding Agent Harness".dim
    let line3 =
      nestLogo[2] + "  " + "Type ".dim + "/".cyan + " for commands, ".dim + "Tab".cyan
      + " to complete, ".dim + "exit".gray + " to quit.".dim
    let line4 = nestLogo[3] + "  " + "Workspace locked in sandbox • Zero-trust boundary".dim

    print(line1)
    print(line2)
    print(line3)
    print(line4)

    let hr = String(repeating: "─", count: max(10, cols)).gray
    print(hr)

    let menuLines = commandMenu.map { renderCommandMenu(menu: $0, maxCols: cols) } ?? []
    let menuHeight = menuLines.count
    let inputHeight = max(1, min(inputLines.count, 8))

    let contentHeight = max(1, rows - 8 - menuHeight - inputHeight)
    let visibleLines: [String]
    if history.count > contentHeight {
      visibleLines = Array(history.suffix(contentHeight))
    } else {
      visibleLines = history
    }

    for line in visibleLines {
      print(line)
    }

    let padding = contentHeight - visibleLines.count
    if padding > 0 {
      for _ in 0..<padding {
        print()
      }
    }

    print(hr)

    let displayInputLines = Array(inputLines.suffix(inputHeight))
    for (idx, inLine) in displayInputLines.enumerated() {
      let isFirst = idx == 0 && (inputLines.count <= inputHeight)
      let prefix = isFirst ? prompt : "  "
      print(prefix + inLine)
    }

    print(hr)

    for mLine in menuLines {
      print(mLine)
    }

    let leftStatus = " /model to switch  •  /help for guide".dim
    let rightStatus =
      "model: ".dim + modelName.bold.cyan + "  •  " + "reasoning: ".dim + reasoningTier.bold.yellow
      + " "

    let plainLeft = " /model to switch  •  /help for guide"
    let plainRight = "model: \(modelName)  •  reasoning: \(reasoningTier) "
    let spaceCount = max(1, cols - plainLeft.count - plainRight.count)
    let statusBar = leftStatus + String(repeating: " ", count: spaceCount) + rightStatus
    print(statusBar, terminator: "")

    let activeCursorLine = min(cursorLine, inputHeight - 1)
    let cursorRow = rows - 1 - menuHeight - (inputHeight - activeCursorLine)

    let activeLine = (cursorLine < inputLines.count) ? inputLines[cursorLine] : ""
    let prefixWidth = activeLine.displayPrefixWidth(upTo: cursorCol)
    let cursorColumn = 1 + 2 + prefixWidth
    TerminalWindow.moveCursor(row: cursorRow, col: cursorColumn)
  }

  public static func toolInvocationString(name: String, argumentSummary: String) -> String {
    let badge = "●".yellow + " " + name.bold
    let detail = argumentSummary.isEmpty ? "" : " " + argumentSummary.dim
    return badge + detail
  }

  public static func successString(elapsedMs: Int, customMessage: String? = nil) -> String {
    let msg = customMessage ?? "completed in \(elapsedMs)ms"
    return "✔".green + " " + msg.dim
  }

  public static func errorString(_ message: String) -> String {
    return "✖".red.bold + " " + message.red
  }

  public static func printToolInvocation(name: String, argumentSummary: String) {
    print(toolInvocationString(name: name, argumentSummary: argumentSummary))
  }

  public static func printSuccess(elapsedMs: Int, customMessage: String? = nil) {
    print(successString(elapsedMs: elapsedMs, customMessage: customMessage))
  }

  public static func printError(_ message: String) {
    print(errorString(message))
  }

  public static func formatListOutput(_ rawOutput: String) -> String {
    let lines = rawOutput.components(separatedBy: "\n").filter { !$0.isEmpty }
    guard !lines.isEmpty else { return "  (empty)".dim }

    var formatted: [String] = []
    for (index, line) in lines.enumerated() {
      let isLast = index == lines.count - 1
      let branch = isLast ? "└── " : "├── "

      if line.hasPrefix("[DIR]") {
        let name = line.replacingOccurrences(of: "[DIR]", with: "").trimmingCharacters(
          in: .whitespaces)
        formatted.append("  " + branch.gray + "\(name)/".bold.cyan)
      } else if line.hasPrefix("[FILE]") {
        let name = line.replacingOccurrences(of: "[FILE]", with: "").trimmingCharacters(
          in: .whitespaces)
        formatted.append("  " + branch.gray + "\(name)")
      } else {
        formatted.append("  " + branch.gray + line)
      }
    }
    return formatted.joined(separator: "\n")
  }

  /// 將 edit 工具輸出的 diff 內容做色彩處理：
  /// - 刪除行（`-` 開頭）整行上紅色
  /// - 新增行（`+` 開頭）整行上綠色
  /// - 其餘上下文行保持原樣
  public static func formatEditOutput(_ output: String) -> String {
    let allLines = output.components(separatedBy: "\n")

    var formatted: [String] = []
    for line in allLines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("-") || trimmed.hasPrefix("-") {
        // 刪除行（- 開頭）：整行上紅色
        formatted.append(line.red)
      } else if line.hasPrefix("+") || trimmed.hasPrefix("+") {
        // 新增行（+ 開頭）：整行上綠色
        formatted.append(line.green)
      } else {
        formatted.append(line)
      }
    }

    return formatted.joined(separator: "\n")
  }
}

extension Int {
  public var formatTokenCount: String {
    if self >= 1_000_000 {
      let m = Double(self) / 1_000_000.0
      return m.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(m))M" : String(format: "%.1fM", m)
    } else if self >= 1_000 {
      let k = Double(self) / 1_000.0
      return k.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(k))k" : String(format: "%.1fk", k)
    }
    return "\(self)"
  }
}
