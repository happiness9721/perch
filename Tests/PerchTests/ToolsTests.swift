import Foundation
import Testing

@testable import PerchCore

@Suite("核心工具集測試 (ToolsTests)")
struct ToolsTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_tools_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    let context = try ToolContext(workspaceURL: tempURL)
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  // MARK: - ViewFileTool 測試

  @Test("✅ ViewFileTool 成功讀取完整檔案與行號範圍")
  func testViewFileTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("sample.txt")
    let content = "Line 1\nLine 2\nLine 3\nLine 4\nLine 5"
    try content.write(to: testFile, atomically: true, encoding: .utf8)

    let tool = ViewFileTool()

    // 1. 完整讀取
    let fullResult = try await tool.execute(arguments: ["path": "sample.txt"], context: context)
    #expect(fullResult.success)
    #expect(fullResult.output == content)

    // 2. 指定行號讀取 (第 2 行到第 4 行)
    let sliceResult = try await tool.execute(
      arguments: ["path": "sample.txt", "start_line": 2, "end_line": 4],
      context: context
    )
    #expect(sliceResult.success)
    #expect(sliceResult.output == "Line 2\nLine 3\nLine 4")
  }

  @Test("❌ ViewFileTool 拒絕越界存取")
  func testViewFileToolRejectsEscape() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = ViewFileTool()
    await #expect(throws: SecurityError.self) {
      _ = try await tool.execute(arguments: ["path": "../../.kube/config"], context: context)
    }
  }

  // MARK: - WriteFileTool 測試

  @Test("✅ WriteFileTool 寫入檔案與自動建立父目錄")
  func testWriteFileTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = WriteFileTool()
    let targetPath = "sub/nested/output.txt"
    let content = "Hello Perch!"

    let result = try await tool.execute(
      arguments: ["path": targetPath, "content": content],
      context: context
    )
    #expect(result.success)

    let writtenURL = try context.pathResolver.resolve(path: targetPath)
    let savedContent = try String(contentsOf: writtenURL, encoding: .utf8)
    #expect(savedContent == content)
  }

  @Test("❌ WriteFileTool 拒絕外部路徑寫入")
  func testWriteFileToolRejectsEscape() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = WriteFileTool()
    await #expect(throws: SecurityError.self) {
      _ = try await tool.execute(
        arguments: ["path": "/etc/malicious.txt", "content": "bad"],
        context: context
      )
    }
  }

  // MARK: - ListDirTool 測試

  @Test("✅ ListDirTool 列出目錄內容")
  func testListDirTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let f1 = context.workspaceURL.appendingPathComponent("a.txt")
    let d1 = context.workspaceURL.appendingPathComponent("folder")
    try "a".write(to: f1, atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: d1, withIntermediateDirectories: true)

    let tool = ListDirTool()
    let result = try await tool.execute(arguments: ["path": "."], context: context)

    #expect(result.success)
    #expect(result.output.contains("a.txt"))
    #expect(result.output.contains("folder"))
  }

  // MARK: - BashTool 測試

  @Test("✅ BashTool 在沙盒中執行命令並獲取輸出")
  func testBashTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = BashTool()
    let result = try await tool.execute(
      arguments: ["command": "echo 'Hello from Perch Bash'"],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("Hello from Perch Bash"))
  }
}
