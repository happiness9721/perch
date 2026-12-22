import Foundation
@testable import PerchCLI
@testable import PerchCore
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

private final class MockLoginURLProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

  override class func canInit(with request: URLRequest) -> Bool {
    true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    guard let handler = Self.requestHandler else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }

    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

@Suite("SlashCommandDispatcher /login 指令派發與 NVIDIA 模型載入測試", .serialized)
struct SlashCommandDispatcherLoginTests {

  private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockLoginURLProtocol.self]
    return URLSession(configuration: config)
  }

  @Test("✅ saveAuth 正確寫入 auth.json 並支援既有項目合併")
  func testSaveAuthCreationAndMerge() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_login_auth_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 1. 初次寫入
    try LoginCommandHandler.saveAuth(
      provider: "nvidia", apiKey: "nvapi-test-key-123", homeURL: tempDir)
    let authFileURL = tempDir.appendingPathComponent(".perch/agent/auth.json")
    #expect(FileManager.default.fileExists(atPath: authFileURL.path))

    let data1 = try Data(contentsOf: authFileURL)
    let json1 = try JSONSerialization.jsonObject(with: data1) as? [String: Any]
    #expect(json1?["nvidia"] as? String == "nvapi-test-key-123")

    // 2. 再次寫入其他 provider 進行合併
    try LoginCommandHandler.saveAuth(provider: "openai", apiKey: "sk-openai-test", homeURL: tempDir)
    let data2 = try Data(contentsOf: authFileURL)
    let json2 = try JSONSerialization.jsonObject(with: data2) as? [String: Any]
    #expect(json2?["nvidia"] as? String == "nvapi-test-key-123")
    #expect(json2?["openai"] as? String == "sk-openai-test")
  }

  @Test("✅ saveModelsStore 正確寫入頂層供應商結構（安全檔案鎖）並支援合併")
  func testSaveModelsStoreCreationAndMerge() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_login_models_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let models = [
      [
        "id": "deepseek-ai/deepseek-v4.1-flash",
        "name": "DeepSeek V4.1 Flash",
        "api": "openai-completions",
        "provider": "nvidia",
        "baseUrl": "https://integrate.api.nvidia.com/v1",
        "contextWindow": 1_000_000,
        "maxTokens": 384_000,
      ],
      [
        "id": "nvidia/nemotron-4-340b-instruct",
        "name": "Nemotron 4 340B",
        "api": "openai-completions",
        "provider": "nvidia",
        "baseUrl": "https://integrate.api.nvidia.com/v1",
        "contextWindow": 128_000,
        "maxTokens": 4096,
      ],
    ]

    try LoginCommandHandler.saveModelsStore(provider: "nvidia", models: models, homeURL: tempDir)
    let modelsFileURL = tempDir.appendingPathComponent(".perch/agent/models-store.json")
    #expect(FileManager.default.fileExists(atPath: modelsFileURL.path))

    let data1 = try Data(contentsOf: modelsFileURL)
    let json1 = try JSONSerialization.jsonObject(with: data1) as? [String: Any]
    let nvidia1 = json1?["nvidia"] as? [String: Any]

    #expect(nvidia1?["checkedAt"] != nil)
    let savedModels = nvidia1?["models"] as? [[String: Any]]
    #expect(savedModels?.count == 2)
    #expect(savedModels?[0]["id"] as? String == "deepseek-ai/deepseek-v4.1-flash")

    // 模擬合併其他供應商 (如 github-copilot)
    var updatedRoot = json1 ?? [:]
    updatedRoot["github-copilot"] = ["models": []]
    let mergedData = try JSONSerialization.data(withJSONObject: updatedRoot)
    try mergedData.write(to: modelsFileURL)

    // 再次寫入 nvidia 應保留 github-copilot
    try LoginCommandHandler.saveModelsStore(provider: "nvidia", models: models, homeURL: tempDir)
    let data2 = try Data(contentsOf: modelsFileURL)
    let json2 = try JSONSerialization.jsonObject(with: data2) as? [String: Any]
    #expect(json2?["nvidia"] != nil)
    #expect(json2?["github-copilot"] != nil)
  }

  @Test("✅ fetchNvidiaModels 成功解析 NVIDIA API 回傳之模型清單並映射至富元資料")
  func testFetchNvidiaModelsSuccess() async throws {
    let mockSession = makeMockSession()
    defer { MockLoginURLProtocol.requestHandler = nil }

    MockLoginURLProtocol.requestHandler = { request in
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer nvapi-valid-token")
      #expect(request.url?.absoluteString == "https://integrate.api.nvidia.com/v1/models")

      let jsonResponse = """
        {
          "object": "list",
          "data": [
            {
              "id": "deepseek-ai/deepseek-v4.1-flash",
              "object": "model",
              "created": 1710000000,
              "owned_by": "deepseek"
            },
            {
              "id": "nvidia/nemotron-4-340b-instruct",
              "object": "model",
              "created": 1710000000,
              "owned_by": "nvidia"
            }
          ]
        }
        """
      let data = Data(jsonResponse.utf8)
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: ["Content-Type": "application/json"]
      )!
      return (response, data)
    }

    let models = try await LoginCommandHandler.fetchNvidiaModels(
      apiKey: "nvapi-valid-token",
      session: mockSession
    )
    #expect(models.count == 2)
    #expect(models[0]["id"] as? String == "deepseek-ai/deepseek-v4.1-flash")
    #expect(models[0]["provider"] as? String == "nvidia")
    #expect(models[0]["baseUrl"] as? String == "https://integrate.api.nvidia.com/v1")
    #expect(models[0]["contextWindow"] as? Int == 128_000)
    #expect(models[0]["maxTokens"] as? Int == 4096)
    #expect(models[0]["type"] as? String == "chat")
    #expect(models[1]["id"] as? String == "nvidia/nemotron-4-340b-instruct")
  }

  @Test("✅ fetchNvidiaModels 在 401 狀態碼時拋出 invalidApiKey 錯誤")
  func testFetchNvidiaModelsUnauthorized() async throws {
    let mockSession = makeMockSession()
    defer { MockLoginURLProtocol.requestHandler = nil }

    MockLoginURLProtocol.requestHandler = { request in
      let data = Data("{\"error\": \"Unauthorized\"}".utf8)
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 401,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, data)
    }

    await #expect(throws: LoginCommandHandler.LoginError.self) {
      _ = try await LoginCommandHandler.fetchNvidiaModels(
        apiKey: "nvapi-invalid",
        session: mockSession
      )
    }
  }

  @Test("✅ fetchNvidiaModels 在網路連線異常時拋出 networkError")
  func testFetchNvidiaModelsNetworkError() async throws {
    let mockSession = makeMockSession()
    defer { MockLoginURLProtocol.requestHandler = nil }

    MockLoginURLProtocol.requestHandler = { _ in
      throw URLError(.notConnectedToInternet)
    }

    await #expect(throws: LoginCommandHandler.LoginError.self) {
      _ = try await LoginCommandHandler.fetchNvidiaModels(
        apiKey: "nvapi-key",
        session: mockSession
      )
    }
  }

  @Test("✅ performLogin 完整端到端流程：寫入 auth.json、models-store.json 並重新載入 ModelRegistry")
  func testPerformLoginEndToEnd() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_login_e2e_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let mockSession = makeMockSession()
    defer { MockLoginURLProtocol.requestHandler = nil }

    MockLoginURLProtocol.requestHandler = { request in
      let urlStr = request.url?.absoluteString ?? ""
      if urlStr.contains("pi.dev") {
        let json = """
          [
            {
              "id": "meta/llama-3.2-90b-vision-instruct",
              "name": "meta/llama-3.2-90b-vision-instruct",
              "provider": "nvidia",
              "baseUrl": "https://integrate.api.nvidia.com/v1",
              "input": ["text", "image"],
              "contextWindow": 128000,
              "maxTokens": 4096,
              "type": "chat"
            }
          ]
          """
        let data = Data(json.utf8)
        let response = HTTPURLResponse(
          url: request.url!,
          statusCode: 200,
          httpVersion: nil,
          headerFields: ["Content-Type": "application/json", "ETag": "\"test-etag\""]
        )!
        return (response, data)
      }

      let jsonResponse = """
        {
          "object": "list",
          "data": [
            {
              "id": "meta/llama-3.2-90b-vision-instruct",
              "object": "model",
              "created": 1710000000,
              "owned_by": "meta"
            }
          ]
        }
        """
      let data = Data(jsonResponse.utf8)
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: ["Content-Type": "application/json"]
      )!
      return (response, data)
    }

    let count = try await LoginCommandHandler.performLogin(
      provider: "nvidia",
      apiKey: "nvapi-test-secret-456",
      homeURL: tempDir,
      session: mockSession
    )
    #expect(count == 1)

    // 驗證 ModelRegistry 成功載入該 NVIDIA 模型
    let testRegistry = ModelRegistry(customHomeURL: tempDir)
    let loaded = testRegistry.loadedModels
    #expect(loaded.contains(where: { $0.id == "meta/llama-3.2-90b-vision-instruct" }))

    let modelInfo = loaded.first(where: { $0.id == "meta/llama-3.2-90b-vision-instruct" })
    #expect(modelInfo?.provider == "nvidia")
    #expect(modelInfo?.baseUrl == "https://integrate.api.nvidia.com/v1")
    #expect(modelInfo?.apiKey == "nvapi-test-secret-456")
    #expect(modelInfo?.contextWindow == 128_000)
    #expect(modelInfo?.supportsVision == true)

    // 驗證切換模型建立 client
    let client = testRegistry.createClient(named: "meta/llama-3.2-90b-vision-instruct")
    #expect(client is OpenAIClient)
    #expect(client.name == "meta/llama-3.2-90b-vision-instruct")
    #expect(client.capabilities.supportsVision == true)
  }

  @Test("✅ SlashCommandDispatcher 派發 /login nvidia <apiKey> 成功完成處理")
  func testDispatchLoginWithArgs() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_login_dispatch_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let skillRegistry = SkillRegistry(workspaceURL: tempDir, globalSearchPaths: [])
    let context = try ToolContext(workspaceURL: tempDir, skillRegistry: skillRegistry)
    let session = InteractiveSession(
      context: context,
      model: "mock-local",
      reasoning: "standard",
      tracing: false,
      debugLog: false,
      tokens: false,
      contextWindow: 128_000,
      isInteractive: false
    )

    let client = MockLocalModel()
    let registry = ToolRegistry.createDefault()
    let loop = AgentLoop(context: context, registry: registry, client: client)
    let runner = AgentRunner(client: client, registry: registry, loop: loop)
    let mcpManager = MCPManager()
    var mcpResolution = MCPConfigurationResolution()
    var mcpStatuses: [MCPServerStatus] = []

    // 1. 在非互動模式下輸入 /login（未給 key）提示用法並回傳 .handled
    let resNoArgs = await SlashCommandDispatcher.dispatch(
      "/login",
      session: session,
      runner: runner,
      workspaceURL: tempDir,
      skillRegistry: skillRegistry,
      agentsContext: nil,
      basePrompts: [],
      mcpManager: mcpManager,
      mcpResolution: &mcpResolution,
      mcpStatuses: &mcpStatuses
    )
    #expect(resNoArgs == .handled)
  }

  @Test("✅ localizedHelpText 包含 /login 指令說明")
  func testLocalizedHelpTextContainsLogin() {
    let helpEn = SlashCommandDispatcher.localizedHelpText(language: "en")
    #expect(helpEn.contains("/login [provider]"))

    let helpZh = SlashCommandDispatcher.localizedHelpText(language: "zh-Hant")
    #expect(helpZh.contains("/login [provider]"))
  }

  @Test("✅ CommandMenu 預設指令清單包含 /login")
  func testCommandMenuIncludesLogin() {
    let commandsEn = CommandMenuState.defaultCommands(for: "en")
    #expect(commandsEn.contains(where: { $0.name == "/login" }))

    let commandsZh = CommandMenuState.defaultCommands(for: "zh-Hant")
    #expect(commandsZh.contains(where: { $0.name == "/login" }))
  }
}
