import ArgumentParser
import Foundation
import PerchCore

@main
struct PerchCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "perch",
    abstract:
      "Perch - Minimalist Sandboxed AI Coding Agent Harness (Swift Standard Library & Zero-Trust Defense)",
    version: "0.1.0",
    subcommands: [
      RunCommand.self,
      InteractiveCommand.self,
    ],
    defaultSubcommand: InteractiveCommand.self
  )
}

// MARK: - Common Options

struct CommonOptions: ParsableArguments {
  @Option(
    name: [.short, .customLong("workspace")],
    help: "Workspace directory path (sandbox strictly confines all actions inside)."
  )
  var workspace: String = FileManager.default.currentDirectoryPath

  @Option(
    name: [.customLong("model")],
    help: "Active model to use (default: 'mock-local' for testing, or models from models.json)."
  )
  var model: String = "mock-local"

  @Option(
    name: [.customLong("reasoning")],
    help: "Reasoning tier (e.g. low, standard, high)."
  )
  var reasoning: String = "standard"
}

// MARK: - Single-Turn Run Command

struct RunCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run",
    abstract: "Execute a single natural language task or prompt."
  )

  @OptionGroup var common: CommonOptions

  @Argument(parsing: .remaining, help: "Task prompt for the agent.")
  var prompt: [String]

  func run() async throws {
    let promptString = prompt.joined(separator: " ").trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard !promptString.isEmpty else {
      PerchTheme.printError("Please provide a prompt.")
      return
    }

    let workspaceURL = URL(fileURLWithPath: common.workspace)
      .standardizedFileURL.resolvingSymlinksInPath()
    let context = try ToolContext(workspaceURL: workspaceURL)
    let client = ModelRegistry.shared.createClient(named: common.model)
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)

    _ = try await loop.runTurn(prompt: promptString) { event in
      handleAgentEvent(event)
    }
  }
}

// MARK: - Interactive Mode State Manager

final class InteractiveSession: @unchecked Sendable {
  private(set) var history: [String] = []
  var inputHistory = SessionInputHistory()

  var currentModelName: String
  var reasoningTier: String
  let context: ToolContext
  let isInteractive: Bool
  var textInput = TextInputState()
  var commandMenu = CommandMenuState()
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

  func clearHistory() {
    lock.lock()
    history.removeAll()
    lock.unlock()
    render()
  }

  func recordInput(_ text: String) {
    lock.lock()
    inputHistory.recordInput(text)
    lock.unlock()
  }

  func historyPrevious(currentDraft: String) -> String? {
    lock.lock()
    defer { lock.unlock() }
    return inputHistory.historyPrevious(currentDraft: currentDraft)
  }

  func historyNext() -> String? {
    lock.lock()
    defer { lock.unlock() }
    return inputHistory.historyNext()
  }

  func render() {
    guard isInteractive else { return }
    lock.lock()
    let currentHistory = history
    let model = currentModelName
    let tier = reasoningTier
    let inputLines = textInput.lines
    let cursorLine = textInput.cursorLine
    let cursorCol = textInput.cursorCol
    let menu = commandMenu
    lock.unlock()

    PerchTheme.renderFullScreen(
      workspacePath: context.workspaceURL.path,
      sandboxName: context.sandboxProvider.name,
      modelName: model,
      reasoningTier: tier,
      history: currentHistory,
      inputLines: inputLines,
      cursorLine: cursorLine,
      cursorCol: cursorCol,
      commandMenu: menu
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

    // Populate dynamic model autocomplete items
    var modelItems: [PerchCommandItem] = []
    for summary in ModelRegistry.shared.availableModelSummaries {
      modelItems.append(
        PerchCommandItem(
          name: "/model \(summary.id)",
          description: summary.name,
          insertText: "/model \(summary.id)"
        ))
    }
    session.commandMenu.addCommands(modelItems)

    if isInteractive {
      TerminalWindow.enterAlternateScreen()
    }
    defer {
      if isInteractive {
        TerminalWindow.exitAlternateScreen()
      }
    }

    var client: any LLMClient = ModelRegistry.shared.createClient(named: session.currentModelName)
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

    let rawMode = TerminalRawMode()
    if isInteractive {
      rawMode.enable()
    }
    defer {
      if isInteractive {
        rawMode.disable()
      }
    }

    replLoop: while true {
      let rawSubmission: String

      if isInteractive {
        innerKeyLoop: while true {
          let key = TerminalKeyReader.readKey()
          switch key {
          case .char(let ch):
            session.textInput.insertCharacter(ch)
            session.commandMenu.update(query: session.textInput.currentLine)
            session.render()

          case .newline:
            // Option+Enter, Shift+Enter, Ctrl+J inserts a newline (input box expands upwards)
            session.textInput.insertNewline()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.render()

          case .backspace:
            session.textInput.deleteBackward()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.render()

          case .tab:
            // Tab autocompletes selected command from popup menu
            if session.commandMenu.isVisible, let selected = session.commandMenu.selectedCommand {
              session.textInput.setLine(selected.insertText)
              session.commandMenu.update(query: session.textInput.currentLine)
              session.render()
            }

          case .up:
            if session.commandMenu.isVisible {
              session.commandMenu.selectPrevious()
              session.render()
            } else if session.textInput.cursorLine == 0 {
              if let prevCommand = session.historyPrevious(
                currentDraft: session.textInput.fullText)
              {
                session.textInput.setLine(prevCommand)
                session.commandMenu.update(query: session.textInput.currentLine)
                session.render()
              }
            } else {
              session.textInput.moveCursorUp()
              session.render()
            }

          case .down:
            if session.commandMenu.isVisible {
              session.commandMenu.selectNext()
              session.render()
            } else if session.textInput.cursorLine == session.textInput.lineCount - 1 {
              if let nextCommand = session.historyNext() {
                session.textInput.setLine(nextCommand)
                session.commandMenu.update(query: session.textInput.currentLine)
                session.render()
              }
            } else {
              session.textInput.moveCursorDown()
              session.render()
            }

          case .left:
            session.textInput.moveCursorLeft()
            session.render()

          case .right:
            session.textInput.moveCursorRight()
            session.render()

          case .home:
            session.textInput.moveCursorHome()
            session.render()

          case .end:
            session.textInput.moveCursorEnd()
            session.render()

          case .escape:
            if session.commandMenu.isVisible {
              session.commandMenu.hide()
              session.render()
            }

          case .ctrlC:
            if !session.textInput.isEmpty {
              session.textInput.clear()
              session.commandMenu.hide()
              session.render()
            } else {
              break replLoop
            }

          case .ctrlD:
            if session.textInput.isEmpty {
              break replLoop
            }

          case .enter:
            // Trailing backslash acts as line continuation
            if session.textInput.currentLine.hasSuffix("\\") {
              session.textInput.deleteBackward()
              session.textInput.insertNewline()
              session.commandMenu.update(query: session.textInput.currentLine)
              session.render()
              continue
            }

            let submitted = session.textInput.fullText.trimmingCharacters(
              in: .whitespacesAndNewlines)
            session.recordInput(submitted)
            session.textInput.clear()
            session.commandMenu.hide()
            rawSubmission = submitted
            break innerKeyLoop

          case .unknown:
            break
          }
        }
      } else {
        print(PerchTheme.prompt, terminator: "")
        fflush(stdout)
        guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) else {
          break replLoop
        }
        rawSubmission = line
      }

      if rawSubmission.isEmpty {
        if isInteractive { session.render() }
        continue
      }

      if rawSubmission == "exit" || rawSubmission == "quit" || rawSubmission == "/exit"
        || rawSubmission == "/quit"
      {
        break replLoop
      }

      if rawSubmission == "/clear" || rawSubmission == "clear" {
        session.clearHistory()
        continue
      }

      // Add user input to history (handling multiline visually)
      let inputLines = rawSubmission.components(separatedBy: "\n")
      for (idx, inLine) in inputLines.enumerated() {
        let prefix = idx == 0 ? PerchTheme.prompt : "  "
        session.appendHistory(prefix + inLine)
      }

      if rawSubmission == "/model" {
        var lines: [String] = [
          "  Current Model: \(session.currentModelName)",
          "  Available Models:",
        ]
        for m in ModelRegistry.shared.availableModelSummaries {
          let marker = (m.id == session.currentModelName) ? "● " : "  "
          lines.append("    \(marker)\(m.id) (\(m.name))")
        }
        session.appendHistoryLines(lines)
        continue
      }

      if rawSubmission.hasPrefix("/model ") {
        let newModel = String(rawSubmission.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        session.currentModelName = newModel
        client = ModelRegistry.shared.createClient(named: newModel)
        loop = AgentLoop(context: context, registry: registry, client: client)
        session.appendHistory("✔ Switched to model: \(newModel)")
        continue
      }

      if rawSubmission.hasPrefix("/reasoning ") || rawSubmission.hasPrefix("/tier ") {
        let prefixLen = rawSubmission.hasPrefix("/reasoning ") ? 11 : 6
        let newTier = String(rawSubmission.dropFirst(prefixLen)).trimmingCharacters(
          in: .whitespaces)
        session.reasoningTier = newTier
        session.appendHistory("✔ Updated reasoning tier: \(newTier)")
        continue
      }

      if rawSubmission == "help" || rawSubmission == "/help" {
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
          "    /clear                  - Clear conversation history",
          "    /help                   - Show this help",
          "    exit                    - Exit interactive mode",
        ])
        continue
      }

      do {
        _ = try await loop.runTurn(prompt: rawSubmission) { event in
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
