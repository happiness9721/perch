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
      let timeout = info.timeoutSeconds ?? (info.reasoning ? 300.0 : 120.0)
      let apiLower = info.api.lowercased()
      let providerLower = info.provider.lowercased()

      if apiLower.contains("anthropic") || apiLower.contains("claude")
        || providerLower == "anthropic" || providerLower == "claude"
      {
        let base = info.baseUrl.isEmpty ? "https://api.anthropic.com" : info.baseUrl
        return AnthropicClient(
          name: info.name,
          modelId: info.id,
          baseUrl: base,
          apiKey: info.apiKey,
          customHeaders: info.headers,
          contextWindow: info.contextWindow,
          maxTokens: info.maxTokens,
          timeoutInterval: timeout,
          traceHandler: traceHandler,
          supportsVision: info.supportsVision
        )
      } else if apiLower.contains("gemini") || apiLower.contains("google")
        || providerLower == "gemini" || providerLower == "google"
      {
        let base =
          info.baseUrl.isEmpty ? "https://generativelanguage.googleapis.com" : info.baseUrl
        return GeminiClient(
          name: info.name,
          modelId: info.id,
          baseUrl: base,
          apiKey: info.apiKey,
          customHeaders: info.headers,
          contextWindow: info.contextWindow,
          timeoutInterval: timeout,
          traceHandler: traceHandler,
          supportsVision: info.supportsVision
        )
      } else {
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
      var baseUrl = (providerDict["baseUrl"] as? String) ?? ""
      let providerHeaders = (providerDict["headers"] as? [String: String]) ?? [:]

      let apiLower = api.lowercased()
      let providerLower = providerName.lowercased()
      if baseUrl.isEmpty {
        if apiLower.contains("anthropic") || apiLower.contains("claude")
          || providerLower == "anthropic" || providerLower == "claude"
        {
          baseUrl = "https://api.anthropic.com"
        } else if apiLower.contains("gemini") || apiLower.contains("google")
          || providerLower == "gemini" || providerLower == "google"
        {
          baseUrl = "https://generativelanguage.googleapis.com"
        }
      }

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
        let supportsVision =
          (modelDict["supportsVision"] as? Bool)
          ?? (modelDict["vision"] as? Bool)
          ?? false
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
            timeoutSeconds: customTimeout,
            supportsVision: supportsVision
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
    let provLower = providerName.lowercased()
    if provLower == "anthropic" || provLower == "claude" {
      if let key = authMap["anthropic"] ?? authMap["claude"] {
        return key
      }
    } else if provLower == "google" || provLower == "gemini" {
      if let key = authMap["gemini"] ?? authMap["google"] {
        return key
      }
    } else if provLower == "openai" {
      if let key = authMap["openai"] {
        return key
      }
    }

    let env = ProcessInfo.processInfo.environment
    if let envKey = env[keyRef] ?? env["\(providerName.uppercased())_API_KEY"] {
      return envKey
    }
    if provLower == "anthropic" || provLower == "claude" {
      if let envKey = env["ANTHROPIC_API_KEY"] ?? env["CLAUDE_API_KEY"] {
        return envKey
      }
    } else if provLower == "google" || provLower == "gemini" {
      if let envKey = env["GEMINI_API_KEY"] ?? env["GOOGLE_API_KEY"] ?? env["GOOGLE_AI_API_KEY"] {
        return envKey
      }
    } else if provLower == "openai" {
      if let envKey = env["OPENAI_API_KEY"] {
        return envKey
      }
    }

    if keyRef.hasPrefix("sk-") || keyRef.hasPrefix("nvapi-") || keyRef.hasPrefix("AIza") {
      return keyRef
    }
    return ""
  }
}
