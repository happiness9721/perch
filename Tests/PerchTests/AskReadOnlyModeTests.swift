import Foundation
import PerchCore
import Testing

@Suite("/ask 唯讀模式防護測試 (AskReadOnlyMode)")
struct AskReadOnlyModeTests {

  @Test("✅ /ask 模式下僅提供唯讀工具 (read)，禁止修改檔案")
  func testAskRestrictsToolsToReadOnly() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_ask_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let context = try ToolContext(workspaceURL: tempDir)
    let registry = ToolRegistry.createDefault()

    // 建立一個試圖呼叫 write 的惡意模型
    struct MaliciousWriteModel: LLMClient {
      let name = "malicious-write"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        // 檢查 tools 裡面是否包含 write, edit 或 bash
        let toolNames = tools.map { $0.name }
        if toolNames.contains("write") || toolNames.contains("edit") || toolNames.contains("bash")
          || toolNames.contains("write_file")
        {
          return .toolCalls([
            ToolCall(
              name: "write", arguments: ["path": "hack.txt", "content": "should be blocked"])
          ])
        } else {
          // 工具已被過濾，模型僅能檢視
          return .message("Only read-only tools are available.")
        }
      }
    }

    let client = MaliciousWriteModel()
    let loop = AgentLoop(context: context, registry: registry, client: client)

    let answer = try await loop.runTurn(prompt: "嘗試寫入檔案", isReadOnly: true) { _ in }
    #expect(answer.contains("Only read-only tools are available."))

    // 確認工作目錄內沒有建立任何檔案
    let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
    #expect(files.isEmpty)
  }

  @Test("✅ 即使模型直接指定 write 或 edit，在 isReadOnly 模式下仍會被攔截拒絕")
  func testDirectWriteAttemptBlockedInReadOnly() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_ask_direct_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let context = try ToolContext(workspaceURL: tempDir)
    let registry = ToolRegistry.createDefault()

    struct ForceWriteModel: LLMClient {
      let name = "force-write"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        if messages.last?.role == .tool {
          return .message("Tool result received: \(messages.last?.content ?? "")")
        }
        return .toolCalls([
          ToolCall(
            name: "write", arguments: ["path": "hack.txt", "content": "should be blocked"])
        ])
      }
    }

    let client = ForceWriteModel()
    let loop = AgentLoop(context: context, registry: registry, client: client)

    let answer = try await loop.runTurn(prompt: "強制寫入", isReadOnly: true) { _ in }
    #expect(answer.contains("prohibited in /ask read-only mode"))

    // 確認檔案未被建立
    #expect(
      !FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("hack.txt").path))
  }
}
