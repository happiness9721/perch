import Foundation
import Testing

@testable import PerchCore

@Suite("SaveTodoTool 待辦任務存檔工具測試")
struct SaveTodoToolTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("save_todo_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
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

  @Test("✅ SaveTodoTool 工具中繼資料與參數架構驗證")
  func testMetadata() {
    let tool = SaveTodoTool()
    #expect(tool.name == "save_todo")
    #expect(tool.isReadOnlySafe == true)
    #expect(tool.parametersSchema != nil)
    let properties = tool.parametersSchema?["properties"] as? [String: Any]
    #expect(properties?["name"] != nil)
    #expect(properties?["prompt"] != nil)
  }

  @Test("✅ 成功呼叫 SaveTodoTool 將任務存入資料庫")
  func testExecuteSaveTodo() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let dbURL = tempURL.appendingPathComponent("custom_todos.sqlite3")
    let customDB = TodoDatabase(databaseURL: dbURL)
    let tool = SaveTodoTool(database: customDB)

    let result = try await tool.execute(
      arguments: [
        "name": "優化 SQLite 快取",
        "prompt": "實作 WAL 模式並加入 busy_timeout 機制",
      ],
      context: context
    )

    #expect(result.success == true)
    #expect(result.output.contains("優化 SQLite 快取"))

    let record = customDB.getTodo(name: "優化 SQLite 快取", workspacePath: context.workspaceURL.path)
    let unwrapped = try #require(record)
    #expect(unwrapped.name == "優化 SQLite 快取")
    #expect(unwrapped.prompt == "實作 WAL 模式並加入 busy_timeout 機制")
  }

  @Test("❌ 缺少 name 或 prompt 應回傳失敗")
  func testMissingParameters() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = SaveTodoTool()

    let missingName = try await tool.execute(
      arguments: ["prompt": "一些提示詞"],
      context: context
    )
    #expect(missingName.success == false)

    let missingPrompt = try await tool.execute(
      arguments: ["name": "任務名稱"],
      context: context
    )
    #expect(missingPrompt.success == false)
  }
}
