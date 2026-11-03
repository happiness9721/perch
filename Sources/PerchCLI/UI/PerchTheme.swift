import Foundation

public enum PerchTheme {
  public static let prompt: String = "perch".bold.cyan + " ❯ ".cyan

  public static let nestLogo: [String] = [
    "  ╭──╮  ".bold.cyan,
    " ( o.o )".bold.cyan,
    " /  -  \\".bold.cyan,
    "\\=======/".yellow,
  ]

  public static func printHeader(workspacePath: String, sandboxName: String) {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let displayPath =
      workspacePath.hasPrefix(home)
      ? "~" + workspacePath.dropFirst(home.count)
      : workspacePath

    print(nestLogo[0])
    print(
      nestLogo[1] + "  " + "perch".bold.cyan + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
        + "[\(sandboxName)]".gray)
    print(nestLogo[2] + "  " + "Minimalist Sandboxed AI Coding Agent Harness".dim)
    print(
      nestLogo[3] + "  " + "Type your task, ".dim + "/model".cyan + " to switch, ".dim
        + "/help".cyan
        + " for guide, ".dim + "exit".gray + " to quit.\n".dim)
  }

  public static func renderFullScreen(
    workspacePath: String,
    sandboxName: String,
    modelName: String,
    reasoningTier: String,
    history: [String]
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

    // 1. Bird Nest Header (4 行)
    let line1 = nestLogo[0]
    let line2 =
      nestLogo[1] + "  " + "perch".bold.cyan + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
      + "[\(sandboxName)]".gray
    let line3 = nestLogo[2] + "  " + "Minimalist Sandboxed AI Coding Agent Harness".dim
    let line4 =
      nestLogo[3] + "  " + "Type your task, ".dim + "/model".cyan + " to switch, ".dim
      + "/help".cyan
      + " for guide, ".dim + "exit".gray + " to quit.".dim

    print(line1)
    print(line2)
    print(line3)
    print(line4)

    // 2. Top Header Separator
    let hr = String(repeating: "─", count: max(10, cols)).gray
    print(hr)

    // 3. Middle Area (Content / History)
    let contentHeight = max(1, rows - 9)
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

    // 4. Upper Input Separator
    print(hr)

    // 5. Input Line
    print(prompt, terminator: "")

    // 6. Lower Input Separator
    print("\n" + hr)

    // 7. Bottom Status Bar (Model & Reasoning Tier on the right)
    let leftStatus = " [perch] /model to switch  •  /help for guide".dim
    let rightStatus =
      "model: ".dim + modelName.bold.cyan + "  •  " + "reasoning: ".dim + reasoningTier.bold.yellow
      + " "

    let plainLeft = " [perch] /model to switch  •  /help for guide"
    let plainRight = "model: \(modelName)  •  reasoning: \(reasoningTier) "
    let spaceCount = max(1, cols - plainLeft.count - plainRight.count)
    let statusBar = leftStatus + String(repeating: " ", count: spaceCount) + rightStatus
    print(statusBar, terminator: "")

    // Move cursor to Input Line (row: rows - 2, col: 11)
    TerminalWindow.moveCursor(row: rows - 2, col: 11)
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
