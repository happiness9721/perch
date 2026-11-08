import Foundation
import PerchCore

/// Settings 互動畫面使用者動作回傳值
public enum SettingsScreenAction: Equatable, Sendable {
  case continueRunning
  case saveAndExit(AgentSettings)
  case discardAndExit
}

/// Settings 互動畫面單一參數設定項目定義（支援即時語系切換）
public struct SettingsScreenItem: Sendable {
  public let key: String
  public let displayNameZh: String
  public let displayNameEn: String
  public let descriptionZh: String
  public let descriptionEn: String
  public let defaultDisplayZh: String
  public let defaultDisplayEn: String
  public let candidates: [any Sendable]

  public init(
    key: String,
    displayNameZh: String,
    displayNameEn: String? = nil,
    descriptionZh: String,
    descriptionEn: String? = nil,
    defaultDisplayZh: String,
    defaultDisplayEn: String? = nil,
    candidates: [any Sendable]
  ) {
    self.key = key
    self.displayNameZh = displayNameZh
    self.displayNameEn = displayNameEn ?? displayNameZh
    self.descriptionZh = descriptionZh
    self.descriptionEn = descriptionEn ?? descriptionZh
    self.defaultDisplayZh = defaultDisplayZh
    self.defaultDisplayEn = defaultDisplayEn ?? defaultDisplayZh
    self.candidates = candidates
  }

  /// 相容舊版初始化方法
  public init(
    key: String,
    displayName: String,
    description: String,
    defaultDisplay: String,
    candidates: [any Sendable]
  ) {
    self.init(
      key: key,
      displayNameZh: displayName,
      displayNameEn: displayName,
      descriptionZh: description,
      descriptionEn: description,
      defaultDisplayZh: defaultDisplay,
      defaultDisplayEn: defaultDisplay,
      candidates: candidates
    )
  }

  public func displayName(for language: String?) -> String {
    let key = "settings.item.\(self.key).name"
    let val = LocalizedString.localized(key, language: language)
    if val != key { return val }
    let isEn = language?.lowercased().hasPrefix("en") == true
    return isEn ? displayNameEn : displayNameZh
  }

  public func description(for language: String?) -> String {
    let key = "settings.item.\(self.key).desc"
    let val = LocalizedString.localized(key, language: language)
    if val != key { return val }
    let isEn = language?.lowercased().hasPrefix("en") == true
    return isEn ? descriptionEn : descriptionZh
  }

  public func defaultDisplay(for language: String?) -> String {
    let key = "settings.item.\(self.key).default"
    let val = LocalizedString.localized(key, language: language)
    if val != key { return val }
    let isEn = language?.lowercased().hasPrefix("en") == true
    return isEn ? defaultDisplayEn : defaultDisplayZh
  }

  public var displayName: String { displayNameZh }
  public var description: String { descriptionZh }
  public var defaultDisplay: String { defaultDisplayZh }
}

/// Settings 互動操作控制器
/// 支援：
/// - 上下鍵（↑ / ↓）：切換要修改的參數
/// - 左右鍵（← / →）：直接修改/循環切換參數值（切換語言後介面即時響應）
/// - Backspace：將當前參數恢復成預設值 (nil)，以灰色字顯示預設值內容
/// - Esc：詢問使用者要不要儲存變更 (y/N)
public final class SettingsScreenController: @unchecked Sendable {
  public var settings: AgentSettings
  public let originalSettings: AgentSettings
  public var items: [SettingsScreenItem]
  public var selectedIndex: Int
  public var isConfirmingSave: Bool
  public let workspaceURL: URL?

  public init(
    settings: AgentSettings,
    workspaceURL: URL? = nil,
    items: [SettingsScreenItem]? = nil
  ) {
    self.settings = settings
    self.originalSettings = settings
    self.workspaceURL = workspaceURL
    self.items = items ?? Self.standardItems()
    self.selectedIndex = 0
    self.isConfirmingSave = false
  }

  /// 產生標準 8 個設定項目的清單與預設候選值（含中英文多語系資訊）
  public static func standardItems() -> [SettingsScreenItem] {
    // 依據 models.json 載入模型清單（只能是 models.json 裡面有的）
    let loadedModelIds = ModelRegistry.shared.loadedModels.map(\.id)
    let modelCandidates: [any Sendable]
    if !loadedModelIds.isEmpty {
      var unique: [String] = []
      for m in loadedModelIds where !unique.contains(m) {
        unique.append(m)
      }
      modelCandidates = unique
    } else {
      modelCandidates = ["mock-local"]
    }
    let defaultModelId = (modelCandidates.first as? String) ?? "mock-local"

    return [
      SettingsScreenItem(
        key: "defaultModel",
        displayNameZh: "預設模型 (defaultModel)",
        displayNameEn: "Default Model (defaultModel)",
        descriptionZh: "對話使用的預設 LLM 模型名稱 (依據 models.json 定義)",
        descriptionEn: "Default LLM model name (configured in models.json)",
        defaultDisplayZh: defaultModelId,
        defaultDisplayEn: defaultModelId,
        candidates: modelCandidates
      ),
      SettingsScreenItem(
        key: "language",
        displayNameZh: "系統語言 (language)",
        displayNameEn: "System Language (language)",
        descriptionZh: "AI 回覆偏好語言與終端機介面語系",
        descriptionEn: "Preferred language for AI responses and interface",
        defaultDisplayZh: "zh-TW",
        defaultDisplayEn: "zh-TW",
        candidates: ["zh-TW", "en", "zh-CN", "ja"]
      ),
      SettingsScreenItem(
        key: "reasoningTier",
        displayNameZh: "思考等級 (reasoningTier)",
        displayNameEn: "Reasoning Tier (reasoningTier)",
        descriptionZh: "模型推理與思考等級 (standard / low / medium / high)",
        descriptionEn: "Model reasoning level (standard / low / medium / high)",
        defaultDisplayZh: "standard",
        defaultDisplayEn: "standard",
        candidates: ["standard", "low", "medium", "high"]
      ),
      SettingsScreenItem(
        key: "enableTracing",
        displayNameZh: "通訊追蹤 (enableTracing)",
        displayNameEn: "Communication Tracing (enableTracing)",
        descriptionZh: "記錄每輪 API 請求與工具呼叫完整 JSONL 日誌",
        descriptionEn: "Record full JSONL logs of harness-model requests and tool calls",
        defaultDisplayZh: "false",
        defaultDisplayEn: "false",
        candidates: [true, false]
      ),
      SettingsScreenItem(
        key: "showTokenUsage",
        displayNameZh: "Token計量 (showTokenUsage)",
        displayNameEn: "Token Usage Metrics (showTokenUsage)",
        descriptionZh: "每輪對話回覆後顯示使用的 Token 數量與快取比率",
        descriptionEn: "Display token counts and cache hit ratio after each turn",
        defaultDisplayZh: "false",
        defaultDisplayEn: "false",
        candidates: [true, false]
      ),
      SettingsScreenItem(
        key: "enableTaskCompletionSound",
        displayNameZh: "提示鈴聲 (enableTaskCompletionSound)",
        displayNameEn: "Completion Sound (enableTaskCompletionSound)",
        descriptionZh: "長時間任務完成時發出終端機鈴聲 (Bell 提示音)",
        descriptionEn: "Emit terminal bell when long-running tasks complete",
        defaultDisplayZh: "false",
        defaultDisplayEn: "false",
        candidates: [true, false]
      ),
      SettingsScreenItem(
        key: "enableDebugLog",
        displayNameZh: "除錯日誌 (enableDebugLog)",
        displayNameEn: "Debug Log (enableDebugLog)",
        descriptionZh: "輸出詳細子行程執行與診斷日誌資訊",
        descriptionEn: "Output detailed subprocess execution and diagnostic log info",
        defaultDisplayZh: "false",
        defaultDisplayEn: "false",
        candidates: [true, false]
      ),
      SettingsScreenItem(
        key: "enableSandboxedBash",
        displayNameZh: "Bash沙箱 (enableSandboxedBash)",
        displayNameEn: "Bash OS Sandbox (enableSandboxedBash)",
        descriptionZh: "使用 Seatbelt/bwrap 隔離保護工作區外檔案 (關閉後為無沙盒模式)",
        descriptionEn: "Isolate workspace via Seatbelt/bwrap (unsandboxed when disabled)",
        defaultDisplayZh: "true",
        defaultDisplayEn: "true",
        candidates: [true, false]
      ),
    ]
  }

  /// 處理按鍵輸入
  public func handleKey(_ key: TerminalKey) -> SettingsScreenAction {
    if isConfirmingSave {
      switch key {
      case .char("y"), .char("Y"):
        return .saveAndExit(settings)
      case .char("n"), .char("N"), .enter:
        return .discardAndExit
      case .escape, .char("c"), .char("C"):
        isConfirmingSave = false
        return .continueRunning
      case .ctrlC, .ctrlD:
        return .discardAndExit
      default:
        return .continueRunning
      }
    }

    switch key {
    case .up:
      if !items.isEmpty {
        selectedIndex = (selectedIndex - 1 + items.count) % items.count
      }
      return .continueRunning

    case .down:
      if !items.isEmpty {
        selectedIndex = (selectedIndex + 1) % items.count
      }
      return .continueRunning

    case .enter:
      return .continueRunning

    case .left:
      cycleValue(delta: -1)
      return .continueRunning

    case .right:
      cycleValue(delta: 1)
      return .continueRunning

    case .backspace:
      resetCurrentToDefault()
      return .continueRunning

    case .escape:
      isConfirmingSave = true
      return .continueRunning

    case .ctrlC, .ctrlD:
      return .discardAndExit

    default:
      return .continueRunning
    }
  }

  /// 將當前選取的項目重設回預設值（nil）
  public func resetCurrentToDefault() {
    guard !items.isEmpty, selectedIndex >= 0, selectedIndex < items.count else { return }
    let item = items[selectedIndex]
    settings.setValue(nil, forKey: item.key)
  }

  /// 透過左右方向鍵直接調整當前項目之值
  public func cycleValue(delta: Int) {
    guard !items.isEmpty, selectedIndex >= 0, selectedIndex < items.count else { return }
    let item = items[selectedIndex]
    var candidates = item.candidates
    let currentValue = settings.value(forKey: item.key)

    // 若當前值為字串且不在預設候選清單中，動態加入以便能巡訪回原數值
    if let strVal = currentValue as? String {
      if !candidates.contains(where: { ($0 as? String) == strVal }) {
        candidates.insert(strVal, at: 0)
      }
    }

    var currentIndex = 0
    if let bVal = currentValue as? Bool {
      if let idx = candidates.firstIndex(where: { ($0 as? Bool) == bVal }) {
        currentIndex = idx
      }
    } else if let sVal = currentValue as? String {
      if let idx = candidates.firstIndex(where: { ($0 as? String) == sVal }) {
        currentIndex = idx
      }
    } else {
      let defaultStr = item.defaultDisplay(for: settings.language)
      if let bDefault = Bool(defaultStr) {
        if let idx = candidates.firstIndex(where: { ($0 as? Bool) == bDefault }) {
          currentIndex = idx
        }
      } else if let idx = candidates.firstIndex(where: { ($0 as? String) == defaultStr }) {
        currentIndex = idx
      } else {
        currentIndex = 0
      }
    }

    let nextIndex = (currentIndex + delta + candidates.count) % candidates.count
    let nextValue = candidates[nextIndex]
    settings.setValue(nextValue, forKey: item.key)
  }

  /// 渲染完整 TUI 畫面（依據當前 settings.language 即時呈現中/英介面）
  public func render(cols: Int = 80) -> String {
    let effectiveCols = max(80, cols)

    // 標題外框
    let headerBox = PerchTheme.formatTraceBox(
      title: LocalizedString.localized("settings.screen.title", language: settings.language),
      content: LocalizedString.localized("settings.screen.help", language: settings.language),
      maxCols: min(effectiveCols, 80)
    )

    // 表頭
    let numHeader = padDisplay("#", to: 4)
    let itemHeader = padDisplay(
      LocalizedString.localized("settings.screen.headerItem", language: settings.language), to: 50)
    let valHeader = padDisplay(
      LocalizedString.localized("settings.screen.headerValue", language: settings.language), to: 30)
    let tableHeader = "     \(numHeader)\(itemHeader)\(valHeader)".bold
    let divider = "  " + String(repeating: "─", count: min(effectiveCols - 4, 86)).gray

    var rows: [String] = []
    for (i, item) in items.enumerated() {
      let isSelected = (i == selectedIndex)
      let cursor = isSelected ? "> ".cyan.bold : "  "

      let numCol = padDisplay("\(i + 1).", to: 4)
      let nameCol = padDisplay(item.displayName(for: settings.language), to: 50)

      let rawVal = settings.value(forKey: item.key)
      let valDisplay: String
      if let b = rawVal as? Bool {
        let bText = b ? "true".green.bold : "false".red.bold
        valDisplay = isSelected ? "◄ \(bText) ►" : "  \(bText)"
      } else if let s = rawVal as? String {
        let sText = s.cyan.bold
        valDisplay = isSelected ? "◄ \(sText) ►" : "  \(sText)"
      } else {
        // 未設定：以灰色字顯示預設值內容，標籤依當前語系切換
        let defaultTag = LocalizedString.localized(
          "settings.screen.defaultTag", language: settings.language)
        let defText = "\(item.defaultDisplay(for: settings.language)) (\(defaultTag))".gray
        valDisplay = isSelected ? "◄ \(defText) ►" : "  \(defText)"
      }
      let valCol = padDisplay(valDisplay, to: 30)

      rows.append(" \(cursor)\(numCol)\(nameCol)\(valCol)")
    }

    let bottomDivider = "  " + String(repeating: "─", count: min(effectiveCols - 4, 86)).gray

    let currentItem =
      (selectedIndex >= 0 && selectedIndex < items.count) ? items[selectedIndex] : nil
    let descLine: String
    if let item = currentItem {
      let descLabel = LocalizedString.localized(
        "settings.screen.descLabel", language: settings.language)
      descLine = "  \(descLabel): \(item.key): \(item.description(for: settings.language))".dim
    } else {
      descLine = ""
    }

    let statusLine: String
    if isConfirmingSave {
      statusLine =
        LocalizedString.localized(
          "settings.screen.saveConfirm", language: settings.language
        ).yellow.bold
    } else {
      statusLine =
        LocalizedString.localized(
          "settings.screen.status", language: settings.language
        ).dim
    }

    var lines: [String] = []
    lines.append(headerBox)
    lines.append("")
    lines.append(tableHeader)
    lines.append(divider)
    lines.append(contentsOf: rows)
    lines.append(bottomDivider)
    lines.append(descLine)
    lines.append(statusLine)

    return lines.joined(separator: "\n")
  }

  private func padDisplay(_ str: String, to targetWidth: Int) -> String {
    let w = str.visibleDisplayWidth
    if w >= targetWidth { return str }
    return str + String(repeating: " ", count: targetWidth - w)
  }
}
