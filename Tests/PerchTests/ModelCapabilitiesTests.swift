import Foundation
import PerchCore
import Testing

@Suite("模型視覺能力與檔案附件測試 (ModelCapabilities & Attachment)")
struct ModelCapabilitiesTests {

  @Test("✅ LLMClient 預設 capabilities 為不支援視覺")
  func testLLMClientDefaultCapabilities() {
    let model = MockLocalModel()
    #expect(model.capabilities.supportsVision == false)
  }

  @Test("✅ OpenAIClient 建立時可指定 supportsVision")
  func testOpenAIClientSupportsVision() {
    let visionClient = OpenAIClient(
      modelId: "gpt-4o",
      baseUrl: "https://api.openai.com/v1",
      apiKey: "sk-test",
      supportsVision: true
    )
    #expect(visionClient.capabilities.supportsVision == true)

    let nonVisionClient = OpenAIClient(
      modelId: "gpt-3.5-turbo",
      baseUrl: "https://api.openai.com/v1",
      apiKey: "sk-test",
      supportsVision: false
    )
    #expect(nonVisionClient.capabilities.supportsVision == false)
  }

  @Test("✅ Attachment 建立並可判斷 isImage")
  func testAttachmentIsImage() {
    let imageData = Data([0x89, 0x50, 0x4E, 0x47])  // PNG header
    let imageAtt = Attachment(
      relativePath: "screenshot.png",
      absolutePath: "/tmp/workspace/screenshot.png",
      mimeType: "image/png",
      data: imageData
    )
    #expect(imageAtt.isImage == true)
    #expect(imageAtt.relativePath == "screenshot.png")

    let textAtt = Attachment(
      relativePath: "README.md",
      absolutePath: "/tmp/workspace/README.md",
      mimeType: "text/markdown",
      data: "# Hello".data(using: .utf8)!
    )
    #expect(textAtt.isImage == false)
  }

  @Test("✅ ChatMessage 支援 attachments 參數")
  func testChatMessageAttachments() {
    let data = Data([0x89, 0x50, 0x4E, 0x47])
    let att = Attachment(
      relativePath: "img.png",
      absolutePath: "/tmp/workspace/img.png",
      mimeType: "image/png",
      data: data
    )

    let msg = ChatMessage(
      role: .user,
      content: "請看這張圖",
      attachments: [att]
    )
    #expect(msg.attachments.count == 1)
    #expect(msg.attachments.first?.relativePath == "img.png")
    #expect(msg.attachments.first?.isImage == true)
  }

  @Test("✅ PerchModelInfo 可載入 supportsVision 設定")
  func testPerchModelInfoSupportsVision() {
    let info = PerchModelInfo(
      id: "vision-model",
      name: "Vision Model",
      provider: "test",
      api: "openai-completions",
      baseUrl: "https://api.test.com/v1",
      apiKey: "sk-test",
      supportsVision: true
    )
    #expect(info.supportsVision == true)

    let defaultInfo = PerchModelInfo(
      id: "standard-model",
      name: "Standard Model",
      provider: "test",
      api: "openai-completions",
      baseUrl: "https://api.test.com/v1",
      apiKey: "sk-test"
    )
    #expect(defaultInfo.supportsVision == false)
  }
}

@Suite("AgentLoop 附件與視覺能力檢查測試 (AgentLoop Attachments)")
struct AgentLoopAttachmentTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_attach_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    let context = try ToolContext(workspaceURL: tempURL)
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ AgentLoop.runTurn 支援傳入 attachments 並儲存至訊息歷史")
  func testRunTurnWithAttachments() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    // 建立測試圖片檔案
    let imageData = Data([0x89, 0x50, 0x4E, 0x47])
    let imageURL = context.workspaceURL.appendingPathComponent("test.png")
    try imageData.write(to: imageURL, options: .atomic)

    let attachment = Attachment(
      relativePath: "test.png",
      absolutePath: imageURL.path,
      mimeType: "image/png",
      data: imageData
    )

    let registry = ToolRegistry.createDefault()
    let model = MockLocalModel()
    let loop = AgentLoop(context: context, registry: registry, client: model)

    let finalAnswer = try await loop.runTurn(
      prompt: "請描述這張圖片",
      attachments: [attachment]
    ) { _ in }

    #expect(!finalAnswer.isEmpty)
    // 驗證訊息歷史中包含附件（actor-isolated 需要 await）
    let lastUserMsg = await loop.messages.last(where: { $0.role == .user })
    #expect(lastUserMsg?.attachments.count == 1)
    #expect(lastUserMsg?.attachments.first?.relativePath == "test.png")
  }

  @Test("🛡️ MockLocalModel 不支援視覺，capabilities.supportsVision 應為 false")
  func testMockLocalModelNoVision() async throws {
    let model = MockLocalModel()
    #expect(model.capabilities.supportsVision == false)
  }
}
