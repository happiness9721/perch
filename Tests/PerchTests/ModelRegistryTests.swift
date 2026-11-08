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

  @Test("✅ 正確讀取 models.json 自訂 timeout，且對大型 Reasoning 模型預設 300 秒連線逾時")
  func testModelTimeoutConfiguration() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_timeout_\(UUID().uuidString)")
    let agentDir = tempDir.appendingPathComponent(".perch/agent")
    try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let modelsJSON = """
      {
        "providers": {
          "custom-p": {
            "api": "openai-completions",
            "baseUrl": "https://api.test.com/v1",
            "models": [
              {
                "id": "model-with-custom-timeout",
                "name": "Custom Timeout Model",
                "timeout": 180,
                "reasoning": false
              },
              {
                "id": "reasoning-model-default-timeout",
                "name": "Reasoning Model",
                "reasoning": true
              },
              {
                "id": "standard-model-default-timeout",
                "name": "Standard Model",
                "reasoning": false
              }
            ]
          }
        }
      }
      """
    try modelsJSON.write(
      to: agentDir.appendingPathComponent("models.json"), atomically: true, encoding: .utf8)

    let registry = ModelRegistry(customHomeURL: tempDir)

    // 1. 自訂 timeout (180s)
    let clientCustom = registry.createClient(named: "model-with-custom-timeout") as? OpenAIClient
    #expect(clientCustom != nil)
    #expect(clientCustom?.timeoutInterval == 180.0)

    // 2. Reasoning 模型 (預設放寬至 300s，避免如 Nemotron 550B 遭遇 60s 逾時)
    let clientReasoning =
      registry.createClient(named: "reasoning-model-default-timeout") as? OpenAIClient
    #expect(clientReasoning != nil)
    #expect(clientReasoning?.timeoutInterval == 300.0)

    // 3. 一般模型 (預設 120s)
    let clientStd = registry.createClient(named: "standard-model-default-timeout") as? OpenAIClient
    #expect(clientStd != nil)
    #expect(clientStd?.timeoutInterval == 120.0)
  }

  @Test("✅ ModelRegistry 正確辨識並建立 Anthropic 與 Gemini 用戶端")
  func testAnthropicAndGeminiClientCreation() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_multi_provider_\(UUID().uuidString)")
    let agentDir = tempDir.appendingPathComponent(".perch/agent")
    try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let authJSON = """
      {
        "anthropic": "sk-ant-12345",
        "google": "AIza-google-key"
      }
      """
    try authJSON.write(
      to: agentDir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)

    let modelsJSON = """
      {
        "providers": {
          "anthropic-official": {
            "api": "anthropic-messages",
            "apiKey": "anthropic",
            "models": [
              {
                "id": "claude-3-7-sonnet-20250219",
                "name": "Claude 3.7 Sonnet",
                "contextWindow": 200000,
                "supportsVision": true
              }
            ]
          },
          "google-gemini": {
            "api": "gemini",
            "apiKey": "google",
            "models": [
              {
                "id": "gemini-2.0-flash",
                "name": "Gemini 2.0 Flash",
                "contextWindow": 1048576,
                "supportsVision": true
              }
            ]
          }
        }
      }
      """
    try modelsJSON.write(
      to: agentDir.appendingPathComponent("models.json"), atomically: true, encoding: .utf8)

    let registry = ModelRegistry(customHomeURL: tempDir)

    // 1. AnthropicClient 測試
    let claudeClient = registry.createClient(named: "claude-3-7-sonnet-20250219")
    #expect(claudeClient is AnthropicClient)
    #expect(claudeClient.name == "Claude 3.7 Sonnet")
    #expect(claudeClient.contextWindow == 200_000)
    #expect(claudeClient.capabilities.supportsVision == true)

    // 2. GeminiClient 測試
    let geminiClient = registry.createClient(named: "gemini-2.0-flash")
    #expect(geminiClient is GeminiClient)
    #expect(geminiClient.name == "Gemini 2.0 Flash")
    #expect(geminiClient.contextWindow == 1_048_576)
    #expect(geminiClient.capabilities.supportsVision == true)
  }
}
