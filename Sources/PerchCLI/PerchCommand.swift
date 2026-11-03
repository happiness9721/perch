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
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))
    var args: [String: Any] = ["path": path]
    if let startLine { args["start_line"] = startLine }
    if let endLine { args["end_line"] = endLine }
    let result = try await ViewFileTool().execute(arguments: args, context: context)
    print(result.output)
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
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))
    let result = try await WriteFileTool().execute(
      arguments: ["path": path, "content": content, "append": append],
      context: context
    )
    print(result.output)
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
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))
    let result = try await ListDirTool().execute(arguments: ["path": path], context: context)
    print(result.output)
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
      print("Error: Empty command.")
      return
    }
    let context = try ToolContext(workspaceURL: URL(fileURLWithPath: common.workspace))
    let result = try await BashTool().execute(arguments: ["command": cmdString], context: context)
    print(result.output)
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
      print("❌ Failed to initialize workspace: \(error)")
      return
    }

    print(
      """
      ╭─────────────────────────────────────────────────────────────╮
      │  Perch Agent Harness — Interactive Shell                    │
      │  Workspace : \(context.workspaceURL.path)
      │  Sandbox   : \(context.sandboxProvider.name)
      ╰─────────────────────────────────────────────────────────────╯
      Commands:
        list [path]                - List directory contents
        view <path> [start] [end]  - View file contents
        write <path> <content>     - Write content to file
        bash <command>             - Run sandboxed shell command
        help                       - Show this help
        exit / quit                - Exit interactive mode

      """)

    let viewTool = ViewFileTool()
    let writeTool = WriteFileTool()
    let listTool = ListDirTool()
    let bashTool = BashTool()

    while true {
      print("perch> ", terminator: "")
      fflush(stdout)
      guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
        break
      }
      if line.isEmpty { continue }
      if line == "exit" || line == "quit" {
        print("Goodbye!")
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
          """)
        continue
      }

      let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
      let action = String(parts[0])
      let remainder = parts.count > 1 ? String(parts[1]) : ""

      do {
        switch action {
        case "list", "ls":
          let p = remainder.isEmpty ? "." : remainder
          let res = try await listTool.execute(arguments: ["path": p], context: context)
          print(res.output)

        case "view", "cat":
          let subParts = remainder.split(separator: " ", omittingEmptySubsequences: true)
          guard let filePath = subParts.first else {
            print("Usage: view <path> [start_line] [end_line]")
            continue
          }
          var args: [String: Any] = ["path": String(filePath)]
          if subParts.count > 1, let s = Int(subParts[1]) { args["start_line"] = s }
          if subParts.count > 2, let e = Int(subParts[2]) { args["end_line"] = e }
          let res = try await viewTool.execute(arguments: args, context: context)
          print(res.output)

        case "write":
          let subParts = remainder.split(
            separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
          guard subParts.count == 2 else {
            print("Usage: write <path> <content>")
            continue
          }
          let res = try await writeTool.execute(
            arguments: ["path": String(subParts[0]), "content": String(subParts[1])],
            context: context
          )
          print(res.output)

        case "bash", "sh":
          guard !remainder.isEmpty else {
            print("Usage: bash <command>")
            continue
          }
          let res = try await bashTool.execute(arguments: ["command": remainder], context: context)
          print(res.output)

        default:
          print("Unknown command '\(action)'. Type 'help' for available commands.")
        }
      } catch {
        print("❌ Error: \(error)")
      }
    }
  }
}
