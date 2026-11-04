import Foundation
import PerchCore

public struct PromptRenderState: Sendable {
  public var previousHeight: Int = 0
  public var previousMenuHeight: Int = 0
  public var previousCursorLine: Int = 0

  public init(previousHeight: Int = 0, previousMenuHeight: Int = 0, previousCursorLine: Int = 0) {
    self.previousHeight = previousHeight
    self.previousMenuHeight = previousMenuHeight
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
    let boxWidth = min(maxCols, 66)

    var result: [String] = []
    let title = " Commands (Tab to complete, ↑↓ to navigate) "
    let borderPad = max(0, boxWidth - 4 - title.count)
    let headerBorder = "  ╭" + title.bold.cyan + String(repeating: "─", count: borderPad) + "╮"
    result.append(headerBorder)

    for (relativeIndex, item) in visibleItems.enumerated() {
      let absoluteIndex = startIndex + relativeIndex
      let isSelected = absoluteIndex == menu.selectedIndex
      let pointer = isSelected ? "❯".cyan.bold : " "
      let namePart = item.name.padding(toLength: 18, withPad: " ", startingAt: 0)
      let nameStyled = isSelected ? namePart.bold.cyan : namePart.bold
      let descMaxLen = max(0, boxWidth - 28)
      let desc = String(item.description.prefix(descMaxLen)).dim
      let content = " \(pointer) \(nameStyled) \(desc)"

      let rawPlainLen = 1 + 1 + 1 + 18 + 1 + min(item.description.count, descMaxLen)
      let pad = max(0, boxWidth - 4 - rawPlainLen)
      let row = "  │" + content + String(repeating: " ", count: pad) + "│"
      result.append(row)
    }

    let footerBorder = "  ╰" + String(repeating: "─", count: max(0, boxWidth - 4)) + "╯"
    result.append(footerBorder)
    return result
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
    hasLastToolOutput: Bool = false,
    isLastOutputExpanded: Bool = false,
    state: inout PromptRenderState
  ) {
    guard TerminalWindow.isTTY else { return }

    let (rows, cols) = TerminalWindow.size()

    // 1. Format Top Lines (Expanded Panel, Menu, or Running Status)
    let topLines: [String]
    if let panel = expandedPanel, !panel.isEmpty {
      topLines = panel
    } else if let status = executionStatus {
      topLines = [" " + status]
    } else {
      let rawMenuLines = commandMenu.map { renderCommandMenu(menu: $0, maxCols: cols) } ?? []
      let maxMenuLines = max(0, rows - 5)
      topLines = Array(rawMenuLines.prefix(maxMenuLines))
    }
    let menuHeight = topLines.count

    // 2. If previously rendered, move cursor up to the top of menu/prompt area
    if state.previousHeight > 0 {
      let topMenuHeight = max(state.previousMenuHeight, menuHeight)
      let linesUp = topMenuHeight + 1 + state.previousCursorLine
      TerminalWindow.moveCursorUp(linesUp)
      TerminalWindow.moveCursorToColumn(1)

      // Clear any lines above new menu that were previously occupied WITHOUT emitting newlines!
      if topMenuHeight > menuHeight {
        let linesToClear = topMenuHeight - menuHeight
        for _ in 0..<linesToClear {
          print("\u{001B}[2K\u{001B}[1B", terminator: "")
        }
      }
    }

    // 3. Print Top Lines (Expanded Panel, Menu, or Running Status)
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

    // 7. Status Bar (with Context Usage & Percentage)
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
    fflush(stdout)

    // 8. Move cursor back up to active input line
    let linesFromBottom = 2 + (inputLines.count - 1 - cursorLine)
    TerminalWindow.moveCursorUp(linesFromBottom)

    // 9. Position cursor at active column (always visible for typing)
    print("\u{001B}[?25h", terminator: "")
    let activeLine =
      (cursorLine < inputLines.count) ? inputLines[cursorLine] : ""
    let prefixWidth = activeLine.displayPrefixWidth(upTo: cursorCol)
    let cursorColumn = 1 + 2 + prefixWidth
    TerminalWindow.moveCursorToColumn(cursorColumn)
    fflush(stdout)

    // 10. Update state
    state.previousHeight = menuHeight + inputLines.count + 3
    state.previousMenuHeight = menuHeight
    state.previousCursorLine = cursorLine
  }

  /// Flicker-free execution spinner update: updates ONLY the status line without touching separators
  public static func updateSpinnerOnly(
    status: String,
    cursorLine: Int,
    cursorColumn: Int = 1,
    state: inout PromptRenderState
  ) {
    guard TerminalWindow.isTTY, state.previousHeight > 0, state.previousMenuHeight == 1 else {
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
    let linesUp = state.previousMenuHeight + 1 + state.previousCursorLine
    TerminalWindow.moveCursorUp(linesUp)
    TerminalWindow.moveCursorToColumn(1)
    TerminalWindow.clearFromCursorToEnd()
    state.previousHeight = 0
    state.previousMenuHeight = 0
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

  public static func tokenSummaryString(_ usage: TokenUsage) -> String {
    return "⚡ tokens: ".yellow.bold + usage.summaryString.dim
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

    for mLine in menuLines {
      print(mLine)
    }

    print(hr)

    let displayInputLines = Array(inputLines.suffix(inputHeight))
    for (idx, inLine) in displayInputLines.enumerated() {
      let isFirst = idx == 0 && (inputLines.count <= inputHeight)
      let prefix = isFirst ? prompt : "  "
      print(prefix + inLine)
    }

    print(hr)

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
    let cursorRow = rows - 1 - (inputHeight - activeCursorLine)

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
