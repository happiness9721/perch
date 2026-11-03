import Foundation

public struct BashTool: AgentTool {
  public let name = "bash"
  public let description = "執行 Shell 指令並捕獲 stdout / stderr / exit code"

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "command": [
          "type": "string",
          "description": "要於沙盒環境內執行的 Bash Shell 指令",
        ]
      ],
      "required": ["command"],
    ]
  }

  public init() {}

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let command = arguments["command"] as? String else {
      return .failure("Missing required argument: 'command'")
    }

    let sandboxed = try context.sandboxProvider.wrapCommand(
      command, workspaceURL: context.workspaceURL)

    let process = Process()
    process.executableURL = sandboxed.executableURL
    process.arguments = sandboxed.arguments
    process.currentDirectoryURL = context.workspaceURL

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    try process.run()
    process.waitUntilExit()

    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

    let stdoutStr = String(data: stdoutData, encoding: .utf8) ?? ""
    let stderrStr = String(data: stderrData, encoding: .utf8) ?? ""

    var output = stdoutStr
    if !stderrStr.isEmpty {
      if !output.isEmpty { output += "\n" }
      output += "[stderr]\n" + stderrStr
    }

    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
    if process.terminationStatus == 0 {
      return .success(trimmed)
    } else {
      return .failure(
        "Command exited with code \(process.terminationStatus)\(trimmed.isEmpty ? "" : "\n" + trimmed)"
      )
    }
  }
}
