import ArgumentParser
import Foundation
import PerchCore

struct CommonOptions: ParsableArguments {
  @Option(name: [.short, .long], help: "Workspace directory path (default: current directory)")
  var workspace: String = FileManager.default.currentDirectoryPath
}

@main
struct PerchCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "perch",
    abstract: "A minimalist, zero-dependency sandboxed agent tool harness CLI.",
    subcommands: [
      ViewCommand.self,
      WriteCommand.self,
      ListCommand.self,
      BashCommand.self,
      InteractiveCommand.self,
    ],
    defaultSubcommand: InteractiveCommand.self
  )
}

// MARK: - Subcommands

struct ViewCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "view",
    abstract: "View file contents inside workspace."
  )

  @OptionGroup var common: CommonOptions

  @Argument(help: "Path to file inside workspace.")
  var path: String

  @Option(help: "Start line number.")
  var startLine: Int?

  @Option(help: "End line number.")
  var endLine: Int?

  func run() async throws {
    let clock = ContinuousClock()
    let start = clock.now
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))

    var summary = path
    if let startLine, let endLine {
      summary += " (L\(startLine)-L\(endLine))"
    }
    PerchTheme.printToolInvocation(name: "view_file", argumentSummary: summary)

    var args: [String: Any] = ["path": path]
    if let startLine { args["start_line"] = startLine }
    if let endLine { args["end_line"] = endLine }

    do {
      let result = try await ViewFileTool().execute(arguments: args, context: context)
      if result.success {
        if !result.output.isEmpty {
          print(result.output)
        }
        let elapsed = clock.now - start
        let ms = Int(
          elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000
        )
        PerchTheme.printSuccess(elapsedMs: ms)
      } else {
        PerchTheme.printError(result.output)
      }
    } catch {
      PerchTheme.printError("\(error)")
    }
  }
}

struct WriteCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "write",
    abstract: "Write content to a file inside workspace."
  )

  @OptionGroup var common: CommonOptions

  @Argument(help: "Path to file inside workspace.")
  var path: String

  @Argument(help: "Content to write.")
  var content: String

  @Flag(help: "Append content to existing file.")
  var append: Bool = false

  func run() async throws {
    let clock = ContinuousClock()
    let start = clock.now
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))

    PerchTheme.printToolInvocation(name: "write_file", argumentSummary: path)

    do {
      let result = try await WriteFileTool().execute(
        arguments: ["path": path, "content": content, "append": append],
        context: context
      )
      let elapsed = clock.now - start
      let ms = Int(
        elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
      if result.success {
        PerchTheme.printSuccess(elapsedMs: ms, customMessage: result.output)
      } else {
        PerchTheme.printError(result.output)
      }
    } catch {
      PerchTheme.printError("\(error)")
    }
  }
}

struct ListCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list",
    abstract: "List directory contents inside workspace."
  )

  @OptionGroup var common: CommonOptions

  @Argument(help: "Relative directory path (default: '.').")
  var path: String = "."

  func run() async throws {
    let clock = ContinuousClock()
    let start = clock.now
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))

    PerchTheme.printToolInvocation(name: "list_dir", argumentSummary: path)

    do {
      let result = try await ListDirTool().execute(arguments: ["path": path], context: context)
      if result.success {
        print(PerchTheme.formatListOutput(result.output))
        let elapsed = clock.now - start
        let ms = Int(
          elapsed.components.seconds * 1000
            + elapsed.components.attoseconds / 1_000_000_000_000_000)
        PerchTheme.printSuccess(elapsedMs: ms)
      } else {
        PerchTheme.printError(result.output)
      }
    } catch {
      PerchTheme.printError("\(error)")
    }
  }
}

struct BashCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "bash",
    abstract: "Run a sandboxed shell command."
  )

  @OptionGroup var common: CommonOptions

  @Argument(parsing: .remaining, help: "Command string to execute.")
  var command: [String] = []

  func run() async throws {
    let cmdString = command.joined(separator: " ")
    guard !cmdString.isEmpty else {
      PerchTheme.printError("Empty command.")
      return
    }

    let clock = ContinuousClock()
    let start = clock.now
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))

    PerchTheme.printToolInvocation(name: "bash", argumentSummary: cmdString)

    do {
      let result = try await BashTool().execute(arguments: ["command": cmdString], context: context)
      if !result.output.isEmpty {
        print(result.output)
      }
      let elapsed = clock.now - start
      let ms = Int(
        elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000
      )
      if result.success {
        PerchTheme.printSuccess(elapsedMs: ms)
      } else {
        PerchTheme.printError("Command exited with failure status")
      }
    } catch {
      PerchTheme.printError("\(error)")
    }
  }
}

struct InteractiveCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "interactive",
    abstract: "Start interactive REPL mode."
  )

  @OptionGroup var common: CommonOptions

  func run() async throws {
    let workspaceURL = URL(fileURLWithPath: common.workspace)
      .standardizedFileURL.resolvingSymlinksInPath()
    let context: ToolContext
    do {
      context = try ToolContext(workspaceURL: workspaceURL)
    } catch {
      PerchTheme.printError("Failed to initialize workspace: \(error)")
      return
    }

    PerchTheme.printHeader(
      workspacePath: context.workspaceURL.path,
      sandboxName: context.sandboxProvider.name
    )

    let viewTool = ViewFileTool()
    let writeTool = WriteFileTool()
    let listTool = ListDirTool()
    let bashTool = BashTool()
    let clock = ContinuousClock()

    while true {
      print(PerchTheme.prompt, terminator: "")
      fflush(stdout)
      guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
        break
      }
      if line.isEmpty { continue }
      if line == "exit" || line == "quit" {
        print("Goodbye!".dim)
        break
      }
      if line == "help" {
        print(
          """
            Commands:
              list [path]                - List directory contents
              view <path> [start] [end]  - View file contents
              write <path> <content>     - Write content to file
              bash <command>             - Run sandboxed shell command
              exit / quit                - Exit interactive mode

          """.dim)
        continue
      }

      let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
      let action = String(parts[0])
      let remainder = parts.count > 1 ? String(parts[1]) : ""
      let start = clock.now

      do {
        switch action {
        case "list", "ls":
          let p = remainder.isEmpty ? "." : remainder
          PerchTheme.printToolInvocation(name: "list_dir", argumentSummary: p)
          let res = try await listTool.execute(arguments: ["path": p], context: context)
          if res.success {
            print(PerchTheme.formatListOutput(res.output))
            let elapsed = clock.now - start
            let ms = Int(
              elapsed.components.seconds * 1000
                + elapsed.components.attoseconds / 1_000_000_000_000_000)
            PerchTheme.printSuccess(elapsedMs: ms)
          } else {
            PerchTheme.printError(res.output)
          }

        case "view", "cat":
          let subParts = remainder.split(separator: " ", omittingEmptySubsequences: true)
          guard let filePath = subParts.first else {
            PerchTheme.printError("Usage: view <path> [start_line] [end_line]")
            continue
          }
          var summary = String(filePath)
          var args: [String: Any] = ["path": summary]
          if subParts.count > 1, let s = Int(subParts[1]) {
            args["start_line"] = s
            summary += " L\(s)"
          }
          if subParts.count > 2, let e = Int(subParts[2]) {
            args["end_line"] = e
            summary += "-L\(e)"
          }
          PerchTheme.printToolInvocation(name: "view_file", argumentSummary: summary)
          let res = try await viewTool.execute(arguments: args, context: context)
          if res.success {
            if !res.output.isEmpty {
              print(res.output)
            }
            let elapsed = clock.now - start
            let ms = Int(
              elapsed.components.seconds * 1000
                + elapsed.components.attoseconds / 1_000_000_000_000_000)
            PerchTheme.printSuccess(elapsedMs: ms)
          } else {
            PerchTheme.printError(res.output)
          }

        case "write":
          let subParts = remainder.split(
            separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
          guard subParts.count == 2 else {
            PerchTheme.printError("Usage: write <path> <content>")
            continue
          }
          let filePath = String(subParts[0])
          let fileContent = String(subParts[1])
          PerchTheme.printToolInvocation(name: "write_file", argumentSummary: filePath)
          let res = try await writeTool.execute(
            arguments: ["path": filePath, "content": fileContent],
            context: context
          )
          let elapsed = clock.now - start
          let ms = Int(
            elapsed.components.seconds * 1000
              + elapsed.components.attoseconds / 1_000_000_000_000_000)
          if res.success {
            PerchTheme.printSuccess(elapsedMs: ms, customMessage: res.output)
          } else {
            PerchTheme.printError(res.output)
          }

        case "bash", "sh":
          guard !remainder.isEmpty else {
            PerchTheme.printError("Usage: bash <command>")
            continue
          }
          PerchTheme.printToolInvocation(name: "bash", argumentSummary: remainder)
          let res = try await bashTool.execute(arguments: ["command": remainder], context: context)
          if !res.output.isEmpty {
            print(res.output)
          }
          let elapsed = clock.now - start
          let ms = Int(
            elapsed.components.seconds * 1000
              + elapsed.components.attoseconds / 1_000_000_000_000_000)
          if res.success {
            PerchTheme.printSuccess(elapsedMs: ms)
          } else {
            PerchTheme.printError("Command finished with error")
          }

        default:
          PerchTheme.printError("Unknown command '\(action)'. Type 'help' for available commands.")
        }
      } catch {
        PerchTheme.printError("\(error)")
      }
    }
  }
}
