import Foundation
import Testing

@testable import PerchCore

@Suite("ToolRegistry 工具註冊表測試")
struct ToolRegistryTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_reg_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    let context = try ToolContext(workspaceURL: tempURL)
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ 註冊預設 4 大工具並成功查詢")
  func testDefaultRegistry() {
    let registry = ToolRegistry.createDefault()
    #expect(registry.tools.count == 4)
    #expect(registry.tool(named: "view_file") != nil)
    #expect(registry.tool(named: "write_file") != nil)
    #expect(registry.tool(named: "list_dir") != nil)
    #expect(registry.tool(named: "bash") != nil)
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
}
