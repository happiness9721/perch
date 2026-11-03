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

  @Option(name: [.customShort("r"), .long], help: "Reasoning level / tier (default: standard)")
  var reasoning: String = "standard"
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

// MARK: - Interactive Mode State Manager

final class InteractiveSession: @unchecked Sendable {
  private(set) var history: [String] = []
  var currentModelName: String
  var reasoningTier: String
  let context: ToolContext
  let isInteractive: Bool
  private let lock = NSLock()

  init(context: ToolContext, model: String, reasoning: String, isInteractive: Bool) {
    self.context = context
    self.currentModelName = model
    self.reasoningTier = reasoning
    self.isInteractive = isInteractive
  }

  func appendHistory(_ line: String) {
    lock.lock()
    history.append(line)
    lock.unlock()
    render()
  }

  func appendHistoryLines(_ lines: [String]) {
    lock.lock()
    history.append(contentsOf: lines)
    lock.unlock()
    render()
  }

  func render() {
    guard isInteractive else { return }
    lock.lock()
    let currentHistory = history
    let model = currentModelName
    let tier = reasoningTier
    lock.unlock()

    PerchTheme.renderFullScreen(
      workspacePath: context.workspaceURL.path,
      sandboxName: context.sandboxProvider.name,
      modelName: model,
      reasoningTier: tier,
      history: currentHistory
    )
  }
}

// MARK: - Interactive Mode (REPL)

struct InteractiveCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "interactive",
    abstract: "Start interactive agent conversation in full-screen TUI."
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

    let isInteractive = TerminalWindow.isTTY
    let session = InteractiveSession(
      context: context,
      model: common.model,
      reasoning: common.reasoning,
      isInteractive: isInteractive
    )

    if isInteractive {
      TerminalWindow.enterAlternateScreen()
    }
    defer {
      if isInteractive {
        TerminalWindow.exitAlternateScreen()
      }
    }

    var client: any LLMClient = createModel(named: session.currentModelName)
    let registry = ToolRegistry.createDefault()
    var loop = AgentLoop(context: context, registry: registry, client: client)

    if !isInteractive {
      PerchTheme.printHeader(
        workspacePath: context.workspaceURL.path,
        sandboxName: context.sandboxProvider.name
      )
    } else {
      session.render()
    }

    while true {
      if !isInteractive {
        print(PerchTheme.prompt, terminator: "")
        fflush(stdout)
      }

      guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
        break
      }
      if line.isEmpty { continue }

      if line == "exit" || line == "quit" || line == "/exit" || line == "/quit" {
        break
      }

      session.appendHistory(PerchTheme.prompt + line)

      if line == "/model" {
        session.appendHistoryLines([
          "  Current Model: \(session.currentModelName)",
          "  Available Models: mock-local (testing)",
        ])
        continue
      }

      if line.hasPrefix("/model ") {
        let newModel = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        session.currentModelName = newModel
        client = createModel(named: newModel)
        loop = AgentLoop(context: context, registry: registry, client: client)
        session.appendHistory("✔ Switched to model: \(newModel)")
        continue
      }

      if line.hasPrefix("/reasoning ") || line.hasPrefix("/tier ") {
        let prefixLen = line.hasPrefix("/reasoning ") ? 11 : 6
        let newTier = String(line.dropFirst(prefixLen)).trimmingCharacters(in: .whitespaces)
        session.reasoningTier = newTier
        session.appendHistory("✔ Updated reasoning tier: \(newTier)")
        continue
      }

      if line == "help" || line == "/help" {
        session.appendHistoryLines([
          "  Perch AI Agent Harness:",
          "    Type tasks in natural language. The agent will call sandboxed tools.",
          "  Testing Scenarios with 'mock-local':",
          "    list                    - Trigger list_dir",
          "    view <path>             - Trigger view_file",
          "    write <path> <content>  - Trigger write_file",
          "    bash <command>          - Trigger sandboxed bash",
          "    test-escape-read        - Verify sandbox blocks reading ~/.bashrc",
          "    test-escape-write       - Verify sandbox blocks writing /etc/",
          "    test-traversal          - Verify traversal ../../ is rejected",
          "  Commands:",
          "    /model [name]           - View or switch active model",
          "    /reasoning [tier]       - Switch reasoning tier (e.g. low, high)",
          "    /help                   - Show this help",
          "    exit                    - Exit interactive mode",
        ])
        continue
      }

      do {
        _ = try await loop.runTurn(prompt: line) { event in
          switch event {
          case .toolCallStarted(let name, let summary):
            let s = PerchTheme.toolInvocationString(name: name, argumentSummary: summary)
            if isInteractive {
              session.appendHistory(s)
            } else {
              print(s)
            }

          case .toolCallFinished(let name, let success, let output, let durationMs):
            let formattedOutput: String
            if name == "list_dir" && success {
              formattedOutput = PerchTheme.formatListOutput(output)
            } else {
              formattedOutput = output
            }

            let statusLine =
              success
              ? PerchTheme.successString(elapsedMs: durationMs)
              : PerchTheme.errorString("Blocked or failed")

            if isInteractive {
              var linesToAdd: [String] = []
              if !formattedOutput.isEmpty {
                linesToAdd.append(contentsOf: formattedOutput.components(separatedBy: "\n"))
              }
              linesToAdd.append(statusLine)
              session.appendHistoryLines(linesToAdd)
            } else {
              if !formattedOutput.isEmpty {
                print(formattedOutput)
              }
              print(statusLine)
            }

          case .assistantMessage(let message):
            if isInteractive {
              var linesToAdd: [String] = [""]
              linesToAdd.append(contentsOf: message.components(separatedBy: "\n"))
              session.appendHistoryLines(linesToAdd)
            } else {
              print("\n" + message)
            }
          }
        }
      } catch {
        let errStr = PerchTheme.errorString("\(error)")
        if isInteractive {
          session.appendHistory(errStr)
        } else {
          print(errStr)
        }
      }
    }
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
