import Foundation
import Testing

@testable import PerchCore

@Suite("AskQuestionTool 問題與選項工具測試")
struct AskQuestionToolTests {

  private func createTestContext(
    handler: ToolContext.QuestionHandler? = nil
  ) throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("ask_q_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true,
      questionHandler: handler
    )
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ AskQuestionTool 工具中繼資料與參數架構驗證")
  func testMetadata() {
    let tool = AskQuestionTool()
    #expect(tool.name == "ask_question")
    #expect(tool.isReadOnlySafe == true)
    #expect(tool.parametersSchema != nil)
    let properties = tool.parametersSchema?["properties"] as? [String: Any]
    #expect(properties?["question"] != nil)
    #expect(properties?["options"] != nil)
  }

  @Test("✅ 提供 questionHandler 時成功呼叫並回傳使用者選擇")
  func testExecuteWithQuestionHandler() async throws {
    let (context, tempURL) = try createTestContext(handler: { question, options, isMulti in
      #expect(question == "請選擇架構方案")
      #expect(options.count == 2)
      return options[1]
    })
    defer { cleanup(at: tempURL) }

    let tool = AskQuestionTool()
    let result = try await tool.execute(
      arguments: [
        "question": "請選擇架構方案",
        "options": ["方案 A", "方案 B"],
      ],
      context: context
    )

    #expect(result.success == true)
    #expect(result.output.contains("方案 B"))
  }

  @Test("✅ 無 questionHandler 時自動降級選擇標記 (Recommended) 之推薦選項")
  func testFallbackToRecommendedOption() async throws {
    let (context, tempURL) = try createTestContext(handler: nil)
    defer { cleanup(at: tempURL) }

    let tool = AskQuestionTool()
    let result = try await tool.execute(
      arguments: [
        "question": "請選擇實作風格",
        "options": [
          "選項 1: 使用同步阻塞 I/O",
          "(Recommended) 選項 2: 使用 Swift 6 結構化並行與 Actor",
          "選項 3: 使用傳統 GCD",
        ],
      ],
      context: context
    )

    #expect(result.success == true)
    #expect(result.output.contains("(Recommended) 選項 2"))
  }

  @Test("✅ 支援 questions 陣列參數格式")
  func testQuestionsArrayFormat() async throws {
    let (context, tempURL) = try createTestContext(handler: nil)
    defer { cleanup(at: tempURL) }

    let tool = AskQuestionTool()
    let result = try await tool.execute(
      arguments: [
        "questions": [
          [
            "question": "是否啟用快取？",
            "options": ["是", "否"],
          ]
        ]
      ],
      context: context
    )

    #expect(result.success == true)
    #expect(result.output.contains("是"))
  }

  @Test("✅ 支援 string 型別傳入之 options（JSON 或換行字串）容錯解析")
  func testStringifiedOptionsFormat() async throws {
    let (context, tempURL) = try createTestContext(handler: nil)
    defer { cleanup(at: tempURL) }

    let tool = AskQuestionTool()
    let result = try await tool.execute(
      arguments: [
        "question": "核心目的？",
        "options": "[\"選項 A (Recommended)\"]\n[\"選項 B\"]",
      ],
      context: context
    )

    #expect(result.success == true)
    #expect(result.output.contains("選項 A (Recommended)"))
  }

  @Test("❌ 缺少必要參數 question 或 options 應回傳失敗")
  func testMissingParameters() async throws {
    let (context, tempURL) = try createTestContext(handler: nil)
    defer { cleanup(at: tempURL) }

    let tool = AskQuestionTool()

    let missingQ = try await tool.execute(
      arguments: ["options": ["A", "B"]],
      context: context
    )
    #expect(missingQ.success == false)

    let missingOpts = try await tool.execute(
      arguments: ["question": "哈囉？"],
      context: context
    )
    #expect(missingOpts.success == false)

    let emptyOpts = try await tool.execute(
      arguments: ["question": "哈囉？", "options": []],
      context: context
    )
    #expect(emptyOpts.success == false)
  }
}
