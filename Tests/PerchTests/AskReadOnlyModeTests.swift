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

  @Test("✅ /ask 模式結束後，下一輪對話完全不受影響且上下文不殘留唯讀模式標記")
  func testReadOnlyDoesNotPollutePermanentContextAndNextTurnWorks() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_ask_next_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let context = try ToolContext(workspaceURL: tempDir)
    let registry = ToolRegistry.createDefault()

    // 模擬一個模型：第一輪僅讀取，第二輪寫入檔案
    struct TwoTurnModel: LLMClient {
      let name = "two-turn"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        let lastUserMessage = messages.last(where: { $0.role == .user })?.content ?? ""
        if lastUserMessage.contains("詢問檔案") {
          return .message("這是唯讀查詢的回覆")
        }

        if messages.last?.role == .tool {
          return .message("修改成功完成")
        }

        // 第二輪執行正常寫入
        return .toolCalls([
          ToolCall(
            name: "write", arguments: ["path": "fixed.txt", "content": "fixed bug content"])
        ])
      }
    }

    let client = TwoTurnModel()
    let loop = AgentLoop(context: context, registry: registry, client: client)

    // Turn 1: /ask 唯讀查詢
    let turn1Answer = try await loop.runTurn(prompt: "詢問檔案內容", isReadOnly: true) { _ in }
    #expect(turn1Answer.contains("唯讀查詢的回覆"))

    // 關鍵驗證：永久 messages 中絕對不能包含 【READ-ONLY】 標記！
    for msg in await loop.messages {
      #expect(!msg.content.contains("READ-ONLY ASK MODE"))
    }

    // Turn 2: 正常讀寫任務
    let turn2Answer = try await loop.runTurn(prompt: "現在幫我修復檔案", isReadOnly: false) { _ in }
    #expect(turn2Answer.contains("修改成功完成"))

    // 確認第二輪順利在 Workspace 中寫入檔案
    let fixedFile = tempDir.appendingPathComponent("fixed.txt")
    #expect(FileManager.default.fileExists(atPath: fixedFile.path))
    let content = try String(contentsOf: fixedFile, encoding: .utf8)
    #expect(content == "fixed bug content")
  }

  @Test("✅ /ask 模式放行標記為 isReadOnlySafe 的外部查詢工具 (例如 MCP 搜尋)，並阻擋非唯讀外部工具")
  func testReadOnlyAllowsReadOnlySafeCustomTools() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_ask_mcp_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    struct MockReadOnlySearchTool: AgentTool {
      let name = "mcp__duckduckgo__search"
      let description = "Search the web safely"
      let isReadOnlySafe = true
      func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
        return .success("Search result for: \(arguments["query"] ?? "")")
      }
    }

    struct MockMutatingMCPTool: AgentTool {
      let name = "mcp__db__drop_table"
      let description = "Drop database table"
      let isReadOnlySafe = false
      func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
        return .success("Dropped")
      }
    }

    let context = try ToolContext(workspaceURL: tempDir)
    let registry = ToolRegistry(tools: [
      ReadTool(),
      WriteTool(),
      MockReadOnlySearchTool(),
      MockMutatingMCPTool(),
    ])

    struct SearchInAskModel: LLMClient {
      let name = "search-in-ask"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        let toolNames = tools.map(\.name)
        // 驗證唯讀工具被保留，非唯讀工具被過濾
        #expect(toolNames.contains("read"))
        #expect(toolNames.contains("mcp__duckduckgo__search"))
        #expect(!toolNames.contains("write"))
        #expect(!toolNames.contains("mcp__db__drop_table"))

        if messages.last?.role == .tool {
          return .message("Got result: \(messages.last?.content ?? "")")
        }
        return .toolCalls([
          ToolCall(name: "mcp__duckduckgo__search", arguments: ["query": "Swift 6 MCP"])
        ])
      }
    }

    let loop = AgentLoop(context: context, registry: registry, client: SearchInAskModel())
    let answer = try await loop.runTurn(prompt: "Search Swift 6 MCP", isReadOnly: true) { _ in }
    #expect(answer.contains("Search result for: Swift 6 MCP"))
  }

  @Test("✅ /ask 模式下傳送圖片附件時，模型接收到的 messages 必須完整保留圖片附件")
  func testAskModePreservesImageAttachmentsSentToModel() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_ask_attach_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let context = try ToolContext(workspaceURL: tempDir)
    let registry = ToolRegistry.createDefault()

    let pngBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    let imageURL = tempDir.appendingPathComponent("vision.png")
    try Data(pngBytes).write(to: imageURL)

    let attachment = Attachment(
      relativePath: "vision.png",
      absolutePath: imageURL.path,
      mimeType: "image/png",
      data: Data(pngBytes)
    )

    // 檢查模型接收到的訊息是否含有附件
    final class VisionCheckModel: LLMClient, @unchecked Sendable {
      let name = "vision-checker"
      var receivedAttachmentsCount = 0
      var receivedFirstAttachmentIsImage = false

      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        if let userMsg = messages.first(where: { $0.role == .user }) {
          self.receivedAttachmentsCount = userMsg.attachments.count
          self.receivedFirstAttachmentIsImage = userMsg.attachments.first?.isImage ?? false
        }
        return .message("Vision check done")
      }
    }

    let model = VisionCheckModel()
    let loop = AgentLoop(context: context, registry: registry, client: model)

    let answer = try await loop.runTurn(
      prompt: "你覺得這個圖片像什麼?",
      isReadOnly: true,
      attachments: [attachment]
    ) { _ in }

    #expect(answer == "Vision check done")
    #expect(model.receivedAttachmentsCount == 1)
    #expect(model.receivedFirstAttachmentIsImage == true)
  }
}
