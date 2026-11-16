import Foundation
import PerchCore
import Testing

@Suite("AgentSettings 使用者偏好與預設設定測試 (AgentSettings)")
struct AgentSettingsTests {
  @Test("✅ 正確解析標準 settings.json 欄位")
  func testParseStandardSettings() throws {
    let jsonString = """
      {
        "defaultModel": "nvidia/nemotron-3-ultra-550b-a55b",
        "language": "zh-TW",
        "reasoningTier": "high",
        "enableTracing": true,
        "showTokenUsage": true
      }
      """
    let data = Data(jsonString.utf8)
    let settings = AgentSettings.parse(data: data)

    #expect(settings != nil)
    #expect(settings?.defaultModel == "nvidia/nemotron-3-ultra-550b-a55b")
    #expect(settings?.language == "zh-TW")
    #expect(settings?.reasoningTier == "high")
    #expect(settings?.enableTracing == true)
    #expect(settings?.showTokenUsage == true)
  }

  @Test("✅ 支援別名解析 (model, userLanguage, reasoning, tracing, tokens)")
  func testParseAliasSettings() throws {
    let jsonString = """
      {
        "model": "openai/gpt-4o",
        "userLanguage": "繁體中文",
        "reasoning": "standard",
        "tracing": false,
        "tokens": false
      }
      """
    let data = Data(jsonString.utf8)
    let settings = AgentSettings.parse(data: data)

    #expect(settings != nil)
    #expect(settings?.defaultModel == "openai/gpt-4o")
    #expect(settings?.language == "繁體中文")
    #expect(settings?.reasoningTier == "standard")
    #expect(settings?.enableTracing == false)
    #expect(settings?.showTokenUsage == false)
  }

  @Test("✅ languageInstruction 正確生成繁體中文指令")
  func testLanguageInstructionZhTW() {
    let settings = AgentSettings(language: "zh-TW")
    let instruction = settings.languageInstruction

    #expect(instruction != nil)
    #expect(instruction?.contains("Traditional Chinese (繁體中文, 台灣)") == true)
  }

  @Test("✅ languageInstruction 正確生成自訂語言指令")
  func testLanguageInstructionCustom() {
    let settings = AgentSettings(language: "Japanese")
    let instruction = settings.languageInstruction

    #expect(instruction != nil)
    #expect(instruction?.contains("Japanese") == true)
  }

  @Test("✅ 當未設定 language 時 languageInstruction 回傳 nil")
  func testLanguageInstructionNil() {
    let settings = AgentSettings(language: nil)
    #expect(settings.languageInstruction == nil)

    let emptySettings = AgentSettings(language: "   ")
    #expect(emptySettings.languageInstruction == nil)
  }

  @Test("✅ 解析 enableTaskCompletionSound 欄位與別名")
  func testParseTaskCompletionSound() throws {
    let jsonString = """
      {
        "enableTaskCompletionSound": true
      }
      """
    let data = Data(jsonString.utf8)
    let settings = AgentSettings.parse(data: data)

    #expect(settings?.enableTaskCompletionSound == true)
  }

  @Test("✅ enableTaskCompletionSound 支援別名 taskCompletionSound 與 completionSound")
  func testParseTaskCompletionSoundAliases() throws {
    let json1 = Data("{\"taskCompletionSound\": true}".utf8)
    let json2 = Data("{\"completionSound\": true}".utf8)
    #expect(AgentSettings.parse(data: json1)?.enableTaskCompletionSound == true)
    #expect(AgentSettings.parse(data: json2)?.enableTaskCompletionSound == true)
  }

  @Test("✅ enableTaskCompletionSound 預設為 nil（關閉）")
  func testTaskCompletionSoundDefaultNil() {
    let settings = AgentSettings()
    #expect(settings.enableTaskCompletionSound == nil)
  }

  @Test("✅ 解析 enableDebugLog 欄位與別名")
  func testParseEnableDebugLog() throws {
    let json1 = Data("{\"enableDebugLog\": true}".utf8)
    let json2 = Data("{\"debugLog\": true}".utf8)
    let json3 = Data("{\"enableLogging\": true}".utf8)
    #expect(AgentSettings.parse(data: json1)?.enableDebugLog == true)
    #expect(AgentSettings.parse(data: json2)?.enableDebugLog == true)
    #expect(AgentSettings.parse(data: json3)?.enableDebugLog == true)
  }

  @Test("✅ enableDebugLog 預設為 nil（關閉）")
  func testEnableDebugLogDefaultNil() {
    let settings = AgentSettings()
    #expect(settings.enableDebugLog == nil)
  }

  @Test("✅ 解析 enableSandboxedBash 欄位與值")
  func testParseEnableSandboxedBash() throws {
    let jsonTrue = Data("{\"enableSandboxedBash\": true}".utf8)
    let jsonFalse = Data("{\"enableSandboxedBash\": false}".utf8)
    #expect(AgentSettings.parse(data: jsonTrue)?.enableSandboxedBash == true)
    #expect(AgentSettings.parse(data: jsonFalse)?.enableSandboxedBash == false)
  }

  @Test("✅ enableSandboxedBash 支援別名 sandboxedBash 與 sandboxBash")
  func testParseEnableSandboxedBashAliases() throws {
    let json1 = Data("{\"sandboxedBash\": true}".utf8)
    let json2 = Data("{\"sandboxBash\": false}".utf8)
    #expect(AgentSettings.parse(data: json1)?.enableSandboxedBash == true)
    #expect(AgentSettings.parse(data: json2)?.enableSandboxedBash == false)
  }

  @Test("✅ enableSandboxedBash 預設為 nil")
  func testEnableSandboxedBashDefaultNil() {
    let settings = AgentSettings()
    #expect(settings.enableSandboxedBash == nil)
  }

  @Test("✅ load 從指定 home 目錄載入 .perch/agent/settings.json")
  func testLoadFromHomeDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_settings_\(UUID().uuidString)")
    let agentDir = tempDir.appendingPathComponent(".perch/agent")
    try FileManager.default.createDirectory(at: agentDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let settingsFile = agentDir.appendingPathComponent("settings.json")
    let json = """
      {
        "defaultModel": "custom-model",
        "language": "en"
      }
      """
    try json.write(to: settingsFile, atomically: true, encoding: .utf8)

    let loaded = AgentSettings.load(customHomeURL: tempDir)
    #expect(loaded.defaultModel == "custom-model")
    #expect(loaded.language == "en")
    #expect(loaded.reasoningTier == nil)
  }

  @Test("✅ save 與 load 僅使用家目錄 ~/.perch/，不會於專案目錄讀寫 .perch/settings.json")
  func testSettingsNeverReadsOrWritesWorkspacePerchDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_settings_no_ws_\(UUID().uuidString)")
    let homeDir = tempDir.appendingPathComponent("home")
    let wsDir = tempDir.appendingPathComponent("workspace")
    let wsPerchDir = wsDir.appendingPathComponent(".perch")
    try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: wsPerchDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 即使專案目錄存在舊的 .perch/settings.json，也不得載入
    let wsSettingsFile = wsPerchDir.appendingPathComponent("settings.json")
    try "{\"defaultModel\": \"ws-model\"}".write(
      to: wsSettingsFile, atomically: true, encoding: .utf8)

    let loadedBeforeSave = AgentSettings.load(workspaceURL: wsDir, customHomeURL: homeDir)
    #expect(loadedBeforeSave.defaultModel == nil)

    // 傳入 workspaceURL 儲存時，必須寫入 homeDir/.perch/agent/settings.json
    let targetDir = tempDir.appendingPathComponent("fresh_ws")
    try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

    var settings = AgentSettings()
    settings.defaultModel = "home-model"
    let savedURL = try settings.save(workspaceURL: targetDir, customHomeURL: homeDir)

    #expect(
      savedURL.standardizedFileURL.path
        == homeDir.appendingPathComponent(".perch/agent/settings.json").standardizedFileURL.path
    )
    #expect(
      !FileManager.default.fileExists(atPath: targetDir.appendingPathComponent(".perch").path))

    let loadedAfterSave = AgentSettings.load(workspaceURL: targetDir, customHomeURL: homeDir)
    #expect(loadedAfterSave.defaultModel == "home-model")
  }

  @Test("✅ propertyOrder 欄位順序與程式碼完全一致")
  func testPropertyOrderExact() {
    let expected = [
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
    #expect(AgentSettings.propertyOrder == expected)
  }

  @Test("✅ 解析 maxOutputLines 欄位與別名 outputLines/maxDisplayLines/outputMessageLength")
  func testParseMaxOutputLines() throws {
    let json1 = Data("{\"maxOutputLines\": 25}".utf8)
    let json2 = Data("{\"outputLines\": 0}".utf8)
    let json3 = Data("{\"maxDisplayLines\": 50}".utf8)
    let json4 = Data("{\"outputMessageLength\": 100}".utf8)

    #expect(AgentSettings.parse(data: json1)?.maxOutputLines == 25)
    #expect(AgentSettings.parse(data: json2)?.maxOutputLines == 0)
    #expect(AgentSettings.parse(data: json3)?.maxOutputLines == 50)
    #expect(AgentSettings.parse(data: json4)?.maxOutputLines == 100)

    var settings = AgentSettings()
    settings.setValue("30", forKey: "maxoutputlines")
    #expect(settings.maxOutputLines == 30)

    settings.setValue("0", forKey: "lines")
    #expect(settings.maxOutputLines == 0)

    settings.setValue(nil, forKey: "maxOutputLines")
    #expect(settings.maxOutputLines == nil)
  }

  @Test("✅ 正確解析 enabledModels 陣列與別名 allowedModels")
  func testParseEnabledModels() throws {
    let jsonArray = """
      {
        "defaultModel": "nvidia/nemotron",
        "enabledModels": [
          "nvidia/nemotron",
          "meta/llama-3.1-70b-instruct"
        ]
      }
      """
    let settings1 = AgentSettings.parse(data: Data(jsonArray.utf8))
    #expect(
      settings1?.enabledModels == [
        "nvidia/nemotron",
        "meta/llama-3.1-70b-instruct",
      ])

    // 別名 allowedModels 與逗號分隔字串
    let jsonAlias = """
      {
        "allowedModels": "model-a, model-b ; model-c"
      }
      """
    let settings2 = AgentSettings.parse(data: Data(jsonAlias.utf8))
    #expect(settings2?.enabledModels == ["model-a", "model-b", "model-c"])
  }

  @Test("✅ toJSONString 序列化嚴格按照程式碼屬性排序，且未設定之欄位予以排除")
  func testToJSONStringOrderedKeysAndOmitNil() {
    var settings = AgentSettings()
    settings.defaultModel = "nvidia/nemotron"
    settings.enabledModels = ["nvidia/nemotron", "meta/llama-3.1"]
    settings.language = "zh-TW"
    settings.enableSandboxedBash = false

    let jsonStr = settings.toJSONString()

    // 確認有設定的欄位存在
    #expect(jsonStr.contains("\"defaultModel\": \"nvidia/nemotron\""))
    #expect(jsonStr.contains("\"enabledModels\": [\"nvidia/nemotron\", \"meta/llama-3.1\"]"))
    #expect(jsonStr.contains("\"language\": \"zh-TW\""))
    #expect(jsonStr.contains("\"enableSandboxedBash\": false"))

    // 確認未設定 (nil) 之欄位未留下任何設定
    #expect(!jsonStr.contains("reasoningTier"))
    #expect(!jsonStr.contains("enableTracing"))
    #expect(!jsonStr.contains("showTokenUsage"))
    #expect(!jsonStr.contains("enableTaskCompletionSound"))
    #expect(!jsonStr.contains("enableDebugLog"))

    // 確認順序嚴格符合：defaultModel 在 enabledModels 之前，enabledModels 在 language 之前，language 在 enableSandboxedBash 之前
    let rangeModel = try! #require(jsonStr.range(of: "defaultModel"))
    let rangeEnabled = try! #require(jsonStr.range(of: "enabledModels"))
    let rangeLang = try! #require(jsonStr.range(of: "language"))
    let rangeBash = try! #require(jsonStr.range(of: "enableSandboxedBash"))

    #expect(rangeModel.lowerBound < rangeEnabled.lowerBound)
    #expect(rangeEnabled.lowerBound < rangeLang.lowerBound)
    #expect(rangeLang.lowerBound < rangeBash.lowerBound)
  }

  @Test("✅ 所有欄位皆未設定時 toJSONString 產生合法空物件")
  func testToJSONStringAllNil() {
    let settings = AgentSettings()
    let jsonStr = settings.toJSONString()
    #expect(jsonStr.trimmingCharacters(in: .whitespacesAndNewlines) == "{}")
  }

  @Test("✅ setValue 支援名稱、別名、編號與清空")
  func testSetValueAndUnset() {
    var settings = AgentSettings()

    // 依編號設定
    settings.setValue("gpt-4o", forKey: "1")
    #expect(settings.defaultModel == "gpt-4o")

    // 依名稱設定
    settings.setValue("zh-TW", forKey: "language")
    #expect(settings.language == "zh-TW")

    // 設定 enabledModels
    settings.setValue(["model-x", "model-y"], forKey: "enabledModels")
    #expect(settings.enabledModels == ["model-x", "model-y"])

    settings.setValue("model-1, model-2", forKey: "allowedModels")
    #expect(settings.enabledModels == ["model-1", "model-2"])

    settings.setValue("unset", forKey: "enabledModels")
    #expect(settings.enabledModels == nil)

    // 依別名設定布林值
    settings.setValue("false", forKey: "sandbox")
    #expect(settings.enableSandboxedBash == false)

    // 清除欄位
    settings.setValue(nil, forKey: "1")
    #expect(settings.defaultModel == nil)

    settings.setValue("unset", forKey: "language")
    #expect(settings.language == nil)
  }
}
