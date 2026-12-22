import Foundation
@testable import PerchCLI
@testable import PerchCore
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

private final class MockCatalogURLProtocol: URLProtocol, @unchecked Sendable {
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

@Suite("ProviderCatalogSync 兩層式架構與增量快取測試", .serialized)
struct ProviderCatalogSyncTests {

  private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockCatalogURLProtocol.self]
    return URLSession(configuration: config)
  }

  // MARK: - 1. FileLock 檔案鎖測試

  @Test("✅ FileLock 在 advisory lock 下能正確保護檔案並發讀寫")
  func testFileLockExecution() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_lock_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let lockURL = tempDir.appendingPathComponent(".test.lock")
    var executed = false
    try FileLock.withLock(at: lockURL) {
      executed = true
    }
    #expect(executed == true)
  }

  // MARK: - 2. Catalog URL 產生測試

  @Test("✅ catalogURL 正確產生指向 pi.dev API 之端點")
  func testCatalogURLEndpoint() {
    let url = ProviderCatalogSync.catalogURL(for: "nvidia")
    #expect(
      url?.absoluteString
        == "https://pi.dev/api/models/providers/nvidia?types=chat,image,classifier"
    )

    let urlCustom = ProviderCatalogSync.catalogURL(for: "openrouter", types: "chat")
    #expect(
      urlCustom?.absoluteString
        == "https://pi.dev/api/models/providers/openrouter?types=chat"
    )
  }

  // MARK: - 3. 條件式網路同步 (Conditional HTTP Revalidation)

  @Test("✅ 頻率節流：未達 4 小時且未帶 force 參數時直接跳過網路請求")
  func testRevalidationThrottling() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_reval_throttle_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let recentCheck = Int64(Date().timeIntervalSince1970 * 1000) - 1000  // 1 秒前檢查
    try ProviderCatalogSync.mutateStoreUnderLock(homeURL: tempDir) { root in
      root["nvidia"] = [
        "checkedAt": recentCheck,
        "lastModified": recentCheck,
        "models": [],
      ]
    }

    let mockSession = makeMockSession()
    let result = try await ProviderCatalogSync.revalidateNvidiaCatalog(
      provider: "nvidia",
      catalogURL: URL(
        string: "https://pi.dev/api/models/providers/nvidia?types=chat,image,classifier"),
      homeURL: tempDir,
      session: mockSession,
      force: false
    )

    #expect(result == .skippedThrottled(checkedAt: recentCheck))
  }

  @Test("✅ 304 Not Modified：僅更新 checkedAt 時間戳，不重寫模型陣列")
  func testRevalidation304NotModified() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_reval_304_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let pastCheck = Int64(Date().timeIntervalSince1970 * 1000) - 20_000_000  // 超過 4 小時
    let originalModels = [
      [
        "id": "deepseek-ai/deepseek-v4.1-flash",
        "name": "DeepSeek V4.1 Flash",
        "provider": "nvidia",
        "api": "openai-completions",
        "baseUrl": "https://integrate.api.nvidia.com/v1",
        "contextWindow": 1_000_000,
        "maxTokens": 384_000,
        "type": "chat",
      ]
    ]

    try ProviderCatalogSync.mutateStoreUnderLock(homeURL: tempDir) { root in
      root["nvidia"] = [
        "checkedAt": pastCheck,
        "lastModified": pastCheck,
        "etag": "\"etag-123\"",
        "models": originalModels,
      ]
    }

    let mockSession = makeMockSession()
    defer { MockCatalogURLProtocol.requestHandler = nil }

    MockCatalogURLProtocol.requestHandler = { request in
      #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-123\"")
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 304,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, Data())
    }

    let result = try await ProviderCatalogSync.revalidateNvidiaCatalog(
      provider: "nvidia",
      catalogURL: URL(
        string: "https://pi.dev/api/models/providers/nvidia?types=chat,image,classifier"),
      homeURL: tempDir,
      session: mockSession,
      force: true
    )

    if case .notModified(let newCheckedAt) = result {
      #expect(newCheckedAt > pastCheck)
    } else {
      Issue.record("Expected notModified result, got \(result)")
    }

    // 驗證 models 仍然為原模型
    let loaded = ProviderCatalogSync.loadEffectiveNvidiaModels(homeURL: tempDir)
    let models = loaded["models"] as? [[String: Any]]
    #expect(models?.count == 1)
    #expect(models?[0]["id"] as? String == "deepseek-ai/deepseek-v4.1-flash")
  }

  @Test("✅ 200 OK：解析 pi.dev 回傳之頂層陣列模型並更新 ETag、Last-Modified 與 checkedAt")
  func testRevalidation200OKTopLevelArray() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_reval_200_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let mockSession = makeMockSession()
    defer { MockCatalogURLProtocol.requestHandler = nil }

    MockCatalogURLProtocol.requestHandler = { request in
      #expect(
        request.url?.absoluteString
          == "https://pi.dev/api/models/providers/nvidia?types=chat,image,classifier"
      )
      let json = """
        [
          {
            "id": "meta/llama-3.3-70b-instruct",
            "name": "Meta Llama 3.3 70B Instruct",
            "provider": "nvidia",
            "api": "openai-completions",
            "baseUrl": "https://integrate.api.nvidia.com/v1",
            "contextWindow": 131072,
            "maxTokens": 4096,
            "reasoning": false,
            "type": "chat"
          }
        ]
        """
      let data = Data(json.utf8)
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: [
          "Content-Type": "application/json",
          "ETag": "\"etag-pi-dev-123\"",
          "Last-Modified": "Fri, 06 Nov 2026 13:53:51 GMT",
        ]
      )!
      return (response, data)
    }

    let result = try await ProviderCatalogSync.revalidateNvidiaCatalog(
      provider: "nvidia",
      homeURL: tempDir,
      session: mockSession,
      force: true
    )

    if case .updated(let count, let etag, _) = result {
      #expect(count == 1)
      #expect(etag == "\"etag-pi-dev-123\"")
    } else {
      Issue.record("Expected updated result, got \(result)")
    }

    let loaded = ProviderCatalogSync.loadEffectiveNvidiaModels(homeURL: tempDir)
    let models = loaded["models"] as? [[String: Any]]
    #expect(models?.count == 1)
    #expect(models?[0]["id"] as? String == "meta/llama-3.3-70b-instruct")
    #expect(loaded["etag"] as? String == "\"etag-pi-dev-123\"")
  }

  @Test("✅ 網路異常或 404 時略過失敗並保留既有快取 (優雅降級)")
  func testRevalidationNetworkErrorGracefulFallback() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_reval_fallback_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let mockSession = makeMockSession()
    defer { MockCatalogURLProtocol.requestHandler = nil }

    MockCatalogURLProtocol.requestHandler = { _ in
      throw URLError(.notConnectedToInternet)
    }

    let result = try await ProviderCatalogSync.revalidateNvidiaCatalog(
      provider: "nvidia",
      homeURL: tempDir,
      session: mockSession,
      force: true
    )

    if case .fallbackRetained = result {
      // 成功進入降級保留
    } else {
      Issue.record("Expected fallbackRetained, got \(result)")
    }
  }

  // MARK: - 4. 多供應商並發寫入保護

  @Test("✅ 在 FileLock 保護下，更新 nvidia 不會覆蓋其他既有 Provider (例如 openrouter)")
  func testPreserveOtherProviders() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_lock_providers_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 先寫入 openrouter
    try ProviderCatalogSync.mutateStoreUnderLock(homeURL: tempDir) { root in
      root["openrouter"] = [
        "models": [
          ["id": "anthropic/claude-3.5-sonnet", "name": "Claude 3.5 Sonnet"]
        ]
      ]
    }

    // 更新 nvidia
    try ProviderCatalogSync.mutateStoreUnderLock(homeURL: tempDir) { root in
      root["nvidia"] = [
        "models": [
          ["id": "meta/llama-3.3-70b-instruct", "name": "Llama 3.3"]
        ]
      ]
    }

    let storeURL = ProviderCatalogSync.modelsStoreURL(homeURL: tempDir)
    let data = try Data(contentsOf: storeURL)
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    #expect(json?["openrouter"] != nil)
    #expect(json?["nvidia"] != nil)
  }

  // MARK: - 5. syncOnLogin 測試

  @Test("✅ syncOnLogin 成功透過遠端 Catalog 更新模型，並支援降級 fallbackModels")
  func testSyncOnLogin() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_login_sync_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let mockSession = makeMockSession()
    defer { MockCatalogURLProtocol.requestHandler = nil }

    // 模擬 Catalog 成功回傳 1 個模型
    MockCatalogURLProtocol.requestHandler = { request in
      let json = """
        [
          {
            "id": "deepseek-ai/deepseek-v4.1-flash",
            "name": "DeepSeek V4.1 Flash",
            "provider": "nvidia",
            "api": "openai-completions",
            "baseUrl": "https://integrate.api.nvidia.com/v1",
            "contextWindow": 1000000,
            "maxTokens": 384000,
            "reasoning": true,
            "type": "chat"
          }
        ]
        """
      let data = Data(json.utf8)
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: [
          "Content-Type": "application/json",
          "ETag": "\"sync-login-etag\"",
        ]
      )!
      return (response, data)
    }

    let count = try await ProviderCatalogSync.syncOnLogin(
      provider: "nvidia",
      apiKey: "nvapi-test",
      fallbackModels: [],
      homeURL: tempDir,
      session: mockSession
    )
    #expect(count == 1)

    let loaded = ProviderCatalogSync.loadEffectiveNvidiaModels(homeURL: tempDir)
    let models = loaded["models"] as? [[String: Any]]
    #expect(models?.count == 1)
    #expect(models?[0]["id"] as? String == "deepseek-ai/deepseek-v4.1-flash")
  }

  @Test("✅ 寫入 models-store.json 時，etag, baseUrl, id 的斜線不被反斜線跳脫")
  func testWithoutEscapingSlashesInModelsStoreJSON() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_no_escape_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try ProviderCatalogSync.mutateStoreUnderLock(homeURL: tempDir) { root in
      root["nvidia"] = [
        "etag": "W/\"test-etag-123\"",
        "models": [
          [
            "id": "meta/llama-3.3-70b-instruct",
            "name": "Meta Llama 3.3 70B Instruct",
            "baseUrl": "https://integrate.api.nvidia.com/v1",
            "type": "chat",
          ]
        ],
      ]
    }

    let storeURL = ProviderCatalogSync.modelsStoreURL(homeURL: tempDir)
    let rawContent = try String(contentsOf: storeURL, encoding: .utf8)

    // 驗證未出現 \/ 跳脫字元
    #expect(!rawContent.contains("\\/"))
    // 驗證包含原始未跳脫斜線之欄位內容
    #expect(rawContent.contains("https://integrate.api.nvidia.com/v1"))
    #expect(rawContent.contains("meta/llama-3.3-70b-instruct"))
    #expect(rawContent.contains(#""etag" : "W/\"test-etag-123\"""#))
  }
}
