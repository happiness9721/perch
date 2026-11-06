import Foundation

/// User preferences and harness defaults loaded from `settings.json`
public struct AgentSettings: Sendable, Equatable {
  public var defaultModel: String?
  public var defaultProvider: String?
  public var language: String?
  public var reasoningTier: String?
  public var enableTracing: Bool?
  public var showTokenUsage: Bool?
  public var enableTaskCompletionSound: Bool?
  public var enableDebugLog: Bool?
  public var enableSandboxedBash: Bool?

  public init(
    defaultModel: String? = nil,
    defaultProvider: String? = nil,
    language: String? = nil,
    reasoningTier: String? = nil,
    enableTracing: Bool? = nil,
    showTokenUsage: Bool? = nil,
    enableTaskCompletionSound: Bool? = nil,
    enableDebugLog: Bool? = nil,
    enableSandboxedBash: Bool? = nil
  ) {
    self.defaultModel = defaultModel
    self.defaultProvider = defaultProvider
    self.language = language
    self.reasoningTier = reasoningTier
    self.enableTracing = enableTracing
    self.showTokenUsage = showTokenUsage
    self.enableTaskCompletionSound = enableTaskCompletionSound
    self.enableDebugLog = enableDebugLog
    self.enableSandboxedBash = enableSandboxedBash
  }

  /// System prompt directive specifying user's preferred communication language
  public var languageInstruction: String? {
    guard let lang = language?.trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty else {
      return nil
    }

    let lower = lang.lowercased()
    let targetLang: String
    if lower == "zh-tw" || lower == "zh_tw" || lower == "traditional chinese"
      || lower == "繁體中文" || lower == "正體中文"
    {
      targetLang = "Traditional Chinese (繁體中文, 台灣)"
    } else if lower == "zh-cn" || lower == "zh_cn" || lower == "simplified chinese"
      || lower == "簡體中文" || lower == "简体中文"
    {
      targetLang = "Simplified Chinese (简体中文)"
    } else if lower == "en" || lower == "english" {
      targetLang = "English"
    } else if lower == "ja" || lower == "japanese" || lower == "日文" || lower == "日本語" {
      targetLang = "Japanese (日本語)"
    } else {
      targetLang = lang
    }

    return """
      # Communication Preference
      The user prefers communication in \(targetLang). Always communicate, explain, and respond in \(targetLang) unless explicitly requested otherwise for a specific task.
      """
  }

  /// Load settings from workspace or user home directory
  public static func load(
    workspaceURL: URL? = nil,
    customHomeURL: URL? = nil
  ) -> AgentSettings {
    let homeURL = customHomeURL ?? FileManager.default.homeDirectoryForCurrentUser
    var candidateURLs: [URL] = []

    if let ws = workspaceURL {
      candidateURLs.append(ws.appendingPathComponent(".perch/agent/settings.json"))
      candidateURLs.append(ws.appendingPathComponent(".perch/settings.json"))
    }

    candidateURLs.append(homeURL.appendingPathComponent(".perch/agent/settings.json"))
    candidateURLs.append(homeURL.appendingPathComponent(".perch/agent.settings.json"))
    candidateURLs.append(homeURL.appendingPathComponent(".perch/settings.json"))

    for url in candidateURLs {
      if FileManager.default.fileExists(atPath: url.path),
        let data = try? Data(contentsOf: url),
        let settings = parse(data: data)
      {
        return settings
      }
    }

    return AgentSettings()
  }

  /// Parse settings JSON data supporting primary names and aliases
  public static func parse(data: Data) -> AgentSettings? {
    guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return nil
    }

    let model = (json["defaultModel"] as? String) ?? (json["model"] as? String)
    let provider = (json["defaultProvider"] as? String) ?? (json["provider"] as? String)

    let lang =
      (json["language"] as? String)
      ?? (json["userLanguage"] as? String)
      ?? (json["communicationLanguage"] as? String)

    let reasoning =
      (json["reasoningTier"] as? String)
      ?? (json["reasoning"] as? String)
      ?? (json["defaultReasoning"] as? String)

    let tracing =
      (json["enableTracing"] as? Bool)
      ?? (json["tracing"] as? Bool)

    let tokens =
      (json["showTokenUsage"] as? Bool)
      ?? (json["tokens"] as? Bool)
      ?? (json["showTokens"] as? Bool)

    let sound =
      (json["enableTaskCompletionSound"] as? Bool)
      ?? (json["taskCompletionSound"] as? Bool)
      ?? (json["completionSound"] as? Bool)

    let debugLog =
      (json["enableDebugLog"] as? Bool)
      ?? (json["debugLog"] as? Bool)
      ?? (json["enableLogging"] as? Bool)

    let sandboxedBash =
      (json["enableSandboxedBash"] as? Bool)
      ?? (json["sandboxedBash"] as? Bool)
      ?? (json["sandboxBash"] as? Bool)

    return AgentSettings(
      defaultModel: model,
      defaultProvider: provider,
      language: lang,
      reasoningTier: reasoning,
      enableTracing: tracing,
      showTokenUsage: tokens,
      enableTaskCompletionSound: sound,
      enableDebugLog: debugLog,
      enableSandboxedBash: sandboxedBash
    )
  }
}
