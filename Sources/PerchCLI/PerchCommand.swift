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
    help: "Active model to use (default: loaded from settings.json or 'mock-local')."
  )
  var model: String?

  @Option(
    name: [.customLong("reasoning")],
    help: "Reasoning tier (default: loaded from settings.json or 'standard')."
  )
  var reasoning: String?

  @Flag(
    name: [.customLong("tracing")],
    help: "Enable verbose model request and response tracing."
  )
  var tracing: Bool = false

  @Flag(
    name: [.customLong("tokens")],
    help: "Display token usage statistics (in, out, cache) after each turn."
  )
  var tokens: Bool = false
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
    let settings = AgentSettings.load(workspaceURL: workspaceURL)

    let isTracing = common.tracing || (settings.enableTracing == true)
    let showTokens = common.tokens || (settings.showTokenUsage == true)
    let activeModel = common.model ?? settings.defaultModel ?? "mock-local"

    let traceLogger = TraceLogger(workspaceURL: workspaceURL, isEnabled: isTracing)
    if isTracing {
      print("✔ Tracing enabled: \(traceLogger.relativeLatestLogPath)")
    }

    let client = ModelRegistry.shared.createClient(
      named: activeModel, traceHandler: traceLogger.makeTraceHandler())
    let registry = ToolRegistry.createDefault()

    let agentsLoader = AgentsContextLoader(workspaceURL: workspaceURL)
    let agentsContext = agentsLoader.loadContext()
    let skillRegistry = SkillRegistry(workspaceURL: workspaceURL)

    var systemPrompts: [String] = []
    if let ag = agentsContext { systemPrompts.append(ag) }
    if !skillRegistry.systemPromptSummary.isEmpty {
      systemPrompts.append(skillRegistry.systemPromptSummary)
    }
    if let langPrompt = settings.languageInstruction {
      systemPrompts.append(langPrompt)
    }
    let combinedSystemPrompt = systemPrompts.isEmpty ? nil : systemPrompts.joined(separator: "\n\n")

    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      systemPrompt: combinedSystemPrompt
    )

    var isReadOnly = false
    var actualPrompt = promptString
    if actualPrompt.hasPrefix("/ask ") {
      isReadOnly = true
      actualPrompt = String(actualPrompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }

    do {
      _ = try await loop.runTurn(prompt: actualPrompt, isReadOnly: isReadOnly) { event in
        handleAgentEvent(event, isTokensEnabled: showTokens)
      }
    } catch {
      let friendly = FriendlyErrorFormatter.format(error)
      PerchTheme.printError(friendly)
    }
  }
}

// MARK: - Interactive Mode State Manager

final class InteractiveSession: @unchecked Sendable {
  var inputHistory = SessionInputHistory()
  var currentModelName: String
  var reasoningTier: String
  var isTracingEnabled: Bool {
    didSet {
      traceLogger.isEnabled = isTracingEnabled
    }
  }
  var isTokensEnabled: Bool
  var currentContextTokens: Int = 0
  var currentContextWindow: Int = 128_000
  var cumulativeTokens: TokenUsage = TokenUsage()
  let traceLogger: TraceLogger

  let context: ToolContext
  let isInteractive: Bool
  var textInput = TextInputState()
  var commandMenu = CommandMenuState()
  var promptState = PromptRenderState()
  var isExecuting: Bool = false
  var executionStatus: String? = nil
  private let lock = NSLock()

  init(
    context: ToolContext,
    model: String,
    reasoning: String,
    tracing: Bool,
    tokens: Bool,
    contextWindow: Int,
    isInteractive: Bool
  ) {
    self.context = context
    self.currentModelName = model
    self.reasoningTier = reasoning
    self.isTracingEnabled = tracing
    self.isTokensEnabled = tokens
    self.currentContextWindow = contextWindow
    self.isInteractive = isInteractive
    self.traceLogger = TraceLogger(workspaceURL: context.workspaceURL, isEnabled: tracing)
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

  func updateExecutionStatus(_ status: String) {
    lock.lock()
    guard isExecuting else {
      lock.unlock()
      return
    }
    executionStatus = status
    lock.unlock()
    renderPrompt()
  }

  func renderPrompt() {
    guard isInteractive else { return }
    lock.lock()
    let model = currentModelName
    let tier = reasoningTier
    let tracing = isTracingEnabled
    let ctxTokens = currentContextTokens
    let ctxWindow = currentContextWindow
    let inputLines = textInput.lines
    let cursorLine = textInput.cursorLine
    let cursorCol = textInput.cursorCol
    let menu = commandMenu
    let status = executionStatus
    lock.unlock()

    PerchTheme.renderPrompt(
      inputLines: inputLines,
      cursorLine: cursorLine,
      cursorCol: cursorCol,
      modelName: model,
      reasoningTier: tier,
      isTracing: tracing,
      contextUsedTokens: ctxTokens,
      contextWindow: ctxWindow,
      commandMenu: menu,
      executionStatus: status,
      state: &promptState
    )
  }

  func printAbovePrompt(_ text: String) {
    guard isInteractive else {
      print(text)
      return
    }
    lock.lock()
    defer { lock.unlock() }

    PerchTheme.clearPrompt(state: &promptState)
    print(text)

    let model = currentModelName
    let tier = reasoningTier
    let tracing = isTracingEnabled
    let ctxTokens = currentContextTokens
    let ctxWindow = currentContextWindow
    let inputLines = textInput.lines
    let cursorLine = textInput.cursorLine
    let cursorCol = textInput.cursorCol
    let menu = commandMenu
    let status = executionStatus

    PerchTheme.renderPrompt(
      inputLines: inputLines,
      cursorLine: cursorLine,
      cursorCol: cursorCol,
      modelName: model,
      reasoningTier: tier,
      isTracing: tracing,
      contextUsedTokens: ctxTokens,
      contextWindow: ctxWindow,
      commandMenu: menu,
      executionStatus: status,
      state: &promptState
    )
  }

  func clearPrompt() {
    guard isInteractive else { return }
    PerchTheme.clearPrompt(state: &promptState)
  }

  // MARK: - Last Tool Output Management (Ctrl+O expand/collapse)

  var lastToolName: String?
  var lastToolFullOutput: String?
  var lastToolCollapsedOutput: String?
  var lastToolStatusLine: String?
  var isLastOutputExpanded: Bool = false

  func recordToolOutput(
    name: String,
    fullOutput: String,
    collapsedOutput: String,
    statusLine: String
  ) {
    lock.lock()
    defer { lock.unlock() }
    self.lastToolName = name
    self.lastToolFullOutput = fullOutput
    self.lastToolCollapsedOutput = collapsedOutput
    self.lastToolStatusLine = statusLine
    self.isLastOutputExpanded = false
  }

  func toggleLastOutputExpansion() {
    lock.lock()
    guard let full = lastToolFullOutput, !full.isEmpty else {
      lock.unlock()
      return
    }
    let name = lastToolName ?? "tool"
    isLastOutputExpanded.toggle()
    let expanded = isLastOutputExpanded
    lock.unlock()

    if expanded {
      let banner =
        "┌── [展開工具輸出: \(name)] (按 Ctrl+O 可收合) ".bold.cyan
        + String(repeating: "─", count: 20).cyan
      let footer = "└".cyan + String(repeating: "─", count: 40).cyan
      printAbovePrompt("\(banner)\n\(full)\n\(footer)")
    } else {
      let notice = "✔ [已收合最後工具輸出 (按 Ctrl+O 可再次展開)]".dim
      printAbovePrompt(notice)
    }
  }

  // MARK: - Model Switching (Ctrl+P cycle)

  func cycleNextModel(
    activeClient: inout (any LLMClient),
    loop: inout AgentLoop,
    combinedSystemPrompt: String?
  ) {
    let summaries = ModelRegistry.shared.availableModelSummaries
    guard !summaries.isEmpty else { return }

    lock.lock()
    let currentIdx = summaries.firstIndex(where: { $0.id == currentModelName }) ?? -1
    let nextIdx = (currentIdx + 1) % summaries.count
    let newModel = summaries[nextIdx].id
    currentModelName = newModel
    lock.unlock()

    let newClient = ModelRegistry.shared.createClient(
      named: newModel,
      traceHandler: traceLogger.makeTraceHandler()
    )
    activeClient = newClient

    lock.lock()
    currentContextWindow = newClient.contextWindow
    lock.unlock()

    loop = AgentLoop(
      context: context,
      registry: loop.registry,
      client: newClient,
      systemPrompt: combinedSystemPrompt
    )
    renderPrompt()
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
    let settings = AgentSettings.load(workspaceURL: workspaceURL)

    let isTracing = common.tracing || (settings.enableTracing == true)
    let showTokens = common.tokens || (settings.showTokenUsage == true)
    let activeModel = common.model ?? settings.defaultModel ?? "mock-local"
    let activeReasoning = common.reasoning ?? settings.reasoningTier ?? "standard"

    let session = InteractiveSession(
      context: context,
      model: activeModel,
      reasoning: activeReasoning,
      tracing: isTracing,
      tokens: showTokens,
      contextWindow: 128_000,
      isInteractive: isInteractive
    )

    let client = ModelRegistry.shared.createClient(
      named: activeModel,
      traceHandler: session.traceLogger.makeTraceHandler()
    )
    session.currentContextWindow = client.contextWindow

    // Populate dynamic model autocomplete items
    var modelItems: [PerchCommandItem] = []
    for summary in ModelRegistry.shared.availableModelSummaries {
      modelItems.append(
        PerchCommandItem(
          name: "/model \(summary.id)",
          description: "\(summary.name) (\(summary.contextWindow.formatTokenCount) ctx)",
          insertText: "/model \(summary.id)"
        ))
    }
    session.commandMenu.addCommands(modelItems)

    // Load AGENTS.md, Skills, and Settings language preference
    let agentsLoader = AgentsContextLoader(workspaceURL: workspaceURL)
    let agentsContext = agentsLoader.loadContext()
    let skillRegistry = SkillRegistry(workspaceURL: workspaceURL)

    var systemPrompts: [String] = []
    if let ag = agentsContext { systemPrompts.append(ag) }
    if !skillRegistry.systemPromptSummary.isEmpty {
      systemPrompts.append(skillRegistry.systemPromptSummary)
    }
    if let langPrompt = settings.languageInstruction {
      systemPrompts.append(langPrompt)
    }
    let combinedSystemPrompt = systemPrompts.isEmpty ? nil : systemPrompts.joined(separator: "\n\n")

    var skillItems: [PerchCommandItem] = []
    for skill in skillRegistry.loadedSkills {
      skillItems.append(
        PerchCommandItem(
          name: "/skill \(skill.name)",
          description: skill.description,
          insertText: "/skill \(skill.name)"
        ))
    }
    session.commandMenu.addCommands(skillItems)

    let registry = ToolRegistry.createDefault()
    var activeClient: any LLMClient = client
    var loop = AgentLoop(
      context: context,
      registry: registry,
      client: activeClient,
      systemPrompt: combinedSystemPrompt
    )

    PerchTheme.printHeader(
      workspacePath: context.workspaceURL.path,
      sandboxName: context.sandboxProvider.name
    )
    if agentsContext != nil {
      print("  [Loaded AGENTS.md project instructions]".bold.green)
    }
    if !skillRegistry.loadedSkills.isEmpty {
      print("  [Loaded \(skillRegistry.loadedSkills.count) skills]".bold.cyan)
    }
    if let lang = settings.language {
      print("  [Preferred language: \(lang)]".bold.magenta)
    }

    if isInteractive {
      let (rows, _) = TerminalWindow.size()
      var headerRows = 5
      if agentsContext != nil { headerRows += 1 }
      if !skillRegistry.loadedSkills.isEmpty { headerRows += 1 }
      if settings.language != nil { headerRows += 1 }
      let initialPadding = max(0, rows - headerRows - 4)
      for _ in 0..<initialPadding {
        print()
      }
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

    if isInteractive {
      session.renderPrompt()
    }

    let onTickHandler: (@Sendable (String) -> Void)? =
      isInteractive
      ? { @Sendable [weak session] tickStr in
        session?.updateExecutionStatus(tickStr)
      } : nil

    let spinner = TerminalSpinner(
      message: "Thinking...",
      onTick: onTickHandler
    )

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
            session.textInput.insertNewline()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.renderPrompt()

          case .backspace:
            session.textInput.deleteBackward()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.renderPrompt()

          case .tab:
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

          case .ctrlU:
            session.textInput.deleteCurrentLine()
            session.commandMenu.update(query: session.textInput.currentLine)
            session.renderPrompt()

          case .ctrlP:
            session.cycleNextModel(
              activeClient: &activeClient,
              loop: &loop,
              combinedSystemPrompt: combinedSystemPrompt
            )

          case .ctrlO:
            session.toggleLastOutputExpansion()

          case .enter:
            if session.textInput.currentLine.hasSuffix("\\") {
              session.textInput.deleteBackward()
              session.textInput.insertNewline()
              session.commandMenu.update(query: session.textInput.currentLine)
              session.renderPrompt()
              continue
            }

            var submitted = session.textInput.fullText.trimmingCharacters(
              in: .whitespacesAndNewlines)

            // 若目前選單正在顯示且選中了某項指令，直接以選中的指令內容作為輸入
            if session.commandMenu.isVisible, let selected = session.commandMenu.selectedCommand {
              if submitted == "/" || submitted == "/model" || submitted == "/tracing"
                || submitted == "/tokens" || submitted == "/reasoning"
                || submitted.hasPrefix("/model ")
              {
                submitted = selected.insertText.trimmingCharacters(in: .whitespacesAndNewlines)
              }
            }

            // 針對單純切換設定且不需要滾動畫面的 Command（如 /model <name>, /reasoning <tier>, /tracing on/off, /tokens on/off）：
            // 原地更新狀態與 Status Bar，不清除整個終端機提示區塊，避免輸入框向上跳行！
            if submitted.hasPrefix("/model ") {
              let newModel = String(submitted.dropFirst(7)).trimmingCharacters(in: .whitespaces)
              if !newModel.isEmpty {
                session.currentModelName = newModel
                activeClient = ModelRegistry.shared.createClient(
                  named: newModel,
                  traceHandler: session.traceLogger.makeTraceHandler()
                )
                session.currentContextWindow = activeClient.contextWindow
                loop = AgentLoop(
                  context: context,
                  registry: registry,
                  client: activeClient,
                  systemPrompt: combinedSystemPrompt
                )
                session.recordInput(submitted)
                session.textInput.clear()
                session.commandMenu.hide()
                session.renderPrompt()
                continue
              }
            }

            if submitted.hasPrefix("/reasoning ") || submitted.hasPrefix("/tier ") {
              let prefixLen = submitted.hasPrefix("/reasoning ") ? 11 : 6
              let newTier = String(submitted.dropFirst(prefixLen)).trimmingCharacters(
                in: .whitespaces)
              if !newTier.isEmpty {
                session.reasoningTier = newTier
                session.recordInput(submitted)
                session.textInput.clear()
                session.commandMenu.hide()
                session.renderPrompt()
                continue
              }
            }

            if submitted == "/tracing on" || submitted == "/trace on" {
              session.isTracingEnabled = true
              session.recordInput(submitted)
              session.textInput.clear()
              session.commandMenu.hide()
              session.renderPrompt()
              continue
            }

            if submitted == "/tracing off" || submitted == "/trace off" {
              session.isTracingEnabled = false
              session.recordInput(submitted)
              session.textInput.clear()
              session.commandMenu.hide()
              session.renderPrompt()
              continue
            }

            if submitted == "/tokens on" || submitted == "/usage on" {
              session.isTokensEnabled = true
              session.recordInput(submitted)
              session.textInput.clear()
              session.commandMenu.hide()
              session.renderPrompt()
              continue
            }

            if submitted == "/tokens off" || submitted == "/usage off" {
              session.isTokensEnabled = false
              session.recordInput(submitted)
              session.textInput.clear()
              session.commandMenu.hide()
              session.renderPrompt()
              continue
            }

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
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "exit" || rawSubmission == "quit" || rawSubmission == "/exit"
        || rawSubmission == "/quit"
      {
        break replLoop
      }

      // Print user prompt (僅在提交實際任務或 /ask 模式時回顯，Slash 命令不在歷史輸出中重複印出)
      if !rawSubmission.hasPrefix("/") || rawSubmission.hasPrefix("/ask") {
        let inputLines = rawSubmission.components(separatedBy: "\n")
        var echoedLines: [String] = []
        for (idx, inLine) in inputLines.enumerated() {
          let prefix = idx == 0 ? PerchTheme.prompt : "  "
          echoedLines.append(prefix + inLine)
        }
        session.printAbovePrompt(echoedLines.joined(separator: "\n"))
      }

      // Check for /ask mode
      var isReadOnly = false
      var turnPrompt = rawSubmission
      if turnPrompt == "/ask" {
        print(
          "  Usage: /ask <question> - Ask a question about the workspace without modifying any files (read-only mode)."
        )
        if isInteractive { session.renderPrompt() }
        continue
      }
      if turnPrompt.hasPrefix("/ask ") {
        isReadOnly = true
        turnPrompt = String(turnPrompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        print("  [Read-Only Mode (/ask): File modifications are strictly disabled]".dim.yellow)
      }

      if rawSubmission == "/clear" || rawSubmission == "clear" {
        print("\u{001B}[2J\u{001B}[H", terminator: "")
        PerchTheme.printHeader(
          workspacePath: context.workspaceURL.path,
          sandboxName: context.sandboxProvider.name
        )
        if agentsContext != nil {
          print("  [Loaded AGENTS.md project instructions]".bold.green)
        }
        if !skillRegistry.loadedSkills.isEmpty {
          print("  [Loaded \(skillRegistry.loadedSkills.count) skills]".bold.cyan)
        }
        if isInteractive {
          let (rows, _) = TerminalWindow.size()
          var headerRows = 5
          if agentsContext != nil { headerRows += 1 }
          if !skillRegistry.loadedSkills.isEmpty { headerRows += 1 }
          let initialPadding = max(0, rows - headerRows - 4)
          for _ in 0..<initialPadding {
            print()
          }
          session.renderPrompt()
        }
        continue
      }

      if rawSubmission == "/skills" || rawSubmission == "/skills list" {
        print(SkillRegistry.formatSkillsList(skillRegistry.loadedSkills))
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission.hasPrefix("/skill ") {
        let skillName = String(rawSubmission.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        if let match = skillRegistry.loadedSkills.first(where: { $0.name == skillName }) {
          let scope = match.isProjectScope ? "project" : "global"
          print("── Skill: \(match.name) [\(scope)] ──".bold.cyan)
          print(MarkdownRenderer.render(match.content))
        } else {
          print("  Skill '\(skillName)' not found. Use /skills to view loaded skills.".red)
        }
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tokens" || rawSubmission == "/usage" {
        print(
          "  Token Tracking: "
            + (session.isTokensEnabled ? "ON".bold.green : "OFF".bold.red))
        print("  Cumulative Session Usage:")
        print("    Input Tokens:      \(session.cumulativeTokens.promptTokens)")
        let cacheRate = String(format: "%.1f", session.cumulativeTokens.cacheHitRate)
        print(
          "    Cached Tokens:     \(session.cumulativeTokens.cachedTokens) (\(cacheRate)% hit rate)"
        )
        print("    Output Tokens:     \(session.cumulativeTokens.completionTokens)")
        print("    Total Tokens:      \(session.cumulativeTokens.totalTokens)")
        print("  Use '/tokens on' or '/tokens off' to toggle turn summaries.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tokens on" || rawSubmission == "/usage on" {
        session.isTokensEnabled = true
        print("✔ Token tracking enabled. Turn-by-turn metrics will be displayed.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tokens off" || rawSubmission == "/usage off" {
        session.isTokensEnabled = false
        print("✔ Token tracking disabled.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tracing" || rawSubmission == "/trace" {
        let status = session.isTracingEnabled ? "ON".bold.green : "OFF".bold.red
        print("  Tracing:        \(status)")
        print("  Log File:       \(session.traceLogger.relativeLatestLogPath.bold.cyan)")
        print("  Session Log:    \(session.traceLogger.sessionLogURL.lastPathComponent.dim)")
        print("  Logged Events:  \(session.traceLogger.entryCount)")
        print("  Use '/tracing on' or '/tracing off' to toggle.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tracing on" || rawSubmission == "/trace on" {
        session.isTracingEnabled = true
        print(
          "✔ Tracing enabled. Logging model interactions to \(session.traceLogger.relativeLatestLogPath)"
        )
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/tracing off" || rawSubmission == "/trace off" {
        session.isTracingEnabled = false
        print("✔ Tracing disabled.")
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission == "/model" {
        print(
          "  Current Model: \(session.currentModelName) (\(session.currentContextWindow.formatTokenCount) ctx)"
        )
        print("  Available Models:")
        for m in ModelRegistry.shared.availableModelSummaries {
          let marker = (m.id == session.currentModelName) ? "● " : "  "
          print("    \(marker)\(m.id) (\(m.name), \(m.contextWindow.formatTokenCount) ctx)")
        }
        if isInteractive { session.renderPrompt() }
        continue
      }

      if rawSubmission.hasPrefix("/model ") {
        let newModel = String(rawSubmission.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        session.currentModelName = newModel
        activeClient = ModelRegistry.shared.createClient(
          named: newModel,
          traceHandler: session.traceLogger.makeTraceHandler()
        )
        session.currentContextWindow = activeClient.contextWindow
        loop = AgentLoop(
          context: context,
          registry: registry,
          client: activeClient,
          systemPrompt: combinedSystemPrompt
        )
        print(
          "✔ Switched to model: \(newModel) (\(activeClient.contextWindow.formatTokenCount) ctx)")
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
              /ask <question>         - Ask about codebase in read-only mode (no file edits)
              /model [name]           - View or switch active model (or press Ctrl+P)
              /reasoning [tier]       - Switch reasoning tier (e.g. low, standard, high)
              /skills                 - List all loaded project and global skills
              /skill <name>           - Inspect instructions of a specific skill
              /tokens [on/off]        - Inspect and toggle token usage statistics
              /tracing [on/off]       - Inspect harness <-> model communication
              /clear                  - Clear terminal screen
              /help                   - Show this help
              exit                    - Exit interactive mode
            Shortcuts:
              Ctrl+P                  - Cycle through available models
              Ctrl+U                  - Delete current line
              Ctrl+O                  - Expand or collapse last tool output
              Ctrl+C / Ctrl+D         - Interrupt running task or exit
          """)
        if isInteractive { session.renderPrompt() }
        continue
      }

      let readOnlyMode = isReadOnly
      session.isExecuting = true
      let initialStatus = readOnlyMode ? "Reading workspace (/ask)..." : "Thinking..."
      session.executionStatus = initialStatus
      session.renderPrompt()
      spinner.start(message: initialStatus)

      do {
        _ = try await loop.runTurn(prompt: turnPrompt, isReadOnly: readOnlyMode) { event in
          switch event {
          case .modelThinkingStarted:
            let msg = readOnlyMode ? "Reading workspace (/ask)..." : "Thinking..."
            spinner.updateMessage(msg)

          case .modelThinkingFinished:
            break

          case .usageRecorded(let usage):
            session.currentContextTokens = usage.totalTokens
            session.cumulativeTokens = session.cumulativeTokens + usage
            if session.isTokensEnabled {
              session.printAbovePrompt(PerchTheme.tokenSummaryString(usage))
            }

          case .toolCallStarted(let name, let summary):
            spinner.updateMessage("Running \(name)...")
            let s = PerchTheme.toolInvocationString(name: name, argumentSummary: summary)
            session.printAbovePrompt(s)

          case .toolCallFinished(let name, let success, let output, let durationMs, let isFullRead):
            let statusLine =
              success
              ? PerchTheme.successString(elapsedMs: durationMs)
              : PerchTheme.errorString("Blocked or failed")

            if (name == "read" || name == "view_file") && isFullRead && success {
              // 4. Read tool 如果是直接讀取一整份檔案的話就不要印在畫面上了
              let lineCount = output.components(separatedBy: "\n").count
              let summaryNotice =
                "  [已讀取完整檔案，共 \(lineCount) 行，內容已交付模型 (按 Ctrl+O 可檢視全文)]".dim
              let toolBlock = summaryNotice + "\n" + statusLine
              session.recordToolOutput(
                name: name,
                fullOutput: output,
                collapsedOutput: summaryNotice,
                statusLine: statusLine
              )
              session.printAbovePrompt(toolBlock)
            } else {
              // 5. 每個工具的輸出 10 行左右就好，且最後一次的輸出可以透過 ctrl+o 展開或收合
              let allLines = output.components(separatedBy: "\n")
              let collapsedOutput: String
              if allLines.count > 10 {
                let first10 = allLines.prefix(10).joined(separator: "\n")
                let remaining = allLines.count - 10
                collapsedOutput =
                  first10 + "\n  ... [其餘 \(remaining) 行已收合，按 Ctrl+O 展開/收合完整輸出]".dim
              } else {
                collapsedOutput = output
              }

              let toolBlock: String
              if !collapsedOutput.isEmpty {
                toolBlock = collapsedOutput + "\n" + statusLine
              } else {
                toolBlock = statusLine
              }

              session.recordToolOutput(
                name: name,
                fullOutput: output,
                collapsedOutput: collapsedOutput,
                statusLine: statusLine
              )
              session.printAbovePrompt(toolBlock)
            }
            spinner.updateMessage("Thinking...")

          case .assistantMessage(let message):
            let rendered = MarkdownRenderer.render(message)
            session.printAbovePrompt("\n" + rendered)

          case .modelRetry(let attempt, let maxRetries, let reason):
            session.traceLogger.logRetry(
              model: session.currentModelName,
              attempt: attempt,
              maxRetries: maxRetries,
              reason: reason
            )
            spinner.updateMessage("\(reason)，正在重試 (第 \(attempt)/\(maxRetries) 次)...")
          }
        }
      } catch {
        spinner.stop()
        session.isExecuting = false
        session.executionStatus = nil
        let friendly = FriendlyErrorFormatter.format(error)
        session.printAbovePrompt(PerchTheme.errorString(friendly))
      }

      spinner.stop()
      session.isExecuting = false
      session.executionStatus = nil
      if isInteractive {
        session.renderPrompt()
      }
    }
  }
}

// MARK: - Helpers

private func handleAgentEvent(_ event: AgentEvent, isTokensEnabled: Bool = false) {
  switch event {
  case .modelThinkingStarted, .modelThinkingFinished:
    break

  case .usageRecorded(let usage):
    if isTokensEnabled {
      print(PerchTheme.tokenSummaryString(usage))
    }

  case .toolCallStarted(let name, let summary):
    PerchTheme.printToolInvocation(name: name, argumentSummary: summary)

  case .toolCallFinished(let name, let success, let output, let durationMs, let isFullRead):
    if (name == "read" || name == "view_file") && isFullRead && success {
      let lineCount = output.components(separatedBy: "\n").count
      print("  [已讀取完整檔案，共 \(lineCount) 行]".dim)
    } else {
      let allLines = output.components(separatedBy: "\n")
      if allLines.count > 10 {
        let first10 = allLines.prefix(10).joined(separator: "\n")
        let remaining = allLines.count - 10
        print(first10)
        print("  ... [其餘 \(remaining) 行已收合]".dim)
      } else if !output.isEmpty {
        print(output)
      }
    }

    if success {
      PerchTheme.printSuccess(elapsedMs: durationMs)
    } else {
      PerchTheme.printError("Blocked or failed")
    }

  case .assistantMessage(let message):
    let rendered = MarkdownRenderer.render(message)
    print("\n" + rendered)

  case .modelRetry(let attempt, let maxRetries, let reason):
    print("  [Perch] \(reason)，正在重試 (第 \(attempt)/\(maxRetries) 次)...".yellow)
  }
}
