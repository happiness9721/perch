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

  @Flag(
    name: [.customShort("r"), .customLong("resume")],
    help: "Resume the latest conversation session in this workspace."
  )
  var resume: Bool = false

  @Option(
    name: [.customLong("session"), .customLong("resume-id")],
    help: "Resume a specific conversation session by ID."
  )
  var sessionId: String?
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
    let settings = AgentSettings.load(workspaceURL: workspaceURL)

    let isTracing = common.tracing || (settings.enableTracing == true)
    let isDebugLog = common.tracing || (settings.enableDebugLog == true)
    let showTokens = common.tokens || (settings.showTokenUsage == true)
    let showCompletionSound = settings.enableTaskCompletionSound == true
    let useSandboxedBash = settings.enableSandboxedBash != false
    let defaultCandidate: String?
    if let defaultModel = settings.defaultModel {
      if let enabled = settings.enabledModels, !enabled.isEmpty {
        if enabled.contains(where: { $0.caseInsensitiveCompare(defaultModel) == .orderedSame }) {
          defaultCandidate = defaultModel
        } else {
          defaultCandidate = enabled.first
        }
      } else {
        defaultCandidate = defaultModel
      }
    } else {
      defaultCandidate = settings.enabledModels?.first
    }
    let activeModel = common.model ?? defaultCandidate ?? "mock-local"

    let traceLogger = TraceLogger(workspaceURL: workspaceURL, isEnabled: isTracing)
    let debugLogger = DebugLogger(workspaceURL: workspaceURL, isEnabled: isDebugLog)
    let skillRegistry = SkillRegistry(workspaceURL: workspaceURL)
    let context = try ToolContext(
      workspaceURL: workspaceURL,
      useSandboxedBash: useSandboxedBash,
      debugLogger: debugLogger,
      skillRegistry: skillRegistry
    )
    if isTracing {
      print("✔ Tracing enabled: \(traceLogger.relativeLatestLogPath)")
    }
    if isDebugLog {
      print("✔ Debug log enabled: \(debugLogger.relativeLatestLogPath)")
    }

    let client = ModelRegistry.shared.createClient(
      named: activeModel, traceHandler: traceLogger.makeTraceHandler())

    let mcpResolution = MCPConfigurationLoader.load(workspaceURL: workspaceURL)
    for untrusted in mcpResolution.untrustedWorkspaceConfigs {
      print(
        "  ⚠ Skipping untrusted workspace MCP config '\(untrusted.configFileURL.lastPathComponent)' (run interactive mode to review & trust)."
          .yellow)
    }
    let mcpManager = MCPManager()
    let mcpTools = await mcpManager.startServers(
      servers: mcpResolution.trustedServers,
      debugLogger: debugLogger
    )
    let registry = ToolRegistry.createDefault(
      additionalTools: ToolRegistry.defaultInteractiveTools + mcpTools)

    let agentsLoader = AgentsContextLoader(workspaceURL: workspaceURL)
    let agentsContext = agentsLoader.loadContext()

    var systemPrompts = InteractiveSession.buildBaseSystemPrompts(
      agentsContext: agentsContext,
      skillRegistry: skillRegistry,
      mcpTools: mcpTools
    )
    if let langPrompt = settings.languageInstruction {
      systemPrompts.append(langPrompt)
    }
    let combinedSystemPrompt = systemPrompts.isEmpty ? nil : systemPrompts.joined(separator: "\n\n")

    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      debugLogger: debugLogger,
      systemPrompt: combinedSystemPrompt
    )

    var isReadOnly = false
    var actualPrompt = promptString
    if actualPrompt.hasPrefix("/ask ") {
      isReadOnly = true
      actualPrompt = String(actualPrompt.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }

    let maxOutputLines = settings.maxOutputLines ?? TextTruncator.displayMaxLines

    do {
      _ = try await loop.runTurn(prompt: actualPrompt, isReadOnly: isReadOnly) { event in
        handleAgentEvent(
          event,
          isTokensEnabled: showTokens,
          playCompletionSound: showCompletionSound,
          maxOutputLines: maxOutputLines
        )
      }
    } catch {
      let friendly = FriendlyErrorFormatter.format(error)
      PerchTheme.printError(friendly)
    }
    await mcpManager.shutdownAll()
  }
}

private func handleAgentEvent(
  _ event: AgentEvent,
  isTokensEnabled: Bool = false,
  playCompletionSound: Bool = false,
  maxOutputLines: Int = TextTruncator.displayMaxLines
) {
  switch event {
  case .modelThinkingStarted, .modelThinkingFinished, .assistantMessagePendingTokens:
    break

  case .usageRecorded(let usage):
    if isTokensEnabled {
      let cols = TerminalWindow.size().cols
      print(PerchTheme.tokenSummaryString(usage, maxCols: cols))
    }

  case .toolCallStarted(let name, let summary):
    PerchTheme.printToolInvocation(name: name, argumentSummary: summary)

  case .toolCallFinished(
    let name, let success, let output, _, let isFullRead, let skillName):
    if let skillName, success {
      print(PerchTheme.skillLoadedString(name: skillName))
    } else if (name == "read" || name == "view_file") && isFullRead && success {
      let lineCount = output.components(separatedBy: "\n").count
      print("  [Read complete file (\(lineCount) lines)]".dim)
    } else {
      let displayOutput = name == "edit" ? PerchTheme.formatEditOutput(output) : output
      let displayedOutput = TextTruncator.truncateForDisplay(
        displayOutput, maxLines: maxOutputLines)
      if !displayedOutput.isEmpty {
        print(displayedOutput)
      }
    }

    if !success {
      PerchTheme.printError("Blocked or failed")
    }

  case .assistantMessage(let message):
    let rendered = MarkdownRenderer.render(message)
    print("\n" + rendered)

  case .modelRetry(let attempt, let maxRetries, let reason):
    print("  [Perch] \(reason), retrying (\(attempt)/\(maxRetries))...".yellow)

  case .taskCompleted:
    if playCompletionSound {
      SoundPlayer.play()
    }
  }
}
