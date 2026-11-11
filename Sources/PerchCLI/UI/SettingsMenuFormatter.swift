import Foundation
import PerchCore

public enum SettingsActionResult: Sendable, Equatable {
  case updated(key: String, displayValue: String?)
  case promptValue(key: String, prompt: String)
  case exit
  case invalid(message: String)
}

public enum SettingsMenuFormatter {
  public static let items:
    [(index: Int, key: String, desc: String, isBool: Bool, defaultTrue: Bool)] = [
      (1, "defaultModel", "預設模型名稱", false, false),
      (2, "language", "偏好溝通語言", false, false),
      (3, "reasoningTier", "思考推理層級", false, false),
      (4, "enableTracing", "詳細通訊追蹤", true, false),
      (5, "showTokenUsage", "顯示每輪 Token", true, false),
      (6, "enableTaskCompletionSound", "任務完成提示音", true, false),
      (7, "enableDebugLog", "除錯日誌記錄", true, false),
      (8, "enableSandboxedBash", "沙盒防護 Bash", true, true),
      (9, "maxOutputLines", "輸出訊息長度", false, false),
    ]

  public static func keyForIndexOrName(_ input: String) -> String? {
    let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let idx = Int(lower), idx >= 1, idx <= items.count {
      return items[idx - 1].key
    }
    for item in items {
      if item.key.lowercased() == lower {
        return item.key
      }
    }
    // 常見別名
    switch lower {
    case "model": return "defaultModel"
    case "enabledmodels", "allowedmodels", "models": return "enabledModels"
    case "userlanguage": return "language"
    case "reasoning": return "reasoningTier"
    case "tracing": return "enableTracing"
    case "tokens": return "showTokenUsage"
    case "sound": return "enableTaskCompletionSound"
    case "debuglog", "debug": return "enableDebugLog"
    case "sandboxedbash", "sandboxbash", "sandbox": return "enableSandboxedBash"
    case "maxoutputlines", "outputlines", "maxdisplaylines", "outputmessagelength", "messagelength",
      "outputlength", "lines":
      return "maxOutputLines"
    default: return nil
    }
  }

  public static func formatMenu(settings: AgentSettings, filePath: String? = nil) -> String {
    var out = "\n" + "── Perch Settings ──────────────────────────────────────────".bold.blue + "\n"
    if let filePath {
      out += "  [檔案: \(filePath)]".dim + "\n\n"
    } else {
      out += "\n"
    }

    for item in items {
      let numStr = "\(item.index).".bold.yellow
      let keyStr = item.key.bold
      let valueDisplay = formatValue(settings: settings, item: item)
      out += "  \(numStr) \(keyStr) (\(item.desc)): \(valueDisplay)\n"
    }

    out += "────────────────────────────────────────────────────────────".dim + "\n"
    out += "  操作說明：\n"
    out += "  • 輸入編號或名稱修改（例：'1 gpt-4o' 或 '3 zh-TW'）\n"
    out += "  • 輸入布林欄位編號直接切換開關（例：輸入 '5' 切換 tracing）\n"
    out += "  • 輸入 'unset <編號/名稱>' 清除該設定（例：'unset 3'）\n"
    out += "  • 輸入 'exit' 或 'q' 儲存設定並返回對話\n"

    return out
  }

  private static func formatValue(
    settings: AgentSettings,
    item: (index: Int, key: String, desc: String, isBool: Bool, defaultTrue: Bool)
  ) -> String {
    let raw = settings.value(forKey: item.key)
    if item.isBool {
      if let b = raw as? Bool {
        return b ? "true".bold.green : "false".bold.red
      }
      return item.defaultTrue ? "(預設: true)".green.dim : "(未設定)".dim
    } else {
      if let s = raw as? String, !s.isEmpty {
        return s.bold.blue
      } else if let arr = raw as? [String], !arr.isEmpty {
        return arr.joined(separator: ", ").bold.blue
      } else if let i = raw as? Int {
        return String(i).bold.blue
      }
      return "(未設定)".dim
    }
  }

  /// 處理設定選單輸入指令，並修改 settings
  public static func handleInput(
    _ rawInput: String,
    settings: inout AgentSettings
  ) -> SettingsActionResult {
    let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty else {
      return .invalid(message: "請輸入編號 (1-9) 或 'q' 退出")
    }

    let lower = input.lowercased()
    if lower == "exit" || lower == "quit" || lower == "q" || lower == "done" || lower == "save"
      || lower == "/settings"
    {
      return .exit
    }

    // unset <target>
    if lower.hasPrefix("unset ") {
      let target = String(input.dropFirst(6)).trimmingCharacters(in: .whitespaces)
      guard let key = keyForIndexOrName(target) else {
        return .invalid(message: "找不到欲清除的設定項目：'\(target)'")
      }
      settings.setValue(nil, forKey: key)
      return .updated(key: key, displayValue: nil)
    }

    // <target> unset
    if lower.hasSuffix(" unset") {
      let target = String(input.dropLast(6)).trimmingCharacters(in: .whitespaces)
      guard let key = keyForIndexOrName(target) else {
        return .invalid(message: "找不到欲清除的設定項目：'\(target)'")
      }
      settings.setValue(nil, forKey: key)
      return .updated(key: key, displayValue: nil)
    }

    // 檢查是否有空格分隔參數（例如 "1 gpt-4o" 或 "language en"）
    let components = input.components(separatedBy: .whitespaces)
      .filter { !$0.isEmpty }
    if components.count >= 2 {
      let target = components[0]
      guard let key = keyForIndexOrName(target) else {
        return .invalid(message: "找不到設定項目：'\(target)'")
      }
      let val = components.dropFirst().joined(separator: " ")
      if val.lowercased() == "unset" || val.lowercased() == "nil" || val.lowercased() == "none" {
        settings.setValue(nil, forKey: key)
        return .updated(key: key, displayValue: nil)
      } else {
        settings.setValue(val, forKey: key)
        let display =
          (settings.value(forKey: key) as? String)
          ?? (settings.value(forKey: key) as? [String]).map { $0.joined(separator: ", ") }
          ?? (settings.value(forKey: key) as? Bool).map { String($0) } ?? val
        return .updated(key: key, displayValue: display)
      }
    }

    // 單一目標輸入（例如 "5"、"language"）
    guard let key = keyForIndexOrName(input) else {
      return .invalid(message: "無法識別的指令或項目編號：'\(input)'")
    }

    // 若為布林欄位，直接切換開關
    if let item = items.first(where: { $0.key == key }), item.isBool {
      let currentVal = settings.value(forKey: key) as? Bool
      let defaultVal = item.defaultTrue
      let effectiveCurrent = currentVal ?? defaultVal
      let nextVal = !effectiveCurrent
      settings.setValue(nextVal, forKey: key)
      return .updated(key: key, displayValue: String(nextVal))
    }

    // 文字欄位：提示輸入新值
    return .promptValue(key: key, prompt: "請輸入 \(key) 的新值（直接按 Enter 取消）：")
  }
}
