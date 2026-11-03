import Foundation

public enum PerchTheme {
  public static let prompt: String = "perch".bold.cyan + " ❯ ".cyan

  public static func printHeader(workspacePath: String, sandboxName: String) {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let displayPath =
      workspacePath.hasPrefix(home)
      ? "~" + workspacePath.dropFirst(home.count)
      : workspacePath

    print()
    print(
      "  " + "perch".bold.cyan + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
        + "[\(sandboxName)]".gray)
    print(
      "  " + "Type ".dim + "help".cyan + " for commands, or ".dim + "exit".gray + " to quit.\n".dim)
  }

  public static func printToolInvocation(name: String, argumentSummary: String) {
    let badge = "●".yellow + " " + name.bold
    let detail = argumentSummary.isEmpty ? "" : " " + argumentSummary.dim
    print(badge + detail)
  }

  public static func printSuccess(elapsedMs: Int, customMessage: String? = nil) {
    let msg = customMessage ?? "completed in \(elapsedMs)ms"
    print("✔".green + " " + msg.dim)
  }

  public static func printError(_ message: String) {
    print("✖".red.bold + " " + message.red)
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
