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

  @Test("✅ 正確解析 pi 的 models-store.json 頂層供應商結構與 input: [\"text\", \"image\"] 視覺能力")
  func testPiModelsStoreFormatAndInputVisionSupport() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_pi_store_\(UUID().uuidString)")
    let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
    try FileManager.default.createDirectory(at: piAgentDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 寫入 pi 的 auth.json (包含 OAuth access token 與 api_key)
    let authJSON = """
      {
        "github-copilot": {
          "type": "oauth",
          "access": "gho_test_copilot_token_123"
        },
        "nvidia": {
          "type": "api_key",
          "key": "nvapi-test-nvidia-key"
        }
      }
      """
    try authJSON.write(
      to: piAgentDir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)

    // 寫入 pi 的 models-store.json（頂層直接為供應商名稱字典，模型含有 input 與 model-level 屬性）
    let modelsStoreJSON = """
      {
        "github-copilot": {
          "models": [
            {
              "id": "claude-fable-5",
              "name": "Claude Fable 5",
              "api": "anthropic-messages",
              "provider": "github-copilot",
              "baseUrl": "https://api.individual.githubcopilot.com",
              "reasoning": true,
              "input": [
                "text",
                "image"
              ],
              "contextWindow": 1000000,
              "maxTokens": 128000,
              "headers": {
                "User-Agent": "GitHubCopilotChat/0.35.0"
              }
            },
            {
              "id": "text-only-model",
              "name": "Text Only Model",
              "api": "openai-completions",
              "input": [
                "text"
              ],
              "contextWindow": 128000
            }
          ]
        },
        "nvidia": {
          "models": [
            {
              "id": "nvidia/nemotron-3.5-super-vl-120b-a12b",
              "name": "Nemotron 3.5 Super VL 120B A12B",
              "api": "openai-completions",
              "baseUrl": "https://integrate.api.nvidia.com/v1",
              "reasoning": true,
              "input": [
                "text",
                "image"
              ],
              "contextWindow": 256000,
              "maxTokens": 8192
            }
          ]
        }
      }
      """
    try modelsStoreJSON.write(
      to: piAgentDir.appendingPathComponent("models-store.json"), atomically: true, encoding: .utf8)

    let registry = ModelRegistry(customHomeURL: tempDir)
    let models = registry.loadedModels

    #expect(models.count == 3)

    // 1. 驗證支援視覺的 Copilot Claude 模型
    guard let fableModel = models.first(where: { $0.id == "claude-fable-5" }) else {
      Issue.record("應能找到 claude-fable-5 模型")
      return
    }
    #expect(fableModel.name == "Claude Fable 5")
    #expect(fableModel.provider == "github-copilot")
    #expect(fableModel.api == "anthropic-messages")
    #expect(fableModel.baseUrl == "https://api.individual.githubcopilot.com")
    #expect(fableModel.apiKey == "gho_test_copilot_token_123")
    #expect(fableModel.supportsVision == true)
    #expect(fableModel.input == ["text", "image"])
    #expect(fableModel.contextWindow == 1_000_000)
    #expect(fableModel.maxTokens == 128_000)
    #expect(fableModel.headers["User-Agent"] == "GitHubCopilotChat/0.35.0")

    let fableClient = registry.createClient(named: "claude-fable-5")
    #expect(fableClient is AnthropicClient)
    #expect(fableClient.capabilities.supportsVision == true)

    // 2. 驗證純文字模型 input: ["text"]
    guard let textModel = models.first(where: { $0.id == "text-only-model" }) else {
      Issue.record("應能找到 text-only-model 模型")
      return
    }
    #expect(textModel.supportsVision == false)
    #expect(textModel.input == ["text"])
    let textClient = registry.createClient(named: "text-only-model")
    #expect(textClient.capabilities.supportsVision == false)

    // 3. 驗證 NVIDIA Nemotron VL 多模態模型
    guard let vlModel = models.first(where: { $0.id == "nvidia/nemotron-3.5-super-vl-120b-a12b" })
    else {
      Issue.record("應能找到 nvidia/nemotron-3.5-super-vl-120b-a12b 模型")
      return
    }
    #expect(vlModel.supportsVision == true)
    #expect(vlModel.apiKey == "nvapi-test-nvidia-key")
    #expect(vlModel.baseUrl == "https://integrate.api.nvidia.com/v1")
    let vlClient = registry.createClient(named: "nvidia/nemotron-3.5-super-vl-120b-a12b")
    #expect(vlClient is OpenAIClient)
    #expect(vlClient.capabilities.supportsVision == true)
  }

  @Test("✅ 跨檔案載入：.perch/models.json 優先於 .pi/models-store.json 且無重複項")
  func testPerchPriorityOverPiStore() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_priority_\(UUID().uuidString)")
    let perchAgentDir = tempDir.appendingPathComponent(".perch/agent")
    let piAgentDir = tempDir.appendingPathComponent(".pi/agent")
    try FileManager.default.createDirectory(at: perchAgentDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: piAgentDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // .perch 定義了客製化版本
    let perchModels = """
      {
        "providers": {
          "custom-provider": {
            "api": "openai-completions",
            "baseUrl": "https://custom.perch.com",
            "models": [
              {
                "id": "shared-model-id",
                "name": "Custom Perch Overridden Name",
                "input": ["text", "image"]
              }
            ]
          }
        }
      }
      """
    try perchModels.write(
      to: perchAgentDir.appendingPathComponent("models.json"), atomically: true, encoding: .utf8)

    // .pi/models-store.json 定義了相同 ID 的舊版及另一個獨有模型
    let piStore = """
      {
        "pi-provider": {
          "models": [
            {
              "id": "shared-model-id",
              "name": "Old Pi Name",
              "input": ["text"]
            },
            {
              "id": "unique-pi-model",
              "name": "Unique Pi Model",
              "input": ["text"]
            }
          ]
        }
      }
      """
    try piStore.write(
      to: piAgentDir.appendingPathComponent("models-store.json"), atomically: true, encoding: .utf8)

    let registry = ModelRegistry(customHomeURL: tempDir)
    let models = registry.loadedModels

    #expect(models.count == 2)
    let shared = models.first(where: { $0.id == "shared-model-id" })
    #expect(shared?.name == "Custom Perch Overridden Name")
    #expect(shared?.supportsVision == true)
    #expect(shared?.baseUrl == "https://custom.perch.com")

    let unique = models.first(where: { $0.id == "unique-pi-model" })
    #expect(unique != nil)
    #expect(unique?.name == "Unique Pi Model")
  }
}
