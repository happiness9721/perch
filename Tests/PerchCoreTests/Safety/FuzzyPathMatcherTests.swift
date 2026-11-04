import Foundation
import Testing

@testable import PerchCore

struct FuzzyPathMatcherTests {
  private let tempDir: URL
  private let workspaceURL: URL
  private let matcher: FuzzyPathMatcher

  init() throws {
    tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FuzzyPathMatcherTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    workspaceURL = tempDir.appendingPathComponent("workspace")
    try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)

    // 建立測試檔案結構
    let sources = workspaceURL.appendingPathComponent("Sources")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)

    let perchCore = sources.appendingPathComponent("PerchCore")
    try FileManager.default.createDirectory(at: perchCore, withIntermediateDirectories: true)

    let tools = perchCore.appendingPathComponent("Tools")
    try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)

    let safety = perchCore.appendingPathComponent("Safety")
    try FileManager.default.createDirectory(at: safety, withIntermediateDirectories: true)

    let tests = workspaceURL.appendingPathComponent("Tests")
    try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)

    // 寫入測試檔案
    try "read content".write(
      to: tools.appendingPathComponent("ReadTool.swift"), atomically: true, encoding: .utf8)
    try "write content".write(
      to: tools.appendingPathComponent("WriteTool.swift"), atomically: true, encoding: .utf8)
    try "edit content".write(
      to: tools.appendingPathComponent("EditTool.swift"), atomically: true, encoding: .utf8)
    try "bash content".write(
      to: tools.appendingPathComponent("BashTool.swift"), atomically: true, encoding: .utf8)

    try "resolver content".write(
      to: safety.appendingPathComponent("SafePathResolver.swift"), atomically: true, encoding: .utf8
    )
    try "matcher content".write(
      to: safety.appendingPathComponent("FuzzyPathMatcher.swift"), atomically: true, encoding: .utf8
    )

    try "test content".write(
      to: tests.appendingPathComponent("ReadToolTests.swift"), atomically: true, encoding: .utf8)
    try "test content".write(
      to: tests.appendingPathComponent("WriteToolTests.swift"), atomically: true, encoding: .utf8)

    matcher = FuzzyPathMatcher(workspaceURL: workspaceURL, maxSuggestions: 5, maxSearchDepth: 4)
  }

  @Test("找到相同檔名不同目錄的檔案")
  func testSameFileNameDifferentDir() throws {
    let suggestions = matcher.findSuggestions(for: "Sources/PerchCore/Tools/ReadTool.swift")
    #expect(suggestions.contains("Sources/PerchCore/Tools/ReadTool.swift"))
    #expect(suggestions.contains("Tests/ReadToolTests.swift"))
  }

  @Test("模糊比對檔名拼寫錯誤")
  func testFuzzyMatchTypo() throws {
    // 複數 s
    let suggestions = matcher.findSuggestions(for: "Sources/PerchCore/Tools/ReadTools.swift")
    #expect(suggestions.contains("Sources/PerchCore/Tools/ReadTool.swift"))
  }

  @Test("模糊比對目錄拼寫錯誤")
  func testFuzzyMatchDirTypo() throws {
    let suggestions = matcher.findSuggestions(for: "Source/PerchCore/Tools/ReadTool.swift")  // 少 s
    #expect(suggestions.contains("Sources/PerchCore/Tools/ReadTool.swift"))
  }

  @Test("完全不存在的檔案（目錄也不存在）")
  func testNonExistentFile() throws {
    // 當目錄和檔名都不存在時，仍可能根據副檔名等找到工作區內其他 .swift 檔案
    let suggestions = matcher.findSuggestions(for: "NonExistentDir/NonExistent.swift")
    #expect(!suggestions.isEmpty)  // 實際上會根據副檔名找到其他 .swift 檔案
  }

  @Test("目錄存在但檔名完全不同應回傳同目錄下檔案")
  func testExistingDirWrongFileName() throws {
    let suggestions = matcher.findSuggestions(for: "Sources/PerchCore/Tools/NonExistent.swift")
    // 應該建議同目錄下的 .swift 檔案
    #expect(!suggestions.isEmpty)
    #expect(suggestions.contains("Sources/PerchCore/Tools/ReadTool.swift"))
  }

  @Test("副檔名相符加分")
  func testExtensionMatch() throws {
    let suggestions = matcher.findSuggestions(for: "Sources/PerchCore/Tools/ReadToolTests.swift")
    // ReadToolTests.swift 存在於 Tests/ 目錄
    #expect(suggestions.contains("Tests/ReadToolTests.swift"))
  }

  @Test("格式化建議訊息")
  func testFormatSuggestions() throws {
    let suggestions = ["Sources/PerchCore/Tools/ReadTool.swift", "Tests/ReadToolTests.swift"]
    let formatted = matcher.formatSuggestions(suggestions, for: "WrongPath.swift")
    #expect(formatted.contains("File 'WrongPath.swift' not found"))
    #expect(formatted.contains("Sources/PerchCore/Tools/ReadTool.swift"))
    #expect(formatted.contains("Tests/ReadToolTests.swift"))
  }

  @Test("空建議訊息")
  func testEmptySuggestions() throws {
    let formatted = matcher.formatSuggestions([], for: "NonExistent.swift")
    #expect(formatted.contains("No similar files found"))
  }

  @Test("跳過 .git 目錄")
  func testSkipGitDir() throws {
    let gitDir = workspaceURL.appendingPathComponent(".git")
    try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
    try "config".write(
      to: gitDir.appendingPathComponent("config"), atomically: true, encoding: .utf8)

    let suggestions = matcher.findSuggestions(for: ".git/config")
    #expect(suggestions.isEmpty)  // .git 應被跳過
  }

  @Test("跳過 node_modules 目錄")
  func testSkipNodeModules() throws {
    let nodeModules = workspaceURL.appendingPathComponent("node_modules")
    try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
    let pkgDir = nodeModules.appendingPathComponent("some-package")
    try FileManager.default.createDirectory(at: pkgDir, withIntermediateDirectories: true)
    try "content".write(
      to: pkgDir.appendingPathComponent("index.js"), atomically: true, encoding: .utf8)

    let suggestions = matcher.findSuggestions(for: "node_modules/some-package/index.js")
    #expect(suggestions.isEmpty)  // node_modules 應被跳過
  }

  @Test("大小寫不敏感比對")
  func testCaseInsensitiveMatch() throws {
    let suggestions = matcher.findSuggestions(for: "sources/perchcore/tools/readtool.swift")
    #expect(suggestions.contains("Sources/PerchCore/Tools/ReadTool.swift"))
  }

  @Test("深度限制")
  func testMaxDepth() throws {
    // 建立深層目錄
    var deepDir = workspaceURL
    for i in 1...6 {
      deepDir = deepDir.appendingPathComponent("level\(i)")
      try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)
    }
    try "deep".write(
      to: deepDir.appendingPathComponent("DeepFile.swift"), atomically: true, encoding: .utf8)

    let suggestions = matcher.findSuggestions(
      for: "level1/level2/level3/level4/level5/level6/DeepFile.swift")
    // maxSearchDepth = 4，所以 level5 以下的 DeepFile.swift 不應被搜尋到
    #expect(!suggestions.contains("level1/level2/level3/level4/level5/level6/DeepFile.swift"))
    // 但同 workspace 內淺層的檔案仍可能被建議（基於副檔名相符等）
  }
}
