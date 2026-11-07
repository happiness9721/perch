import Foundation
import Testing

@testable import PerchCLI
@testable import PerchCore

@Suite("SlashCommandDispatcher 斜線指令派發測試")
struct SlashCommandDispatcherTests {

  @Test("✅ dispatch 正確處理 /tokens、/reasoning、exit 與一般對話提示詞")
  func testDispatchCoreSlashCommands() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_slash_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let skillRegistry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let context = try ToolContext(workspaceURL: tempDir, skillRegistry: skillRegistry)
    let session = InteractiveSession(
      context: context,
      model: "mock-local",
      reasoning: "standard",
      tracing: false,
      debugLog: false,
      tokens: false,
      contextWindow: 128_000,
      isInteractive: false
    )

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 1. /tokens on
    let resTokensOn = await SlashCommandDispatcher.dispatch(
      "/tokens on",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )
    #expect(resTokensOn == .handled)
    #expect(session.isTokensEnabled == true)

    // 2. /reasoning high
    let resReasoning = await SlashCommandDispatcher.dispatch(
      "/reasoning high",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )
    #expect(resReasoning == .handled)
    #expect(session.reasoningTier == "high")

    // 3. 一般提示詞應回傳 .notCommand
    let resPrompt = await SlashCommandDispatcher.dispatch(
      "請幫我讀取 README.md",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )
    #expect(resPrompt == .notCommand)

    // 4. exit 應回傳 .exit
    let resExit = await SlashCommandDispatcher.dispatch(
      "exit",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )
    #expect(resExit == .exit)
  }
}
