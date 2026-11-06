import Foundation

public struct PerchModelInfo: Sendable, Equatable {
  public let id: String
  public let name: String
  public let provider: String
  public let api: String
  public let baseUrl: String
  public let apiKey: String
  public let headers: [String: String]
  public let reasoning: Bool
  public let contextWindow: Int
  public let maxTokens: Int
  public let timeoutSeconds: TimeInterval?
  /// 是否支援視覺（可處理圖片附件）
  public let supportsVision: Bool

  public init(
    id: String,
    name: String,
    provider: String,
    api: String,
    baseUrl: String,
    apiKey: String,
    headers: [String: String] = [:],
    reasoning: Bool = false,
    contextWindow: Int = 128_000,
    maxTokens: Int = 4096,
    timeoutSeconds: TimeInterval? = nil,
    supportsVision: Bool = false
  ) {
    self.id = id
    self.name = name
    self.provider = provider
    self.api = api
    self.baseUrl = baseUrl
    self.apiKey = apiKey
    self.headers = headers
    self.reasoning = reasoning
    self.contextWindow = contextWindow
    self.maxTokens = maxTokens
    self.timeoutSeconds = timeoutSeconds
    self.supportsVision = supportsVision
  }
}

public final class ModelRegistry: @unchecked Sendable {
  public static let shared = ModelRegistry()

  public private(set) var loadedModels: [PerchModelInfo] = []
  private let lock = NSLock()

  public init(customHomeURL: URL? = nil) {
    self.loadedModels = Self.loadModels(fromHomeURL: customHomeURL)
  }

  public func reload(fromHomeURL homeURL: URL? = nil) {
    lock.lock()
    defer { lock.unlock() }
    self.loadedModels = Self.loadModels(fromHomeURL: homeURL)
  }

  public func createClient(
    named name: String,
    traceHandler: (@Sendable (String, String) -> Void)? = nil
  ) -> any LLMClient {
    lock.lock()
    let models = loadedModels
    lock.unlock()

    if name == "mock-local" || name == "mock" {
      return MockLocalModel()
    }

    if let info = models.first(where: { $0.id == name || $0.name == name }) {
      if info.api == "openai-completions" || info.api.contains("openai") {
        let timeout = info.timeoutSeconds ?? (info.reasoning ? 300.0 : 120.0)
        return OpenAIClient(
          name: info.name,
          modelId: info.id,
          baseUrl: info.baseUrl,
          apiKey: info.apiKey,
          customHeaders: info.headers,
          contextWindow: info.contextWindow,
          timeoutInterval: timeout,
          traceHandler: traceHandler,
          supportsVision: info.supportsVision
        )
      }
    }

    // Fallback for unknown models
    return MockLocalModel()
  }

  public var availableModelSummaries: [(id: String, name: String, contextWindow: Int)] {
    lock.lock()
    defer { lock.unlock() }
    var list: [(id: String, name: String, contextWindow: Int)] = [
      ("mock-local", "Mock Local Model (Testing)", 32_768)
    ]
    for m in loadedModels {
      list.append((m.id, m.name, m.contextWindow))
    }
    return list
  }

  // MARK: - Private Loading Helpers

  private static func loadModels(fromHomeURL customHomeURL: URL?) -> [PerchModelInfo] {
    let homeURL = customHomeURL ?? FileManager.default.homeDirectoryForCurrentUser
    let authMap = loadAuth(fromHomeURL: homeURL)

    // Locate models.json
    let candidateModelsURLs = [
      homeURL.appendingPathComponent(".perch/agent/models.json"),
      homeURL.appendingPathComponent(".perch/agent.models.json"),
      homeURL.appendingPathComponent(".perch/models.json"),
    ]

    guard
      let modelsURL = candidateModelsURLs.first(where: {
        FileManager.default.fileExists(atPath: $0.path)
      }),
      let data = try? Data(contentsOf: modelsURL),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let providers = json["providers"] as? [String: [String: Any]]
    else {
      return []
    }

    var result: [PerchModelInfo] = []

    for (providerName, providerDict) in providers {
      let api = (providerDict["api"] as? String) ?? "openai-completions"
      let apiKeyReference = (providerDict["apiKey"] as? String) ?? providerName
      let baseUrl = (providerDict["baseUrl"] as? String) ?? ""
      let providerHeaders = (providerDict["headers"] as? [String: String]) ?? [:]

      // Resolve API key
      let resolvedKey = resolveApiKey(
        keyRef: apiKeyReference, providerName: providerName, authMap: authMap)

      guard let modelsList = providerDict["models"] as? [[String: Any]] else {
        continue
      }

      for modelDict in modelsList {
        guard let id = modelDict["id"] as? String else { continue }
        let name = (modelDict["name"] as? String) ?? id
        let reasoning = (modelDict["reasoning"] as? Bool) ?? false
        let contextWindow = (modelDict["contextWindow"] as? Int) ?? 128_000
        let maxTokens = (modelDict["maxTokens"] as? Int) ?? 4096
        let customTimeout =
          (modelDict["timeout"] as? Double)
          ?? (modelDict["timeoutSeconds"] as? Double)
          ?? (modelDict["timeout_seconds"] as? Double)
          ?? (modelDict["timeout"] as? Int).map(Double.init)
          ?? (modelDict["timeoutSeconds"] as? Int).map(Double.init)

        var combinedHeaders = providerHeaders
        if let modelHeaders = modelDict["headers"] as? [String: String] {
          combinedHeaders.merge(modelHeaders) { _, new in new }
        }

        result.append(
          PerchModelInfo(
            id: id,
            name: name,
            provider: providerName,
            api: api,
            baseUrl: baseUrl,
            apiKey: resolvedKey,
            headers: combinedHeaders,
            reasoning: reasoning,
            contextWindow: contextWindow,
            maxTokens: maxTokens,
            timeoutSeconds: customTimeout
          )
        )
      }
    }

    return result
  }

  private static func loadAuth(fromHomeURL homeURL: URL) -> [String: String] {
    let candidateAuthURLs = [
      homeURL.appendingPathComponent(".perch/agent/auth.json"),
      homeURL.appendingPathComponent(".perch/agent.auth.json"),
      homeURL.appendingPathComponent(".perch/auth.json"),
    ]

    guard
      let authURL = candidateAuthURLs.first(where: {
        FileManager.default.fileExists(atPath: $0.path)
      }),
      let data = try? Data(contentsOf: authURL),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return [:]
    }

    var keyMap: [String: String] = [:]
    for (k, val) in json {
      if let keyStr = val as? String {
        keyMap[k] = keyStr
      } else if let dict = val as? [String: Any] {
        if let keyStr = (dict["key"] as? String) ?? (dict["apiKey"] as? String) {
          keyMap[k] = keyStr
        }
      }
    }
    return keyMap
  }

  private static func resolveApiKey(keyRef: String, providerName: String, authMap: [String: String])
    -> String
  {
    if let key = authMap[keyRef] ?? authMap[providerName] {
      return key
    }
    if let envKey = ProcessInfo.processInfo.environment[keyRef]
      ?? ProcessInfo.processInfo.environment["\(providerName.uppercased())_API_KEY"]
    {
      return envKey
    }
    if keyRef.hasPrefix("sk-") || keyRef.hasPrefix("nvapi-") {
      return keyRef
    }
    return ""
  }
}
