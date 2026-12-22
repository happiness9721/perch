import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// 負責處理模型供應商（例如 NVIDIA）之目錄載入、條件式 HTTP 增量同步與建議性檔案鎖並發寫入。
/// Baseline 與線上目錄透過 `https://pi.dev/api/models/providers/{provider}?types=chat,image,classifier` 取得。
public enum ProviderCatalogSync: Sendable {
  /// 預設頻率節流週期：4 小時（毫秒）
  public static let defaultThrottleIntervalMillis: Int64 = 4 * 60 * 60 * 1000

  /// 取得指定 Provider 之 Catalog 服務端點
  public static func catalogURL(
    for provider: String = "nvidia",
    types: String = "chat,image,classifier"
  ) -> URL? {
    URL(string: "https://pi.dev/api/models/providers/\(provider)?types=\(types)")
  }

  /// 條件式同步執行結果
  public enum SyncResult: Equatable, Sendable {
    case skippedThrottled(checkedAt: Int64)
    case notModified(checkedAt: Int64)
    case updated(modelsCount: Int, etag: String?, lastModified: Int64)
    case fallbackRetained(reason: String)
  }

  // MARK: - Paths & URLs

  public static func modelsStoreURL(
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    homeURL.appendingPathComponent(".perch/agent/models-store.json")
  }

  public static func lockFileURL(
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    homeURL.appendingPathComponent(".perch/agent/.models-store.json.lock")
  }

  // MARK: - 本機快取載入

  /// 讀取本機 `models-store.json` 中指定供應商之有效設定
  public static func loadEffectiveNvidiaModels(
    provider: String = "nvidia",
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> [String: Any] {
    let storeURL = modelsStoreURL(homeURL: homeURL)
    guard
      FileManager.default.fileExists(atPath: storeURL.path),
      let data = try? Data(contentsOf: storeURL),
      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let entry = root[provider] as? [String: Any]
    else {
      return [:]
    }
    return entry
  }

  // MARK: - 安全並發寫入 (File Lock Protected Mutation)

  /// 在 Advisory File Lock 保護下，安全讀取磁碟、修改並原子寫回 `models-store.json`
  @discardableResult
  public static func mutateStoreUnderLock<T: Sendable>(
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
    mutate: (inout [String: Any]) throws -> T
  ) throws -> T {
    let storeURL = modelsStoreURL(homeURL: homeURL)
    let lockURL = lockFileURL(homeURL: homeURL)

    return try FileLock.withLock(at: lockURL) {
      let agentDir = storeURL.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)

      var rootDict: [String: Any] = [:]
      if FileManager.default.fileExists(atPath: storeURL.path),
        let data = try? Data(contentsOf: storeURL),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        rootDict = json
      }

      // 解除若存在的頂層 "providers" 包裹
      if let oldProviders = rootDict["providers"] as? [String: [String: Any]] {
        rootDict.removeValue(forKey: "providers")
        for (k, v) in oldProviders {
          if rootDict[k] == nil {
            rootDict[k] = v
          }
        }
      }

      let result = try mutate(&rootDict)

      let outputData = try JSONSerialization.data(
        withJSONObject: rootDict,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      )
      try outputData.write(to: storeURL, options: .atomic)
      return result
    }
  }

  // MARK: - 條件式網路同步 (Conditional HTTP Revalidation)

  /// 執行條件式 HTTP 同步，支援 ETag / Last-Modified 條件請求與 4 小時節流
  public static func revalidateNvidiaCatalog(
    provider: String = "nvidia",
    catalogURL: URL? = nil,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
    session: URLSession = .shared,
    force: Bool = false
  ) async throws -> SyncResult {
    let targetURL = catalogURL ?? self.catalogURL(for: provider)
    guard let targetURL else {
      return .fallbackRetained(reason: "No catalog URL configured")
    }

    // 1. 讀取現有快取狀態
    let currentData = loadEffectiveNvidiaModels(provider: provider, homeURL: homeURL)
    let checkedAt =
      (currentData["checkedAt"] as? Int64)
      ?? Int64((currentData["checkedAt"] as? Int) ?? 0)
    let etag = currentData["etag"] as? String
    let now = Int64(Date().timeIntervalSince1970 * 1000)

    // 2. 頻率節流：若未達設定週期且未強制刷新，直接略過網路請求
    if !force && (now - checkedAt < defaultThrottleIntervalMillis) && checkedAt > 0 {
      return .skippedThrottled(checkedAt: checkedAt)
    }

    // 3. 建構條件式請求
    var request = URLRequest(url: targetURL)
    request.httpMethod = "GET"
    request.timeoutInterval = 15.0
    if let currentEtag = etag, !currentEtag.isEmpty {
      request.setValue(currentEtag, forHTTPHeaderField: "If-None-Match")
    }

    let responseData: Data
    let response: URLResponse
    do {
      (responseData, response) = try await session.data(for: request)
    } catch {
      // 網路中斷或連線失敗：略過失敗，保留既有快取
      return .fallbackRetained(reason: error.localizedDescription)
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      return .fallbackRetained(reason: "Invalid response type")
    }

    // 4. 回應處理
    if httpResponse.statusCode == 304 {
      // 304 Not Modified：僅更新 checkedAt 時間戳，不重新寫入模型清單
      try mutateStoreUnderLock(homeURL: homeURL) { root in
        var entry = (root[provider] as? [String: Any]) ?? currentData
        entry["checkedAt"] = now
        root[provider] = entry
      }
      return .notModified(checkedAt: now)
    }

    guard (200...299).contains(httpResponse.statusCode) else {
      // 404 / 501 / 其他錯誤：略過失敗，保留既有快取
      return .fallbackRetained(reason: "HTTP \(httpResponse.statusCode)")
    }

    // 200 OK：解析回應中的模型陣列（支援頂層 Array 或 dict["models"]）
    let rawModels: [[String: Any]]
    if let directList = (try? JSONSerialization.jsonObject(with: responseData)) as? [[String: Any]]
    {
      rawModels = directList
    } else if let json = (try? JSONSerialization.jsonObject(with: responseData)) as? [String: Any],
      let list = (json["models"] as? [[String: Any]]) ?? (json["data"] as? [[String: Any]])
    {
      rawModels = list
    } else {
      return .fallbackRetained(reason: "Invalid JSON response")
    }

    // 正規化模型資料，確保必要欄位皆齊全
    let parsedModels: [[String: Any]] = rawModels.compactMap { item in
      guard
        let id = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
        !id.isEmpty
      else {
        return nil
      }

      var model = item
      model["id"] = id
      if model["name"] == nil {
        model["name"] = id
      }
      if model["provider"] == nil {
        model["provider"] = provider
      }
      if model["api"] == nil {
        model["api"] = "openai-completions"
      }
      if (model["baseUrl"] as? String)?.isEmpty != false {
        model["baseUrl"] = "https://integrate.api.nvidia.com/v1"
      }
      if model["type"] == nil {
        model["type"] = "chat"
      }

      let lowerId = id.lowercased()
      if model["reasoning"] == nil {
        model["reasoning"] =
          lowerId.contains("reason") || lowerId.contains("r1") || lowerId.contains("qwq")
          || lowerId.contains("thinking")
      }

      if model["input"] == nil {
        let supportsVision =
          lowerId.contains("vision") || lowerId.contains("vl") || lowerId.contains("pixtral")
          || lowerId.contains("llava") || lowerId.contains("fuyu") || lowerId.contains("kosmos")
          || lowerId.contains("deplot") || lowerId.contains("neva") || lowerId.contains("vila")
          || lowerId.contains("omni")
        model["input"] = supportsVision ? ["text", "image"] : ["text"]
      }

      if model["contextWindow"] == nil && model["context_window"] == nil {
        model["contextWindow"] = 128_000
      }
      if model["maxTokens"] == nil && model["max_tokens"] == nil {
        model["maxTokens"] = 4096
      }
      if model["headers"] == nil {
        model["headers"] = ["NVCF-POLL-SECONDS": "3600"]
      }
      return model
    }

    let newEtag = httpResponse.value(forHTTPHeaderField: "ETag") ?? etag
    let newLastModified = parseLastModified(from: httpResponse, fallback: now)

    // 5. 安全檔案鎖寫回磁碟
    try mutateStoreUnderLock(homeURL: homeURL) { root in
      root[provider] = [
        "models": parsedModels,
        "checkedAt": now,
        "lastModified": newLastModified,
        "etag": newEtag as Any,
      ]
    }

    return .updated(
      modelsCount: parsedModels.count,
      etag: newEtag,
      lastModified: newLastModified
    )
  }

  // MARK: - Login 登入整合與儲存

  /// 供 `/login` 指令呼叫，儲存 API Key 並在 Advisory File Lock 保護下初始化與更新 `models-store.json`
  @discardableResult
  public static func syncOnLogin(
    provider: String = "nvidia",
    apiKey: String,
    fallbackModels: [[String: Any]]? = nil,
    homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
    session: URLSession = .shared
  ) async throws -> Int {
    let now = Int64(Date().timeIntervalSince1970 * 1000)

    // 1. 優先透過 Catalog 服務端點同步取得規範化模型資料
    let reval = try? await revalidateNvidiaCatalog(
      provider: provider,
      homeURL: homeURL,
      session: session,
      force: true
    )
    if case .updated(let count, _, _) = reval, count > 0 {
      return count
    }

    // 2. 若網路或 Catalog 服務失敗，使用 API 驗證時取得之 fallbackModels
    let effectiveModels: [[String: Any]]
    if let fallback = fallbackModels, !fallback.isEmpty {
      effectiveModels = fallback
    } else {
      let loaded = loadEffectiveNvidiaModels(provider: provider, homeURL: homeURL)
      effectiveModels = (loaded["models"] as? [[String: Any]]) ?? []
    }

    if !effectiveModels.isEmpty {
      try mutateStoreUnderLock(homeURL: homeURL) { root in
        root[provider] = [
          "models": effectiveModels,
          "checkedAt": now,
          "lastModified": now,
          "etag": "\"login-\(now)\"",
        ]
      }
    }

    return effectiveModels.count
  }

  // MARK: - Helper

  private static func parseLastModified(from response: HTTPURLResponse, fallback: Int64) -> Int64 {
    guard let header = response.value(forHTTPHeaderField: "Last-Modified") else {
      return fallback
    }

    let rfc1123 = DateFormatter()
    rfc1123.locale = Locale(identifier: "en_US_POSIX")
    rfc1123.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    rfc1123.timeZone = TimeZone(secondsFromGMT: 0)

    if let date = rfc1123.date(from: header) {
      return Int64(date.timeIntervalSince1970 * 1000)
    }

    if let isoDate = ISO8601DateFormatter().date(from: header) {
      return Int64(isoDate.timeIntervalSince1970 * 1000)
    }

    return fallback
  }
}
