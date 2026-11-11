import Foundation

/// User preferences and harness defaults loaded from `settings.json`
public struct AgentSettings: Sendable, Equatable {
  public var defaultModel: String?
  public var enabledModels: [String]?
  public var language: String?
  public var reasoningTier: String?
  public var enableTracing: Bool?
  public var showTokenUsage: Bool?
  public var enableTaskCompletionSound: Bool?
  public var enableDebugLog: Bool?
  public var enableSandboxedBash: Bool?
  public var maxOutputLines: Int?

  public init(
    defaultModel: String? = nil,
    enabledModels: [String]? = nil,
    language: String? = nil,
    reasoningTier: String? = nil,
    enableTracing: Bool? = nil,
    showTokenUsage: Bool? = nil,
    enableTaskCompletionSound: Bool? = nil,
    enableDebugLog: Bool? = nil,
    enableSandboxedBash: Bool? = nil,
    maxOutputLines: Int? = nil
  ) {
    self.defaultModel = defaultModel
    self.enabledModels = enabledModels
    self.language = language
    self.reasoningTier = reasoningTier
    self.enableTracing = enableTracing
    self.showTokenUsage = showTokenUsage
    self.enableTaskCompletionSound = enableTaskCompletionSound
    self.enableDebugLog = enableDebugLog
    self.enableSandboxedBash = enableSandboxedBash
    self.maxOutputLines = maxOutputLines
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

  /// 程式碼屬性定義的固定順序，用於確保 settings.json 的 key 排序完全與程式碼定義一致
  public static let propertyOrder: [String] = [
    "defaultModel",
    "enabledModels",
    "language",
    "reasoningTier",
    "enableTracing",
    "showTokenUsage",
    "enableTaskCompletionSound",
    "enableDebugLog",
    "enableSandboxedBash",
    "maxOutputLines",
  ]

  /// 依據屬性名稱取得設定值（若為 nil 回傳 nil）
  public func value(forKey key: String) -> Any? {
    switch key {
    case "defaultModel": return defaultModel
    case "enabledModels": return enabledModels
    case "language": return language
    case "reasoningTier": return reasoningTier
    case "enableTracing": return enableTracing
    case "showTokenUsage": return showTokenUsage
    case "enableTaskCompletionSound": return enableTaskCompletionSound
    case "enableDebugLog": return enableDebugLog
    case "enableSandboxedBash": return enableSandboxedBash
    case "maxOutputLines": return maxOutputLines
    default: return nil
    }
  }

  /// 解析目前應啟用的模型名稱，優先順序為：命令列指定值 > defaultModel（若符合 enabledModels）> enabledModels 首項 > 預設 "mock-local"
  public func resolveModel(override: String? = nil, fallback: String = "mock-local") -> String {
    if let override, !override.isEmpty {
      return override
    }
    if let defaultModel {
      if let enabled = enabledModels, !enabled.isEmpty {
        if enabled.contains(where: { $0.caseInsensitiveCompare(defaultModel) == .orderedSame }) {
          return defaultModel
        } else if let first = enabled.first {
          return first
        }
      } else {
        return defaultModel
      }
    }
    return enabledModels?.first ?? fallback
  }

  /// 依據屬性名稱或編號設定值，傳入 nil、空字串、"unset"、"none" 或 "null" 表示不設定該欄位
  public mutating func setValue(_ value: Any?, forKey key: String) {
    let lower = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch lower {
    case "defaultmodel", "model", "1":
      self.defaultModel = Self.parseString(value)
    case "enabledmodels", "allowedmodels", "models":
      self.enabledModels = Self.parseStringArray(value)
    case "language", "userlanguage", "2":
      self.language = Self.parseString(value)
    case "reasoningtier", "reasoning", "3":
      self.reasoningTier = Self.parseString(value)
    case "enabletracing", "tracing", "4":
      self.enableTracing = Self.parseBool(value)
    case "showtokenusage", "tokens", "5":
      self.showTokenUsage = Self.parseBool(value)
    case "enabletaskcompletionsound", "sound", "6":
      self.enableTaskCompletionSound = Self.parseBool(value)
    case "enabledebuglog", "debuglog", "7":
      self.enableDebugLog = Self.parseBool(value)
    case "enablesandboxedbash", "sandboxedbash", "sandboxbash", "sandbox", "8":
      self.enableSandboxedBash = Self.parseBool(value)
    case "maxoutputlines", "outputlines", "maxdisplaylines", "outputmessagelength", "messagelength",
      "outputlength", "lines", "9":
      self.maxOutputLines = Self.parseInt(value)
    default:
      break
    }
  }

  private static func parseString(_ value: Any?) -> String? {
    guard let value else { return nil }
    guard let str = value as? String else { return nil }
    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed.lowercased() == "unset" || trimmed.lowercased() == "none"
      || trimmed.lowercased() == "null"
    {
      return nil
    }
    return trimmed
  }

  private static func parseStringArray(_ value: Any?) -> [String]? {
    guard let value else { return nil }
    if let arr = value as? [String] {
      let trimmed = arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
        !$0.isEmpty && $0.lowercased() != "unset" && $0.lowercased() != "none"
          && $0.lowercased() != "null"
      }
      return trimmed.isEmpty ? nil : trimmed
    }
    if let arr = value as? [Any] {
      let trimmed = arr.compactMap {
        ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      }.filter {
        !$0.isEmpty && $0.lowercased() != "unset" && $0.lowercased() != "none"
          && $0.lowercased() != "null"
      }
      return trimmed.isEmpty ? nil : trimmed
    }
    if let str = value as? String {
      let trimmedStr = str.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmedStr.isEmpty || trimmedStr.lowercased() == "unset"
        || trimmedStr.lowercased() == "none"
        || trimmedStr.lowercased() == "null"
      {
        return nil
      }
      let items = trimmedStr.components(separatedBy: CharacterSet(charactersIn: ",\n;"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter {
          !$0.isEmpty && $0.lowercased() != "unset" && $0.lowercased() != "none"
            && $0.lowercased() != "null"
        }
      return items.isEmpty ? nil : items
    }
    return nil
  }

  private static func parseInt(_ value: Any?) -> Int? {
    guard let value else { return nil }
    if let i = value as? Int { return i }
    if let str = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
      if str.isEmpty || str.lowercased() == "unset" || str.lowercased() == "none"
        || str.lowercased() == "null"
      {
        return nil
      }
      return Int(str)
    }
    return nil
  }

  private static func parseBool(_ value: Any?) -> Bool? {
    guard let value else { return nil }
    if let b = value as? Bool { return b }
    if let str = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      if str.isEmpty || str == "unset" || str == "none" || str == "null" { return nil }
      if str == "true" || str == "on" || str == "yes" || str == "1" { return true }
      if str == "false" || str == "off" || str == "no" || str == "0" { return false }
    }
    return nil
  }

  /// 將設定序列化為格式化 JSON 字串，鍵名順序嚴格遵循程式碼定義順序。
  /// 未設定 (nil) 之欄位不會包含在 JSON 中。
  public func toJSONString() -> String {
    var lines: [String] = []

    for key in Self.propertyOrder {
      guard let val = value(forKey: key) else { continue }
      if let str = val as? String {
        let escaped =
          str
          .replacingOccurrences(of: "\\", with: "\\\\")
          .replacingOccurrences(of: "\"", with: "\\\"")
          .replacingOccurrences(of: "\n", with: "\\n")
          .replacingOccurrences(of: "\r", with: "\\r")
          .replacingOccurrences(of: "\t", with: "\\t")
        lines.append("  \"\(key)\": \"\(escaped)\"")
      } else if let arr = val as? [String] {
        let escapedItems = arr.map { item in
          let escaped =
            item
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
          return "\"\(escaped)\""
        }
        lines.append("  \"\(key)\": [\(escapedItems.joined(separator: ", "))]")
      } else if let boolVal = val as? Bool {
        lines.append("  \"\(key)\": \(boolVal ? "true" : "false")")
      } else if let intVal = val as? Int {
        lines.append("  \"\(key)\": \(intVal)")
      }
    }

    if lines.isEmpty {
      return "{}\n"
    }
    return "{\n" + lines.joined(separator: ",\n") + "\n}\n"
  }

  /// 取得預設或現有的 settings.json 檔案路徑
  public static func settingsFileURL(
    workspaceURL: URL? = nil,
    customHomeURL: URL? = nil
  ) -> URL {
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
      if FileManager.default.fileExists(atPath: url.path) {
        return url
      }
    }

    if let ws = workspaceURL {
      return ws.appendingPathComponent(".perch/settings.json")
    }
    return homeURL.appendingPathComponent(".perch/settings.json")
  }

  /// 將目前設定寫入檔案。未設定 (nil) 的欄位不會寫入，寫入的鍵名嚴格按照程式碼順序排序。
  @discardableResult
  public func save(
    workspaceURL: URL? = nil,
    customHomeURL: URL? = nil,
    targetURL: URL? = nil
  ) throws -> URL {
    let destURL =
      targetURL
      ?? Self.settingsFileURL(workspaceURL: workspaceURL, customHomeURL: customHomeURL)
    let parentDir = destURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      atPath: parentDir.path, withIntermediateDirectories: true, attributes: nil)

    let jsonString = toJSONString()
    try jsonString.write(to: destURL, atomically: true, encoding: .utf8)
    return destURL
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

    let enabledModels = Self.parseStringArray(json["enabledModels"] ?? json["allowedModels"])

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

    let maxLines =
      (json["maxOutputLines"] as? Int)
      ?? (json["outputLines"] as? Int)
      ?? (json["maxDisplayLines"] as? Int)
      ?? (json["outputMessageLength"] as? Int)
      ?? Self.parseInt(json["maxOutputLines"])

    return AgentSettings(
      defaultModel: model,
      enabledModels: enabledModels,
      language: lang,
      reasoningTier: reasoning,
      enableTracing: tracing,
      showTokenUsage: tokens,
      enableTaskCompletionSound: sound,
      enableDebugLog: debugLog,
      enableSandboxedBash: sandboxedBash,
      maxOutputLines: maxLines
    )
  }
}
