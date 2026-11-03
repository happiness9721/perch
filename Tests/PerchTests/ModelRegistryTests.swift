import Foundation
import PerchCore
import Testing

@Suite("模型註冊與設定檔載入測試 (ModelRegistry)")
struct ModelRegistryTests {

  @Test("✅ 讀取 models.json 與 auth.json 正確載入外部模型與 API Key")
  func testLoadModelsAndAuth() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_models_\(UUID().uuidString)")
    let agentDir = tempDir.appendingPathComponent(".perch/agent")
    try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 寫入 auth.json
    let authJSON = """
      {
        "test-provider": {
          "type": "api_key",
          "key": "test-key-12345"
        }
      }
      """
    try authJSON.write(
      to: agentDir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)

    // 寫入 models.json
    let modelsJSON = """
      {
        "providers": {
          "test-provider": {
            "api": "openai-completions",
            "apiKey": "test-provider",
            "baseUrl": "https://api.testprovider.com/v1",
            "headers": {
              "X-Custom-Header": "PerchAgent"
            },
            "models": [
              {
                "id": "test-provider/test-llm-1",
                "name": "Test LLM 1",
                "reasoning": true
              }
            ]
          }
        }
      }
      """
    try modelsJSON.write(
      to: agentDir.appendingPathComponent("models.json"), atomically: true, encoding: .utf8)

    let registry = ModelRegistry(customHomeURL: tempDir)
    let models = registry.loadedModels

    #expect(models.count == 1)
    let model = models[0]
    #expect(model.id == "test-provider/test-llm-1")
    #expect(model.name == "Test LLM 1")
    #expect(model.baseUrl == "https://api.testprovider.com/v1")
    #expect(model.apiKey == "test-key-12345")
    #expect(model.headers["X-Custom-Header"] == "PerchAgent")
    #expect(model.reasoning == true)

    let client = registry.createClient(named: "test-provider/test-llm-1")
    #expect(client.name == "Test LLM 1")
    #expect(client is OpenAIClient)

    let summaries = registry.availableModelSummaries
    #expect(summaries.count == 2)
    #expect(summaries[0].id == "mock-local")
    #expect(summaries[1].id == "test-provider/test-llm-1")
  }

  @Test("✅ mock-local 模型不受設定檔影響且始終可用")
  func testMockLocalModelAlwaysAvailable() {
    let emptyDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_empty_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: emptyDir) }

    let registry = ModelRegistry(customHomeURL: emptyDir)
    let client = registry.createClient(named: "mock-local")
    #expect(client.name == "mock-local")
    #expect(client is MockLocalModel)
  }
}
