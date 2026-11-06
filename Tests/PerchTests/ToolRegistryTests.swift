import Foundation
import Testing

@testable import PerchCore

@Suite("ToolRegistry 工具註冊表測試")
struct ToolRegistryTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_reg_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    // 測試工具派發邏輯，不依賴 OS 層級沙箱（避免 macOS 巢狀 sandbox-exec 限制）
    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ 註冊預設 4 大工具 (read, write, edit, bash) 並成功查詢")
  func testDefaultRegistry() {
    let registry = ToolRegistry.createDefault()
    #expect(registry.tools.count == 4)
    #expect(registry.tool(named: "read") != nil)
    #expect(registry.tool(named: "write") != nil)
    #expect(registry.tool(named: "edit") != nil)
    #expect(registry.tool(named: "bash") != nil)
  }

  @Test("✅ tools 屬性嚴格保留註冊時的順序以確保跨 Session 快取前綴一致")
  func testToolsPreservesRegistrationOrder() {
    let defaultRegistry = ToolRegistry.createDefault()
    #expect(defaultRegistry.tools.map(\.name) == ["read", "write", "edit", "bash"])

    let customOrderRegistry = ToolRegistry(tools: [
      BashTool(),
      EditTool(),
      WriteTool(),
      ReadTool(),
    ])
    #expect(customOrderRegistry.tools.map(\.name) == ["bash", "edit", "write", "read"])
  }

  @Test("✅ 透過 Registry 成功派發並執行工具")
  func testDispatchExecution() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let registry = ToolRegistry.createDefault()
    let result = try await registry.execute(
      toolName: "bash",
      arguments: ["command": "echo 'Hello Registry'"],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("Hello Registry"))
  }

  @Test("❌ 派發未註冊工具回傳錯誤")
  func testDispatchUnknownTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let registry = ToolRegistry.createDefault()
    let result = try await registry.execute(
      toolName: "non_existent_tool",
      arguments: [:],
      context: context
    )

    #expect(!result.success)
    #expect(result.output.contains("Tool 'non_existent_tool' not found"))
  }

  @Test("✅ Registry 執行工具時自動對超長輸出執行裁減防護")
  func testRegistryTruncatesLongOutput() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    // 建立包含 500 行的超長檔案
    let bigFile = tempURL.appendingPathComponent("big.txt")
    let lines = (1...500).map { "Line \($0): \(UUID().uuidString)" }.joined(separator: "\n")
    try lines.write(to: bigFile, atomically: true, encoding: .utf8)

    let registry = ToolRegistry.createDefault()
    let result = try await registry.execute(
      toolName: "read",
      arguments: ["path": "big.txt"],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("輸出已自動裁減"))
    #expect(result.output.contains("目前僅顯示前"))
  }
}
