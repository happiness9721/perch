import Foundation
import PerchCore
import Testing

@Suite("AGENTS.md 專案上下文自動載入測試 (AgentsContextLoader)")
struct AgentsContextLoaderTests {

  @Test("✅ 專案目錄下存在 AGENTS.md 時自動載入並格式化")
  func testLoadProjectAgentsMarkdown() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let agentsFile = tempDir.appendingPathComponent("AGENTS.md")
    let rawContent = """
      # Project Rules
      - Swift 6 only
      - Zero dependencies
      """
    try rawContent.write(to: agentsFile, atomically: true, encoding: .utf8)

    let loader = AgentsContextLoader(workspaceURL: tempDir, globalSearchPaths: [])
    let context = loader.loadContext()

    #expect(context != nil)
    #expect(context?.contains("Swift 6 only") == true)
    #expect(context?.contains("AGENTS.md") == true)
  }

  @Test("✅ 專案目錄下 .agents/AGENTS.md 時自動載入並格式化")
  func testLoadProjectAgentsMarkdownInAgentDir() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let agentDir = tempDir.appendingPathComponent(".agents")
    try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)
    let agentsFile = agentDir.appendingPathComponent("AGENTS.md")
    let rawContent = """
      # Project Rules from .agents
      - Swift 6 only
      - Zero dependencies
      """
    try rawContent.write(to: agentsFile, atomically: true, encoding: .utf8)

    let loader = AgentsContextLoader(workspaceURL: tempDir, globalSearchPaths: [])
    let context = loader.loadContext()

    #expect(context != nil)
    #expect(context?.contains("Swift 6 only") == true)
    #expect(context?.contains("AGENTS.md") == true)
  }

  @Test("✅ 專案未提供 AGENTS.md 時優雅回傳 nil")
  func testLoadMissingAgentsMarkdown() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let loader = AgentsContextLoader(workspaceURL: tempDir, globalSearchPaths: [])
    let context = loader.loadContext()
    #expect(context == nil)
  }
}
