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
        "defaultProvider": "nvidia",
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
    #expect(settings?.defaultProvider == "nvidia")
    #expect(settings?.language == "zh-TW")
    #expect(settings?.reasoningTier == "high")
    #expect(settings?.enableTracing == true)
    #expect(settings?.showTokenUsage == true)
  }

  @Test("✅ 支援別名解析 (model, provider, userLanguage, reasoning, tracing, tokens)")
  func testParseAliasSettings() throws {
    let jsonString = """
      {
        "model": "openai/gpt-4o",
        "provider": "openai",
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
    #expect(settings?.defaultProvider == "openai")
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
}
