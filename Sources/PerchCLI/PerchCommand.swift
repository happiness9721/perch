import ArgumentParser
import Foundation
import PerchCore

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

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

  @Flag(
    name: [.customLong("tracing")],
    help: "Enable verbose model request and response tracing."
  )
  var tracing: Bool = false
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
    setlocale(LC_ALL, "")

    let promptString = prompt.joined(separator: " ").trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard !promptString.isEmpty else {
      PerchTheme.printError("Please provide a prompt.")
      return
    }

    let workspaceURL = URL(fileURLWithPath: common.workspace)
      .standardizedFileURL.resolvingSymlinksInPath()
    let context = try ToolContext(workspaceURL: workspaceURL)

    let traceHandler: (@Sendable (String, String) -> Void)? =
      common.tracing
      ? { @Sendable (title: String, content: String) in
        print(PerchTheme.formatTraceBox(title: title, content: content))
      }
      : nil

    let client = ModelRegistry.shared.createClient(named: common.model, traceHandler: traceHandler)
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)

    _ = try await loop.runTurn(prompt: promptString) { event in
      handleAgentEvent(event)
    }
  }
}

// MARK: - Interactive Mode State Manager

final class InteractiveSession: @unchecked Sendable {
  var inputHistory = SessionInputHistory()
  var currentModelName: String
  var reasoningTier: String
  var isTracingEnabled: Bool
  let context: ToolContext
  let isInteractive: Bool
  var textInput = TextInputState()
  var commandMenu = CommandMenuState()
  var promptState = PromptRenderState()
  private let lock = NSLock()

  init(
    context: ToolContext,
    model: String,
    reasoning: String,
    tracing: Bool,
    isInteractive: Bool
  ) {
    self.context = context
    self.currentModelName = model
    self.reasoningTier = reasoning
    self.isTracingEnabled = tracing
    self.isInteractive = isInteractive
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

  func renderPrompt() {
    guard isInteractive else { return }
    lock.lock()
    let model = currentModelName
    let tier = reasoningTier
    let tracing = isTracingEnabled
    let inputLines = textInput.lines
    let cursorLine = textInput.cursorLine
    let cursorCol = textInput.cursorCol
    let menu = commandMenu
    lock.unlock()

    PerchTheme.renderPrompt(
      inputLines: inputLines,
      cursorLine: cursorLine,
      cursorCol: cursorCol,
      modelName: model,
      reasoningTier: tier,
      isTracing: tracing,
      commandMenu: menu,
      state: &promptState
    )
  }

  func clearPrompt() {
    guard isInteractive else { return }
    PerchTheme.clearPrompt(state: &promptState)
  }
}

// MARK: - Interactive Mode (REPL)

struct InteractiveCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "interactive",
    abstract: "Start interactive agent conversation in terminal."
  )

  @OptionGroup var common: CommonOptions

  func run() async throws {
    setlocale(LC_ALL, "")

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
      tracing: common.tracing,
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

    func makeTraceHandler() -> (@Sendable (String, String) -> Void)? {
      guard session.isTracingEnabled else { return nil }
      return { @Sendable (title: String, content: String) in
        print(PerchTheme.formatTraceBox(title: title, content: content))
      }
    }

    var client: any LLMClient = ModelRegistry.shared.createClient(
      named: session.currentModelName, traceHandler: makeTraceHandler())
    let registry = ToolRegistry.createDefault()
    var loop = AgentLoop(context: context, registry: registry, client: client)

    // Print Header once into regular terminal stream (scrolls up naturally with conversation)
    PerchTheme.printHeader(
      workspacePath: context.workspaceURL.path,
      sandboxName: context.sandboxProvider.name
    )

    let rawMode = TerminalRawMode()
    if isInteractive {
      rawMode.enable()
    }
    defer {
      if isInteractive {
        rawMode.disable()
      }
    }

    if isInteractive {
      session.renderPrompt()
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
            session.renderPrompt()

          case .newline:
            // Option+Enter, Shift+Enter, Ctrl+J inserts a newline (input box expands upwards)
            session.textInput.insertNewline()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.renderPrompt()

          case .backspace:
            session.textInput.deleteBackward()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.renderPrompt()

          case .tab:
            // Tab autocompletes selected command from popup menu
            if session.commandMenu.isVisible, let selected = session.commandMenu.selectedCommand {
              session.textInput.setLine(selected.insertText)
              session.commandMenu.update(query: session.textInput.currentLine)
              session.renderPrompt()
            }

          case .up:
            if session.commandMenu.isVisible {
              session.commandMenu.selectPrevious()
              session.renderPrompt()
            } else if session.textInput.cursorLine == 0 {
              if let prevCommand = session.historyPrevious(
                currentDraft: session.textInput.fullText)
              {
                session.textInput.setLine(prevCommand)
                session.commandMenu.update(query: session.textInput.currentLine)
                session.renderPrompt()
              }
            } else {
              session.textInput.moveCursorUp()
              session.renderPrompt()
            }

          case .down:
            if session.commandMenu.isVisible {
              session.commandMenu.selectNext()
              session.renderPrompt()
            } else if session.textInput.cursorLine == session.textInput.lineCount - 1 {
              if let nextCommand = session.historyNext() {
                session.textInput.setLine(nextCommand)
                session.commandMenu.update(query: session.textInput.currentLine)
                session.renderPrompt()
              }
            } else {
              session.textInput.moveCursorDown()
              session.renderPrompt()
            }

          case .left:
            session.textInput.moveCursorLeft()
            session.renderPrompt()

          case .right:
            session.textInput.moveCursorRight()
            session.renderPrompt()

          case .home:
            session.textInput.moveCursorHome()
            session.renderPrompt()

          case .end:
            session.textInput.moveCursorEnd()
            session.renderPrompt()

          case .escape:
            if session.commandMenu.isVisible {
              session.commandMenu.hide()
              session.renderPrompt()
            }

          case .ctrlC:
            if !session.textInput.isEmpty {
              session.textInput.clear()
              session.commandMenu.hide()
              session.renderPrompt()
            } else {
              session.clearPrompt()
              break replLoop
            }

          case .ctrlD:
            if session.textInput.isEmpty {
              session.clearPrompt()
              break replLoop
            }

          case .enter:
            // Trailing backslash acts as line continuation
            if session.textInput.currentLine.hasSuffix("\\") {
              session.textInput.deleteBackward()
              session.textInput.insertNewline()
              session.commandMenu.update(query: session.textInput.currentLine)
              session.renderPrompt()
              continue
            }

            let submitted = session.textInput.fullText.trimmingCharacters(
              in: .whitespacesAndNewlines)
            session.recordInput(submitted)
            session.textInput.clear()
            session.commandMenu.hide()
            session.clearPrompt()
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
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "exit" || rawSubmission == "quit" || rawSubmission == "/exit"
        || rawSubmission == "/quit"
      {
        break replLoop
      }

      // Print user submitted prompt into stream
      let inputLines = rawSubmission.components(separatedBy: "\n")
      for (idx, inLine) in inputLines.enumerated() {
        let prefix = idx == 0 ? PerchTheme.prompt : "  "
        print(prefix + inLine)
      }

      // Handle slash commands
      if rawSubmission == "/clear" || rawSubmission == "clear" {
        print("\u{001B}[2J\u{001B}[H", terminator: "")
        PerchTheme.printHeader(
          workspacePath: context.workspaceURL.path,
          sandboxName: context.sandboxProvider.name
        )
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tracing" || rawSubmission == "/trace" {
        print(
          "  Tracing is currently: "
            + (session.isTracingEnabled ? "ON".bold.green : "OFF".bold.red)
            + ". Use '/tracing on' or '/tracing off' to toggle.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tracing on" || rawSubmission == "/trace on" {
        session.isTracingEnabled = true
        client = ModelRegistry.shared.createClient(
          named: session.currentModelName, traceHandler: makeTraceHandler())
        loop = AgentLoop(context: context, registry: registry, client: client)
        print("✔ Tracing enabled. Model requests & responses will be displayed.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tracing off" || rawSubmission == "/trace off" {
        session.isTracingEnabled = false
        client = ModelRegistry.shared.createClient(
          named: session.currentModelName, traceHandler: nil)
        loop = AgentLoop(context: context, registry: registry, client: client)
        print("✔ Tracing disabled.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/model" {
        print("  Current Model: \(session.currentModelName)")
        print("  Available Models:")
        for m in ModelRegistry.shared.availableModelSummaries {
          let marker = (m.id == session.currentModelName) ? "● " : "  "
          print("    \(marker)\(m.id) (\(m.name))")
        }
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission.hasPrefix("/model ") {
        let newModel = String(rawSubmission.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        session.currentModelName = newModel
        client = ModelRegistry.shared.createClient(
          named: newModel, traceHandler: makeTraceHandler())
        loop = AgentLoop(context: context, registry: registry, client: client)
        print("✔ Switched to model: \(newModel)")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission.hasPrefix("/reasoning ") || rawSubmission.hasPrefix("/tier ") {
        let prefixLen = rawSubmission.hasPrefix("/reasoning ") ? 11 : 6
        let newTier = String(rawSubmission.dropFirst(prefixLen)).trimmingCharacters(
          in: .whitespaces)
        session.reasoningTier = newTier
        print("✔ Updated reasoning tier: \(newTier)")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "help" || rawSubmission == "/help" {
        print(
          """
            Perch AI Agent Harness:
              Type tasks in natural language. The agent will call sandboxed tools.
            Commands:
              /model [name]           - View or switch active model
              /reasoning [tier]       - Switch reasoning tier (e.g. low, standard, high)
              /tracing [on/off]       - Inspect harness <-> model communication
              /clear                  - Clear terminal screen
              /help                   - Show this help
              exit                    - Exit interactive mode
          """)
        if isInteractive { session.renderPrompt() }
        continue
      }

      do {
        _ = try await loop.runTurn(prompt: rawSubmission) { event in
          switch event {
          case .toolCallStarted(let name, let summary):
            let s = PerchTheme.toolInvocationString(name: name, argumentSummary: summary)
            print(s)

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

            if !formattedOutput.isEmpty {
              print(formattedOutput)
            }
            print(statusLine)

          case .assistantMessage(let message):
            print("\n" + message)
          }
        }
      } catch {
        print(PerchTheme.errorString("\(error)"))
      }

      if isInteractive {
        session.renderPrompt()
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
