import ArgumentParser
import Foundation
import PerchCore

@main
struct PerchCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "perch",
    abstract: "Minimalist sandboxed AI coding agent harness CLI.",
    subcommands: [
      RunCommand.self,
      InteractiveCommand.self,
    ],
    defaultSubcommand: InteractiveCommand.self
  )
}

struct CommonOptions: ParsableArguments {
  @Option(name: [.short, .long], help: "Workspace directory path (default: current directory)")
  var workspace: String = FileManager.default.currentDirectoryPath

  @Option(name: [.short, .long], help: "Model to use (default: mock-local)")
  var model: String = "mock-local"
}

// MARK: - Single-shot Command

struct RunCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run",
    abstract: "Execute a single natural language task or prompt."
  )

  @OptionGroup var common: CommonOptions

  @Argument(parsing: .remaining, help: "Task prompt for the agent.")
  var prompt: [String]

  func run() async throws {
    let promptString = prompt.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !promptString.isEmpty else {
      PerchTheme.printError("Please provide a prompt.")
      return
    }

    let workspaceURL = URL(fileURLWithPath: common.workspace)
      .standardizedFileURL.resolvingSymlinksInPath()
    let context = try ToolContext(workspaceURL: workspaceURL)
    let registry = ToolRegistry.createDefault()
    let client: any LLMClient = createModel(named: common.model)

    let loop = AgentLoop(context: context, registry: registry, client: client)

    _ = try await loop.runTurn(prompt: promptString) { event in
      handleAgentEvent(event)
    }
  }
}

// MARK: - Interactive Mode (REPL)

struct InteractiveCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "interactive",
    abstract: "Start interactive agent conversation."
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

    var currentModelName = common.model
    var client: any LLMClient = createModel(named: currentModelName)
    let registry = ToolRegistry.createDefault()
    var loop = AgentLoop(context: context, registry: registry, client: client)

    printHeader(context: context, modelName: currentModelName)

    while true {
      print(PerchTheme.prompt, terminator: "")
      fflush(stdout)
      guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
        break
      }
      if line.isEmpty { continue }

      if line == "exit" || line == "quit" || line == "/exit" || line == "/quit" {
        print("Goodbye!".dim)
        break
      }

      if line == "/model" {
        print("\n  " + "Current Model:".bold + " \(currentModelName)".cyan)
        print("  " + "Available Models:".dim + " mock-local (testing)\n")
        continue
      }

      if line.hasPrefix("/model ") {
        let newModel = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        currentModelName = newModel
        client = createModel(named: newModel)
        loop = AgentLoop(context: context, registry: registry, client: client)
        print("✔".green + " Switched to model: " + newModel.bold.cyan)
        continue
      }

      if line == "help" || line == "/help" {
        print(
          """

            Perch AI Agent Harness:
              Type any task in natural language. The AI agent will call sandboxed tools.

            Test Scenarios with 'mock-local':
              list                     - Trigger list_dir
              view <path>              - Trigger view_file
              write <path> <content>   - Trigger write_file
              bash <command>           - Trigger sandboxed bash
              test-escape-read         - Verify sandbox blocks reading ~/.bashrc
              test-escape-write        - Verify sandbox blocks writing /etc/
              test-traversal           - Verify traversal ../../ is rejected

            Commands:
              /model                   - View or switch active model
              /help                    - Show this help
              exit                     - Exit interactive mode

          """.dim)
        continue
      }

      do {
        _ = try await loop.runTurn(prompt: line) { event in
          handleAgentEvent(event)
        }
      } catch {
        PerchTheme.printError("\(error)")
      }
      print()
    }
  }

  private func printHeader(context: ToolContext, modelName: String) {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let ws = context.workspaceURL.path
    let displayPath = ws.hasPrefix(home) ? "~" + ws.dropFirst(home.count) : ws

    print()
    print(
      "  " + "perch".bold.cyan + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
        + "[model: \(modelName)]".yellow.dim + "  "
        + "[\(context.sandboxProvider.name)]".gray)
    print(
      "  " + "Type your task in natural language, ".dim + "/help".cyan + " for guide, or ".dim
        + "exit".gray + " to quit.\n".dim)
  }
}

// MARK: - Helpers

private func createModel(named name: String) -> any LLMClient {
  switch name {
  case "mock-local", "mock":
    return MockLocalModel()
  default:
    return MockLocalModel()
  }
}

private func handleAgentEvent(_ event: AgentEvent) {
  switch event {
  case .toolCallStarted(let name, let summary):
    PerchTheme.printToolInvocation(name: name, argumentSummary: summary)

  case .toolCallFinished(let name, let success, let output, let durationMs):
    if name == "list_dir" && success {
      print(PerchTheme.formatListOutput(output))
    } else if !output.isEmpty {
      print(output)
    }

    if success {
      PerchTheme.printSuccess(elapsedMs: durationMs)
    } else {
      PerchTheme.printError("Blocked or failed")
    }

  case .assistantMessage(let message):
    print("\n" + message)
  }
}
