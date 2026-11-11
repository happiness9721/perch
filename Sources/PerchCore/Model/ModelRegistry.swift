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
  public let input: [String]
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
    input: [String] = [],
    contextWindow: Int = 128_000,
    maxTokens: Int = 4096,
    timeoutSeconds: TimeInterval? = nil,
    supportsVision: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.provider = provider
    self.api = api
    self.baseUrl = baseUrl
    self.apiKey = apiKey
    self.headers = headers
    self.reasoning = reasoning
    self.input = input
    self.contextWindow = contextWindow
    self.maxTokens = maxTokens
    self.timeoutSeconds = timeoutSeconds
    if let explicitVision = supportsVision {
      self.supportsVision = explicitVision
    } else {
      self.supportsVision = input.contains(where: {
        let lower = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "image" || lower == "images" || lower == "vision"
      })
    }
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

    let nameLower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if nameLower == "mock-local" || nameLower == "mock" || nameLower == "mock-lock" {
      return MockLocalModel(traceHandler: traceHandler)
    }

    if let info = models.first(where: {
      $0.id == name || $0.name == name
        || $0.id.lowercased() == name.lowercased()
        || $0.name.lowercased() == name.lowercased()
    }) {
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
        var base = info.baseUrl
        if base.isEmpty {
          if providerLower == "openai" || apiLower.contains("openai") {
            base = "https://api.openai.com/v1"
          }
        }
        return OpenAIClient(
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
      }
    }

    // Fallback for unknown models
    return MockLocalModel(traceHandler: traceHandler)
  }

  public var availableModelSummaries: [(id: String, name: String, contextWindow: Int)] {
    availableModelSummaries(matching: nil)
  }

  public func availableModelSummaries(
    matching enabledModels: [String]? = nil
  ) -> [(id: String, name: String, contextWindow: Int)] {
    lock.lock()
    let models = loadedModels
    lock.unlock()

    var list: [(id: String, name: String, contextWindow: Int)] = [
      ("mock-local", "Mock Local Model (Testing)", 32_768)
    ]
    for m in models {
      list.append((m.id, m.name, m.contextWindow))
    }

    guard let enabled = enabledModels, !enabled.isEmpty else {
      return list
    }

    let enabledLower = Set(
      enabled.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    )
    var filtered = list.filter { item in
      enabledLower.contains(item.id.lowercased()) || enabledLower.contains(item.name.lowercased())
        || (item.id == "mock-local"
          && (enabledLower.contains("mock") || enabledLower.contains("mock-lock")))
    }

    if filtered.isEmpty {
      for e in enabled {
        let trimmed = e.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
          filtered.append((trimmed, trimmed, 128_000))
        }
      }
    }

    return filtered
  }

  // MARK: - Private Loading Helpers

  private static func loadModels(fromHomeURL customHomeURL: URL?) -> [PerchModelInfo] {
    let homeURL = customHomeURL ?? FileManager.default.homeDirectoryForCurrentUser
    let authMap = loadAuth(fromHomeURL: homeURL)

    // Locate candidate model config files
    let candidateModelsURLs = [
      homeURL.appendingPathComponent(".perch/agent/models.json"),
      homeURL.appendingPathComponent(".perch/agent.models.json"),
      homeURL.appendingPathComponent(".perch/models.json"),
      homeURL.appendingPathComponent(".perch/agent/models-store.json"),
      homeURL.appendingPathComponent(".perch/models-store.json"),
    ]

    var result: [PerchModelInfo] = []
    var seenIDs = Set<String>()

    for modelsURL in candidateModelsURLs {
      guard
        FileManager.default.fileExists(atPath: modelsURL.path),
        let data = try? Data(contentsOf: modelsURL),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else {
        continue
      }

      var adjustedJSON = json
      // 若包含 nvidia 區塊，依據冷啟動時間戳邏輯比對內建 Baseline 與本機快取
      if json["nvidia"] != nil || (json["providers"] as? [String: Any])?["nvidia"] != nil {
        let effectiveNv = ProviderCatalogSync.loadEffectiveNvidiaModels(homeURL: homeURL)
        if adjustedJSON["providers"] != nil, var prov = adjustedJSON["providers"] as? [String: Any]
        {
          prov["nvidia"] = effectiveNv
          adjustedJSON["providers"] = prov
        } else {
          adjustedJSON["nvidia"] = effectiveNv
        }
      }

      let parsed = parseModelsFromJSON(adjustedJSON, authMap: authMap)
      for model in parsed {
        if !seenIDs.contains(model.id) {
          seenIDs.insert(model.id)
          result.append(model)
        }
      }
    }

    // 若設定了 nvidia auth key 且尚未載入任何 nvidia 模型，進行冷啟動載入
    let hasNvidiaAuth = (authMap["nvidia"]?.isEmpty == false)
    let hasNvidiaModels = result.contains(where: { $0.provider == "nvidia" })
    if hasNvidiaAuth && !hasNvidiaModels {
      let effectiveNv = ProviderCatalogSync.loadEffectiveNvidiaModels(homeURL: homeURL)
      let nvJSON = ["nvidia": effectiveNv]
      let parsed = parseModelsFromJSON(nvJSON, authMap: authMap)
      for model in parsed {
        if !seenIDs.contains(model.id) {
          seenIDs.insert(model.id)
          result.append(model)
        }
      }
    }

    return result
  }

  private static func parseModelsFromJSON(
    _ json: [String: Any],
    authMap: [String: String]
  ) -> [PerchModelInfo] {
    // 支援格式 A：{ "providers": { "nvidia": { ... "models": [ ... ] } } }
    // 支援格式 B（頂層供應商結構）：{ "github-copilot": { "models": [ ... ] }, "openrouter": { ... } }
    // 支援格式 C：{ "models": [ ... ] }
    let providersDict: [String: [String: Any]]
    if let explicitProviders = json["providers"] as? [String: [String: Any]] {
      providersDict = explicitProviders
    } else {
      var inferred: [String: [String: Any]] = [:]
      for (key, val) in json {
        if let dict = val as? [String: Any], dict["models"] is [[String: Any]] {
          inferred[key] = dict
        }
      }
      if !inferred.isEmpty {
        providersDict = inferred
      } else if let directModels = json["models"] as? [[String: Any]] {
        providersDict = ["default": ["models": directModels]]
      } else {
        providersDict = [:]
      }
    }

    var result: [PerchModelInfo] = []

    for (providerName, providerDict) in providersDict {
      let providerApi = (providerDict["api"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines)
      let providerKeyRef =
        (providerDict["apiKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        ?? providerName
      let providerBaseUrl =
        (providerDict["baseUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let providerHeaders = (providerDict["headers"] as? [String: String]) ?? [:]

      guard let modelsList = providerDict["models"] as? [[String: Any]] else {
        continue
      }

      for modelDict in modelsList {
        guard
          let id = (modelDict["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !id.isEmpty
        else {
          continue
        }

        let name =
          (modelDict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? id

        // 模型層級 provider 優先，若無則繼承自 provider 鍵名
        let modelProvider = (modelDict["provider"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines)
        let effectiveProvider =
          (modelProvider?.isEmpty == false ? modelProvider : nil) ?? providerName

        // 模型層級 api 優先，若無則繼承自 provider
        let modelApi = (modelDict["api"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines)
        let effectiveApi =
          (modelApi?.isEmpty == false ? modelApi : nil) ?? (providerApi ?? "openai-completions")

        // 模型層級 baseUrl 優先，若無則繼承自 provider
        let modelBaseUrl = (modelDict["baseUrl"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines)
        var effectiveBaseUrl =
          (modelBaseUrl?.isEmpty == false ? modelBaseUrl : nil) ?? providerBaseUrl

        let apiLower = effectiveApi.lowercased()
        let provLower = effectiveProvider.lowercased()
        if effectiveBaseUrl.isEmpty {
          if apiLower.contains("anthropic") || apiLower.contains("claude")
            || provLower == "anthropic" || provLower == "claude"
          {
            effectiveBaseUrl = "https://api.anthropic.com"
          } else if apiLower.contains("gemini") || apiLower.contains("google")
            || provLower == "gemini" || provLower == "google"
          {
            effectiveBaseUrl = "https://generativelanguage.googleapis.com"
          } else if provLower == "openai" {
            effectiveBaseUrl = "https://api.openai.com/v1"
          }
        }

        // 解析 API Key：模型層級 apiKey 優先，次為 provider apiKey，最後依 provider 查表與環境變數
        let modelKeyRef = (modelDict["apiKey"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines)
        let keyRefToResolve = modelKeyRef ?? providerKeyRef
        let resolvedKey = resolveApiKey(
          keyRef: keyRefToResolve,
          providerName: effectiveProvider,
          authMap: authMap
        )

        let reasoning =
          (modelDict["reasoning"] as? Bool) ?? (providerDict["reasoning"] as? Bool) ?? false

        // 解析 input 與視覺能力（支援 pi 的 input: ["text", "image"] 格式）
        let inputList: [String]
        if let arr = modelDict["input"] as? [String] {
          inputList = arr
        } else if let single = modelDict["input"] as? String {
          inputList = [single]
        } else {
          inputList = []
        }

        let supportsVision: Bool
        if inputList.contains(where: {
          let lower = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
          return lower == "image" || lower == "images" || lower == "vision"
        }) {
          supportsVision = true
        } else if (modelDict["supportsVision"] as? Bool) == true
          || (modelDict["vision"] as? Bool) == true
          || (modelDict["multimodal"] as? Bool) == true
          || (modelDict["inputLimits"] as? [String: Any])?["images"] != nil
          || ((modelDict["compat"] as? [String: Any])?["supportsVision"] as? Bool) == true
        {
          supportsVision = true
        } else {
          supportsVision = false
        }

        let contextWindow =
          (modelDict["contextWindow"] as? Int)
          ?? (providerDict["contextWindow"] as? Int)
          ?? 128_000

        let maxTokens =
          (modelDict["maxTokens"] as? Int)
          ?? (providerDict["maxTokens"] as? Int)
          ?? 4096

        let customTimeout = parseTimeout(from: modelDict) ?? parseTimeout(from: providerDict)

        var combinedHeaders = providerHeaders
        if let modelHeaders = modelDict["headers"] as? [String: String] {
          combinedHeaders.merge(modelHeaders) { _, new in new }
        }

        result.append(
          PerchModelInfo(
            id: id,
            name: name,
            provider: effectiveProvider,
            api: effectiveApi,
            baseUrl: effectiveBaseUrl,
            apiKey: resolvedKey,
            headers: combinedHeaders,
            reasoning: reasoning,
            input: inputList,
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

  private static func parseTimeout(from dict: [String: Any]) -> Double? {
    if let d = dict["timeout"] as? Double { return d }
    if let d = dict["timeoutSeconds"] as? Double { return d }
    if let d = dict["timeout_seconds"] as? Double { return d }
    if let i = dict["timeout"] as? Int { return Double(i) }
    if let i = dict["timeoutSeconds"] as? Int { return Double(i) }
    if let i = dict["timeout_seconds"] as? Int { return Double(i) }
    return nil
  }

  private static func loadAuth(fromHomeURL homeURL: URL) -> [String: String] {
    let candidateAuthURLs = [
      homeURL.appendingPathComponent(".perch/agent/auth.json"),
      homeURL.appendingPathComponent(".perch/agent.auth.json"),
      homeURL.appendingPathComponent(".perch/auth.json"),
    ]

    var keyMap: [String: String] = [:]

    // 依逆序遍歷候選檔案，讓優先權最高（前面）的路徑覆蓋後面的鍵值
    for authURL in candidateAuthURLs.reversed() {
      guard
        FileManager.default.fileExists(atPath: authURL.path),
        let data = try? Data(contentsOf: authURL),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else {
        continue
      }

      for (k, val) in json {
        if let keyStr = val as? String {
          keyMap[k] = keyStr
        } else if let dict = val as? [String: Any] {
          // 支援 { "type": "api_key", "key": "..." }、OAuth { "access": "..." } 等標準結構
          if let keyStr = (dict["key"] as? String)
            ?? (dict["apiKey"] as? String)
            ?? (dict["token"] as? String)
            ?? (dict["access"] as? String)
            ?? (dict["accessToken"] as? String)
          {
            keyMap[k] = keyStr
          }
        }
      }
    }
    return keyMap
  }

  private static func resolveApiKey(
    keyRef: String,
    providerName: String,
    authMap: [String: String]
  ) -> String {
    // 1. authMap 完全比對
    if let key = authMap[keyRef] ?? authMap[providerName] {
      return key
    }
    let provLower = providerName.lowercased()
    let keyRefLower = keyRef.lowercased()
    if let key = authMap[keyRefLower] ?? authMap[provLower] {
      return key
    }

    // 供應商別名轉換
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
    } else if provLower == "github-copilot" || provLower == "copilot" {
      if let key = authMap["github-copilot"] ?? authMap["copilot"] {
        return key
      }
    }

    // 2. 環境變數解析
    let env = ProcessInfo.processInfo.environment
    let envSanitizedProv = providerName.replacingOccurrences(of: "-", with: "_").uppercased()
    let envSanitizedKeyRef = keyRef.replacingOccurrences(of: "-", with: "_").uppercased()

    if let envKey = env[keyRef]
      ?? env[envSanitizedKeyRef]
      ?? env["\(providerName.uppercased())_API_KEY"]
      ?? env["\(envSanitizedProv)_API_KEY"]
    {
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
    } else if provLower == "nvidia" {
      if let envKey = env["NVIDIA_API_KEY"] {
        return envKey
      }
    } else if provLower == "github-copilot" || provLower == "copilot" {
      if let envKey = env["GITHUB_TOKEN"] ?? env["COPILOT_API_KEY"] ?? env["GH_TOKEN"] {
        return envKey
      }
    }

    // 3. 原生金鑰前綴檢驗
    if keyRef.hasPrefix("sk-") || keyRef.hasPrefix("nvapi-") || keyRef.hasPrefix("AIza")
      || keyRef.hasPrefix("ghu_") || keyRef.hasPrefix("gho_")
    {
      return keyRef
    }
    return ""
  }
}
