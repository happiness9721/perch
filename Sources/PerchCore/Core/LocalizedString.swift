import Foundation

/// 標準 i18n 本地化字串工具，使用 Foundation Bundle 本地化機制 (.strings 檔案)。
///
/// 語言選擇順序：
/// 1. `language` 參數（若設定，例如從 settings.json 載入的使用者偏好語言）
/// 2. 系統/環境偏好語言（Bundle.preferredLocalizations）
///
/// 支援的語言代碼會自動標準化對應到 .lproj 資料夾：
/// - "zh-tw", "zh_tw" -> zh_Hant (繁體中文)
/// - "zh-cn", "zh_cn" -> zh_Hans (簡體中文)
/// - "en" -> en (英文)
public enum LocalizedString {
  private static let bundle = Bundle.module

  /// 取得指定 key 的本地化字串，找不到時回傳 key 本身。
  ///
  /// - Parameters:
  ///   - key: 本地化 key
  ///   - language: 語言代碼（可選）。若為 nil，使用系統偏好語言。
  ///   - comment: 給翻譯人員的註解（未使用，保留介面相容性）
  public static func localized(
    _ key: String,
    language: String? = nil,
    comment: String = ""
  ) -> String {
    let effectiveLang = language ?? "zh-TW"
    let candidates = languageCandidates(for: effectiveLang)
    for candidate in candidates {
      if let url = bundle.url(forResource: candidate, withExtension: "lproj"),
        let locBundle = Bundle(url: url)
      {
        let value = locBundle.localizedString(forKey: key, value: key, table: nil)
        if value != key { return value }
      }
    }
    return bundle.localizedString(forKey: key, value: key, table: nil)
  }

  /// 取得指定 key 的本地化格式化字串並代入格式化參數。
  ///
  /// - Parameters:
  ///   - key: 本地化 key
  ///   - language: 語言代碼（可選）
  ///   - args: 格式化代入參數（如 %@, %d 等）
  public static func format(
    _ key: String,
    language: String? = nil,
    _ args: CVarArg...
  ) -> String {
    let template = localized(key, language: language)
    if args.isEmpty { return template }
    return String(format: template, arguments: args)
  }

  /// 根據原始語言代碼產生 .lproj 候選清單（依優先順序）。
  private static func languageCandidates(for language: String) -> [String] {
    let lower = language.lowercased()
    switch lower {
    case "zh-tw", "zh_tw", "traditional chinese", "繁體中文", "正體中文":
      return ["zh_hant", "zh_Hant", "zh-Hant", "zh-hant", "zh-TW", "zh_TW"]
    case "zh-cn", "zh_cn", "simplified chinese", "簡體中文", "简体中文":
      return [
        "zh_hans", "zh_Hans", "zh-Hans", "zh-hans", "zh-CN", "zh_CN",
        "zh_hant", "zh_Hant", "zh-Hant", "zh-hant",
      ]
    case "en", "english":
      return ["en", "EN"]
    default:
      // 嘗試標準化：將 - 轉為 _
      let normalized = lower.replacingOccurrences(of: "-", with: "_")
      return [lower, normalized, language, "zh_hant", "en"]
    }
  }
}
