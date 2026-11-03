import Foundation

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

    let maxItems = min(menu.filteredCommands.count, 5)
    let visibleItems = Array(menu.filteredCommands.prefix(maxItems))
    let boxWidth = min(maxCols, 66)

    var result: [String] = []
    let title = " Commands (Tab to complete, ↑↓ to navigate) "
    let borderPad = max(0, boxWidth - 4 - title.count)
    let headerBorder = "  ╭" + title.bold.cyan + String(repeating: "─", count: borderPad) + "╮"
    result.append(headerBorder)

    for (index, item) in visibleItems.enumerated() {
      let isSelected = index == menu.selectedIndex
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

    // 1. Header (4 lines)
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

    // 2. Top Header Separator
    let hr = String(repeating: "─", count: max(10, cols)).gray
    print(hr)

    // 3. Command Menu lines
    let menuLines = commandMenu.map { renderCommandMenu(menu: $0, maxCols: cols) } ?? []
    let menuHeight = menuLines.count

    // 4. Input Area Height
    let inputHeight = max(1, min(inputLines.count, 8))

    // 5. Middle Area (History)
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

    // 6. Command Menu (rendered right above upper separator)
    for mLine in menuLines {
      print(mLine)
    }

    // 7. Upper Input Separator (hr moves up as inputHeight increases)
    print(hr)

    // 8. Input Lines
    let displayInputLines = Array(inputLines.suffix(inputHeight))
    for (idx, inLine) in displayInputLines.enumerated() {
      let isFirst = idx == 0 && (inputLines.count <= inputHeight)
      let prefix = isFirst ? prompt : "  "
      print(prefix + inLine)
    }

    // 9. Lower Input Separator
    print(hr)

    // 10. Bottom Status Bar (Model & Reasoning Tier on the right)
    let leftStatus = " /model to switch  •  /help for guide".dim
    let rightStatus =
      "model: ".dim + modelName.bold.cyan + "  •  " + "reasoning: ".dim + reasoningTier.bold.yellow
      + " "

    let plainLeft = " /model to switch  •  /help for guide"
    let plainRight = "model: \(modelName)  •  reasoning: \(reasoningTier) "
    let spaceCount = max(1, cols - plainLeft.count - plainRight.count)
    let statusBar = leftStatus + String(repeating: " ", count: spaceCount) + rightStatus
    print(statusBar, terminator: "")

    // 11. Move cursor to active line in the input box
    let activeCursorLine = min(cursorLine, inputHeight - 1)
    let cursorRow = rows - 1 - (inputHeight - activeCursorLine)
    let cursorColumn = 3 + cursorCol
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
