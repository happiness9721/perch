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
  /// Stable settings key used for persistence and localized resource lookup.
  public let key: String
  /// Traditional-Chinese display name for the setting.
  public let displayNameZh: String
  /// English display name for the setting.
  public let displayNameEn: String
  /// Traditional-Chinese description of the setting.
  public let descriptionZh: String
  /// English description of the setting.
  public let descriptionEn: String
  /// Traditional-Chinese text used as the setting's default display value.
  public let defaultDisplayZh: String
  /// English text used as the setting's default display value.
  public let defaultDisplayEn: String
  /// Candidate values offered when editing the setting.
  public let candidates: [any Sendable]

  /// Creates a localized settings item.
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

  /// Resolves the localized display name for the requested language.
  public func displayName(for language: String?) -> String {
    let key = "settings.item.\(self.key).name"
    let val = LocalizedString.localized(key, language: language)
    if val != key { return val }
    return displayNameZh
  }

  /// Resolves the localized description for the requested language.
  public func description(for language: String?) -> String {
    let key = "settings.item.\(self.key).desc"
    let val = LocalizedString.localized(key, language: language)
    if val != key { return val }
    return descriptionZh
  }

  /// Resolves the localized default display value for the requested language.
  public func defaultDisplay(for language: String?) -> String {
    let key = "settings.item.\(self.key).default"
    let val = LocalizedString.localized(key, language: language)
    if val != key { return val }
    return defaultDisplayZh
  }

  /// Traditional-Chinese display name fallback.
  public var displayName: String { displayNameZh }
  /// Traditional-Chinese description fallback.
  public var description: String { descriptionZh }
  /// Traditional-Chinese default display fallback.
  public var defaultDisplay: String { defaultDisplayZh }
}

/// 設定畫面的顯示模式：明確區分一般編輯、儲存確認與模型勾選三種互斥狀態。
public enum SettingsScreenMode: Sendable {
  /// 一般參數編輯：上下選擇項目，左右切換值。
  case editing

  /// 儲存確認：詢問使用者是否儲存並退出 (y/N)。
  case confirmingSave

  /// 模型勾選清單：勾選/取消勾選可用模型。
  case modelChecklist(
    /// 所有可用模型項目。
    items: [(id: String, name: String, contextWindow: Int)],
    /// 目前選中的模型索引。
    selectedIndex: Int,
    /// 已勾選的模型 ID 集合。
    checkedIds: Set<String>,
    /// 是否直接開啟（由 /settings models 觸發，Enter 直接儲存退出，Esc 直接放棄退出）。
    isDirect: Bool
  )
}

/// Settings 互動操作控制器
/// 支援：
/// - 上下鍵（↑ / ↓）：切換要修改的參數
/// - 左右鍵（← / →）：直接修改/循環切換參數值（切換語言後介面即時響應）
/// - Backspace：將當前參數恢復成預設值 (nil)，以灰色字顯示預設值內容
/// - Esc：詢問使用者要不要儲存變更 (y/N)
public final class SettingsScreenController: @unchecked Sendable {
  /// Mutable settings currently being edited in the screen.
  public var settings: AgentSettings
  /// Settings snapshot captured when the screen was opened.
  public let originalSettings: AgentSettings
  /// Settings items available for editing.
  public var items: [SettingsScreenItem]
  /// Index of the currently selected settings item.
  public var selectedIndex: Int
  /// 當前畫面顯示模式：取代分散的 `isConfirmingSave` / `isEditingEnabledModels` 布林旗標。
  public var mode: SettingsScreenMode = .editing

  // MARK: - 向後相容計算屬性

  /// 是否正在等待儲存確認 (y/N)。
  public var isConfirmingSave: Bool {
    if case .confirmingSave = mode { return true }
    return false
  }

  /// 是否正在顯示模型勾選清單。
  public var isEditingEnabledModels: Bool {
    if case .modelChecklist = mode { return true }
    return false
  }

  /// 處於 `.modelChecklist` 模式時的模型項目清單，否則為空陣列。
  public var modelChecklistItems: [(id: String, name: String, contextWindow: Int)] {
    if case .modelChecklist(let items, _, _, _) = mode { return items }
    return []
  }

  /// 處於 `.modelChecklist` 模式時選取的模型索引。
  public var modelChecklistIndex: Int {
    get {
      if case .modelChecklist(_, let idx, _, _) = mode { return idx }
      return 0
    }
    set {
      if case .modelChecklist(let items, _, let checkedIds, let isDirect) = mode {
        mode = .modelChecklist(
          items: items, selectedIndex: newValue, checkedIds: checkedIds, isDirect: isDirect)
      }
    }
  }

  /// 處於 `.modelChecklist` 模式時已勾選的模型 ID 集合。
  public var checkedModelIds: Set<String> {
    if case .modelChecklist(_, _, let ids, _) = mode { return ids }
    return []
  }
  /// Workspace associated with this settings screen, if one is active.
  public let workspaceURL: URL?

  /// Creates a settings screen controller.
  public init(
    settings: AgentSettings,
    workspaceURL: URL? = nil,
    items: [SettingsScreenItem]? = nil
  ) {
    self.settings = settings
    self.originalSettings = settings
    self.workspaceURL = workspaceURL
    self.items = items ?? Self.standardItems(settings: settings)
    self.selectedIndex = 0
  }

  /// 標準 10 個設定項目的 Key 清單
  /// Keys for the standard settings exposed by the screen.
  public static let standardItemKeys: [String] = [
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

  /// 產生標準 10 個設定項目的清單與預設候選值（含中英文多語系資訊）
  public static func standardItems(settings: AgentSettings? = nil) -> [SettingsScreenItem] {
    // 依據 models.json / models-store.json 載入模型清單
    let loadedModelIds = ModelRegistry.shared.loadedModels.map(\.id)

    let availableIds: [String]
    if let enabled = settings?.enabledModels, !enabled.isEmpty {
      let enabledLower = Set(
        enabled.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      )
      var matched: [String] = []
      for m in loadedModelIds {
        if enabledLower.contains(m.lowercased()) && !matched.contains(m) {
          matched.append(m)
        }
      }
      if enabledLower.contains("mock-local") && !matched.contains("mock-local") {
        matched.append("mock-local")
      }
      if matched.isEmpty {
        for e in enabled where !matched.contains(e) {
          matched.append(e)
        }
      }
      availableIds = matched
    } else {
      var unique: [String] = []
      for m in loadedModelIds where !unique.contains(m) {
        unique.append(m)
      }
      availableIds = unique
    }

    let modelCandidates: [any Sendable] = availableIds.isEmpty ? ["mock-local"] : availableIds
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
        key: "enabledModels",
        displayNameZh: "已啟用模型 (enabledModels)",
        displayNameEn: "Enabled Models (enabledModels)",
        descriptionZh: "限制可選用的模型清單（按 Space 或 Enter 開啟勾選選單）",
        descriptionEn: "Allowed models checklist (Press Space or Enter to configure)",
        defaultDisplayZh: "全部啟用",
        defaultDisplayEn: "All Enabled",
        candidates: []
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
      SettingsScreenItem(
        key: "maxOutputLines",
        displayNameZh: "輸出長度 (maxOutputLines)",
        displayNameEn: "Output Lines (maxOutputLines)",
        descriptionZh: "工具輸出顯示之最大行數 (設為 0 時完全不顯示輸出與提示)",
        descriptionEn: "Max lines for tool output display (0 to hide completely)",
        defaultDisplayZh: "10",
        defaultDisplayEn: "10",
        candidates: [5, 10, 20, 50, 100, 0]
      ),
    ]
  }

  // MARK: - Model Checklist

  /// 開啟模型勾選清單選單
  public func openModelChecklist(isDirect: Bool = false) {
    // 取得目前所有可用模型
    let allSummaries = ModelRegistry.shared.availableModelSummaries
    var list: [(id: String, name: String, contextWindow: Int)] = allSummaries

    // 若 settings.enabledModels 有其他未載入的自訂模型，一併納入清單中
    if let currentEnabled = settings.enabledModels {
      for m in currentEnabled {
        if !list.contains(where: { $0.id.caseInsensitiveCompare(m) == .orderedSame }) {
          list.append((id: m, name: m, contextWindow: 128_000))
        }
      }
    }

    // 初始化已勾選狀態
    let checkedIds: Set<String>
    if let currentEnabled = settings.enabledModels {
      var set: Set<String> = []
      for m in currentEnabled {
        if let match = list.first(where: { $0.id.caseInsensitiveCompare(m) == .orderedSame }) {
          set.insert(match.id)
        } else {
          set.insert(m)
        }
      }
      checkedIds = set
    } else {
      // 未設定 enabledModels 時，預設全選
      checkedIds = Set(list.map(\.id))
    }

    self.mode = .modelChecklist(
      items: list, selectedIndex: 0, checkedIds: checkedIds, isDirect: isDirect)
  }

  /// 套用模型勾選結果並更新設定
  public func applyModelChecklistSelection() {
    guard case .modelChecklist(let items, _, let checkedIds, _) = mode else { return }

    if checkedIds.isEmpty || (items.count > 1 && checkedIds.count == items.count) {
      // 全部勾選或全未勾選時，設為 nil（表示無限制，所有模型皆可用）
      settings.enabledModels = nil
    } else {
      // 依照清單順序保留勾選的模型
      let ordered = items.map(\.id).filter { checkedIds.contains($0) }
      settings.enabledModels = ordered
    }

    // 更新 defaultModel 的候選名單
    updateDefaultModelCandidates()

    // 回到一般編輯模式
    self.mode = .editing
  }

  /// 依據當前 settings.enabledModels 更新 defaultModel 候選清單
  public func updateDefaultModelCandidates() {
    let loadedModelIds = ModelRegistry.shared.loadedModels.map(\.id)
    let availableIds: [String]

    if let enabled = settings.enabledModels, !enabled.isEmpty {
      let enabledLower = Set(
        enabled.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      )
      var matched: [String] = []
      for m in loadedModelIds {
        if enabledLower.contains(m.lowercased()) && !matched.contains(m) {
          matched.append(m)
        }
      }
      if enabledLower.contains("mock-local") && !matched.contains("mock-local") {
        matched.append("mock-local")
      }
      if matched.isEmpty {
        for e in enabled where !matched.contains(e) {
          matched.append(e)
        }
      }
      availableIds = matched
    } else {
      var unique: [String] = []
      for m in loadedModelIds where !unique.contains(m) {
        unique.append(m)
      }
      availableIds = unique.isEmpty ? ["mock-local"] : unique
    }

    // 更新 items 中 defaultModel 的 candidates
    if let idx = items.firstIndex(where: { $0.key == "defaultModel" }) {
      let oldItem = items[idx]
      let newCandidates = availableIds.isEmpty ? ["mock-local"] : availableIds
      let newDefaultDisplay = newCandidates.first ?? "mock-local"
      items[idx] = SettingsScreenItem(
        key: oldItem.key,
        displayNameZh: oldItem.displayNameZh,
        displayNameEn: oldItem.displayNameEn,
        descriptionZh: oldItem.descriptionZh,
        descriptionEn: oldItem.descriptionEn,
        defaultDisplayZh: newDefaultDisplay,
        defaultDisplayEn: newDefaultDisplay,
        candidates: newCandidates
      )

      // 若目前設定的 defaultModel 不在新的候選名單中，重設為第一個候選模型
      if let curDefault = settings.defaultModel {
        if !newCandidates.contains(curDefault) {
          settings.defaultModel = newCandidates.first
        }
      }
    }
  }

  // MARK: - Key Handling

  /// 處理按鍵輸入
  /// Handles a terminal key and returns the action that the caller should perform.
  public func handleKey(_ key: TerminalKey) -> SettingsScreenAction {
    switch mode {
    case .confirmingSave:
      switch key {
      case .char("y"), .char("Y"):
        return .saveAndExit(settings)
      case .char("n"), .char("N"), .enter:
        return .discardAndExit
      case .escape, .char("c"), .char("C"):
        mode = .editing
        return .continueRunning
      case .ctrlC, .ctrlD:
        return .discardAndExit
      default:
        return .continueRunning
      }

    case .modelChecklist(let items, var selectedIndex, var checkedIds, let isDirect):
      switch key {
      case .up:
        if !items.isEmpty {
          selectedIndex = (selectedIndex - 1 + items.count) % items.count
        }
        mode = .modelChecklist(
          items: items, selectedIndex: selectedIndex, checkedIds: checkedIds, isDirect: isDirect)
        return .continueRunning

      case .down:
        if !items.isEmpty {
          selectedIndex = (selectedIndex + 1) % items.count
        }
        mode = .modelChecklist(
          items: items, selectedIndex: selectedIndex, checkedIds: checkedIds, isDirect: isDirect)
        return .continueRunning

      case .char(" "):
        if !items.isEmpty, selectedIndex < items.count {
          let targetId = items[selectedIndex].id
          if checkedIds.contains(targetId) {
            checkedIds.remove(targetId)
          } else {
            checkedIds.insert(targetId)
          }
        }
        mode = .modelChecklist(
          items: items, selectedIndex: selectedIndex, checkedIds: checkedIds, isDirect: isDirect)
        return .continueRunning

      case .char("a"), .char("A"):
        if checkedIds.count == items.count {
          checkedIds.removeAll()
        } else {
          checkedIds = Set(items.map(\.id))
        }
        mode = .modelChecklist(
          items: items, selectedIndex: selectedIndex, checkedIds: checkedIds, isDirect: isDirect)
        return .continueRunning

      case .enter:
        let allIds = Set(items.map(\.id))
        if checkedIds.isEmpty || (items.count > 1 && checkedIds.count == allIds.count) {
          settings.enabledModels = nil
        } else {
          let ordered = items.map(\.id).filter { checkedIds.contains($0) }
          settings.enabledModels = ordered
        }
        updateDefaultModelCandidates()
        mode = .editing
        if isDirect {
          return .saveAndExit(settings)
        }
        return .continueRunning

      case .escape:
        mode = .editing
        if isDirect {
          return .discardAndExit
        }
        return .continueRunning

      case .ctrlC, .ctrlD:
        return .discardAndExit

      default:
        return .continueRunning
      }

    case .editing:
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

      case .enter, .char(" "):
        if !items.isEmpty, items[selectedIndex].key == "enabledModels" {
          openModelChecklist()
          return .continueRunning
        }
        return .continueRunning

      case .left:
        if !items.isEmpty, items[selectedIndex].key == "enabledModels" {
          openModelChecklist()
          return .continueRunning
        }
        cycleValue(delta: -1)
        return .continueRunning

      case .right:
        if !items.isEmpty, items[selectedIndex].key == "enabledModels" {
          openModelChecklist()
          return .continueRunning
        }
        cycleValue(delta: 1)
        return .continueRunning

      case .backspace:
        resetCurrentToDefault()
        return .continueRunning

      case .escape:
        mode = .confirmingSave
        return .continueRunning

      case .ctrlC, .ctrlD:
        return .discardAndExit

      default:
        return .continueRunning
      }
    }
  }

  /// 將當前選取的項目重設回預設值（nil）
  public func resetCurrentToDefault() {
    guard !items.isEmpty, selectedIndex >= 0, selectedIndex < items.count else { return }
    let item = items[selectedIndex]
    settings.setValue(nil, forKey: item.key)
    if item.key == "enabledModels" {
      updateDefaultModelCandidates()
    }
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
    } else if let iVal = currentValue as? Int {
      if let idx = candidates.firstIndex(where: { ($0 as? Int) == iVal }) {
        currentIndex = idx
      }
    } else {
      let defaultStr = item.defaultDisplay(for: settings.language)
      if let bDefault = Bool(defaultStr) {
        if let idx = candidates.firstIndex(where: { ($0 as? Bool) == bDefault }) {
          currentIndex = idx
        }
      } else if let iDefault = Int(defaultStr) {
        if let idx = candidates.firstIndex(where: { ($0 as? Int) == iDefault }) {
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

  // MARK: - Rendering

  /// 渲染完整 TUI 畫面（依據當前 settings.language 即時呈現中/英介面）
  /// Renders the settings screen for the requested terminal width.
  public func render(cols: Int = 80) -> String {
    if case .modelChecklist = mode {
      return renderModelChecklist(cols: cols)
    }

    let effectiveCols = max(80, cols)
    let lang = settings.language

    // 標題外框
    let headerBox = PerchTheme.formatTraceBox(
      title: LocalizedString.localized("settings.screen.title", language: lang),
      content: LocalizedString.localized("settings.screen.help", language: lang),
      maxCols: min(effectiveCols, 80)
    )

    // 表頭
    let numHeader = padDisplay("#", to: 4)
    let itemHeader = padDisplay(
      LocalizedString.localized("settings.screen.headerItem", language: lang), to: 50)
    let valHeader = padDisplay(
      LocalizedString.localized("settings.screen.headerValue", language: lang), to: 30)
    let tableHeader = "     \(numHeader)\(itemHeader)\(valHeader)".bold
    let divider = "  " + String(repeating: "─", count: min(effectiveCols - 4, 86)).gray

    var rows: [String] = []
    for (i, item) in items.enumerated() {
      let isSelected = (i == selectedIndex)
      let cursor = isSelected ? "> ".blue.bold : "  "

      let numCol = padDisplay("\(i + 1).", to: 4)
      let nameCol = padDisplay(item.displayName(for: lang), to: 50)

      let rawVal = settings.value(forKey: item.key)
      let valDisplay: String
      if item.key == "enabledModels" {
        if isSelected {
          let editHint = LocalizedString.localized(
            "settings.models.editHint", language: lang)
          valDisplay = "◄ \(editHint) ►".yellow.bold
        } else if let arr = rawVal as? [String], !arr.isEmpty {
          let countText = LocalizedString.format(
            "settings.models.count", language: lang, arr.count
          ).blue.bold
          valDisplay = "  \(countText)"
        } else {
          let allText =
            "(\(LocalizedString.localized("settings.models.allEnabled", language: lang)))"
            .gray
          valDisplay = "  \(allText)"
        }
      } else if let b = rawVal as? Bool {
        let bText = b ? "true".green.bold : "false".red.bold
        valDisplay = isSelected ? "◄ \(bText) ►" : "  \(bText)"
      } else if let s = rawVal as? String {
        let sText = s.blue.bold
        valDisplay = isSelected ? "◄ \(sText) ►" : "  \(sText)"
      } else if let i = rawVal as? Int {
        let iText = "\(i)".blue.bold
        valDisplay = isSelected ? "◄ \(iText) ►" : "  \(iText)"
      } else {
        // 未設定：以灰色字顯示預設值內容，標籤依當前語系切換
        let defaultTag = LocalizedString.localized(
          "settings.screen.defaultTag", language: lang)
        let defText = "\(item.defaultDisplay(for: lang)) (\(defaultTag))".gray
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
        "settings.screen.descLabel", language: lang)
      descLine = "  \(descLabel): \(item.key): \(item.description(for: lang))".dim
    } else {
      descLine = ""
    }

    let statusLine: String
    if case .confirmingSave = mode {
      statusLine =
        LocalizedString.localized(
          "settings.screen.saveConfirm", language: lang
        ).yellow.bold
    } else {
      statusLine =
        LocalizedString.localized(
          "settings.screen.status", language: lang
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

  /// 渲染模型勾選清單 (Enabled Models Checklist)
  private func renderModelChecklist(cols: Int) -> String {
    let effectiveCols = max(110, cols)
    let lang = settings.language

    guard case .modelChecklist(let items, let selectedIndex, let checkedIds, _) = mode else {
      return ""
    }

    let title = LocalizedString.localized("settings.models.title", language: lang)
    let help = LocalizedString.localized("settings.models.help", language: lang)

    let headerBox = PerchTheme.formatTraceBox(
      title: title,
      content: help,
      maxCols: min(effectiveCols, 115)
    )

    let colStatus = padDisplay(
      LocalizedString.localized("settings.models.colStatus", language: lang), to: 6)
    let colId = padDisplay(
      LocalizedString.localized("settings.models.colId", language: lang), to: 60)
    let colDesc = padDisplay(
      LocalizedString.localized("settings.models.colDesc", language: lang), to: 36)
    let tableHeader = "     \(colStatus)\(colId)\(colDesc)".bold
    let divider = "  " + String(repeating: "─", count: min(effectiveCols - 4, 110)).gray

    var rows: [String] = []

    if items.isEmpty {
      let emptyMsg =
        "  (\(LocalizedString.localized("settings.models.empty", language: lang)))"
      rows.append(emptyMsg.dim)
    } else {
      let windowSize = min(12, items.count)
      var startIndex = max(0, selectedIndex - windowSize / 2)
      if startIndex + windowSize > items.count {
        startIndex = max(0, items.count - windowSize)
      }
      let endIndex = min(items.count, startIndex + windowSize)

      if startIndex > 0 {
        let moreUp =
          "  ▲ " + LocalizedString.format("settings.models.moreAbove", language: lang, startIndex)
        rows.append(moreUp.dim)
      }

      for i in startIndex..<endIndex {
        let item = items[i]
        let isHovered = (i == selectedIndex)
        let isChecked = checkedIds.contains(item.id)

        let cursor = isHovered ? "> ".blue.bold : "  "
        let checkMark = isChecked ? "[✔]".green.bold : "[ ]".dim
        let statusCol = padDisplay(checkMark, to: 6)
        let idCol = padDisplay(item.id, to: 60)
        let ctxStr = item.contextWindow.formatTokenCount
        let meta = "\(item.name) (\(ctxStr) ctx)"
        let descCol = padDisplay(meta, to: 36)

        let lineText: String
        if isHovered {
          lineText = " \(cursor)\(statusCol)\(idCol.bold)\(descCol)"
        } else {
          lineText = " \(cursor)\(statusCol)\(idCol)\(descCol.dim)"
        }
        rows.append(lineText)
      }

      if endIndex < items.count {
        let remaining = items.count - endIndex
        let moreDown =
          "  ▼ " + LocalizedString.format("settings.models.moreBelow", language: lang, remaining)
        rows.append(moreDown.dim)
      }
    }

    let checkedCount = checkedIds.count
    let totalCount = items.count
    let footerSummary =
      "  "
      + LocalizedString.format(
        "settings.models.footer", language: lang, checkedCount, totalCount)

    let output = [
      headerBox,
      "",
      tableHeader,
      divider,
      rows.joined(separator: "\n"),
      divider,
      footerSummary.blue,
      "",
    ].joined(separator: "\n")

    return output
  }

  private func padDisplay(_ str: String, to targetWidth: Int) -> String {
    let w = str.visibleDisplayWidth
    if w >= targetWidth { return str }
    return str + "".padding(toLength: targetWidth - w, withPad: " ", startingAt: 0)
  }
}
