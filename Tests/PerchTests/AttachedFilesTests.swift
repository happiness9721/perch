import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("附加檔案與螢幕輸出截斷測試 (AttachedFilesTests)")
struct AttachedFilesTests {

  private func createSession() throws -> (InteractiveSession, URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_attached_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)

    let context = try ToolContext(workspaceURL: tempURL)
    let session = InteractiveSession(
      context: context,
      model: "mock-local",
      reasoning: "standard",
      tracing: false,
      debugLog: false,
      tokens: false,
      contextWindow: 128_000,
      isInteractive: false
    )
    return (session, tempURL)
  }

  @Test("✅ 附加超過 10 行的文字檔案時，forDisplay=true 截斷為前 10 行並顯示剩餘行數，forDisplay=false 保留完整內容")
  func testLongAttachedFileTruncationForDisplay() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let longLines = (1...25).map { "Line \($0) of the long file content" }.joined(separator: "\n")
    let testFile = tempURL.appendingPathComponent("long.txt")
    try longLines.write(to: testFile, atomically: true, encoding: .utf8)

    session.attachFile("long.txt")

    // 1. 給模型參考的完整 prompt (forDisplay: false，預設值)
    let fullPrompt = session.buildPromptWithAttachments("請分析此檔案", forDisplay: false)
    #expect(fullPrompt.contains("Line 1 of the long file content"))
    #expect(fullPrompt.contains("Line 25 of the long file content"))
    #expect(!fullPrompt.contains("lines truncated"))

    // 2. 螢幕顯示用的 prompt (forDisplay: true)
    let displayPrompt = session.buildPromptWithAttachments("請分析此檔案", forDisplay: true)
    #expect(displayPrompt.contains("Line 1 of the long file content"))
    #expect(displayPrompt.contains("Line 10 of the long file content"))
    #expect(!displayPrompt.contains("Line 11 of the long file content"))
    #expect(!displayPrompt.contains("Line 25 of the long file content"))
    #expect(displayPrompt.contains("... [15 lines truncated]"))
    #expect(displayPrompt.contains("--- 結束：long.txt ---"))
    #expect(displayPrompt.contains("使用者提示：\n請分析此檔案"))
  }

  @Test("✅ 附加 10 行以內的文字檔案時，forDisplay=true 不會截斷")
  func testShortAttachedFileNotTruncated() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let shortLines = (1...5).map { "Short line \($0)" }.joined(separator: "\n")
    let testFile = tempURL.appendingPathComponent("short.txt")
    try shortLines.write(to: testFile, atomically: true, encoding: .utf8)

    session.attachFile("short.txt")

    let displayPrompt = session.buildPromptWithAttachments("請看短檔案", forDisplay: true)
    #expect(displayPrompt.contains("Short line 1"))
    #expect(displayPrompt.contains("Short line 5"))
    #expect(!displayPrompt.contains("lines truncated"))
  }

  @Test("✅ 多個附加檔案各自獨立依行數截斷")
  func testMultipleAttachedFilesTruncation() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let longContent = (1...20).map { "LongA \($0)" }.joined(separator: "\n")
    let shortContent = (1...3).map { "ShortB \($0)" }.joined(separator: "\n")

    try longContent.write(
      to: tempURL.appendingPathComponent("fileA.txt"), atomically: true, encoding: .utf8)
    try shortContent.write(
      to: tempURL.appendingPathComponent("fileB.txt"), atomically: true, encoding: .utf8)

    session.attachFile("fileA.txt")
    session.attachFile("fileB.txt")

    let displayPrompt = session.buildPromptWithAttachments("比較兩檔案", forDisplay: true)
    #expect(displayPrompt.contains("LongA 10"))
    #expect(!displayPrompt.contains("LongA 11"))
    #expect(displayPrompt.contains("... [10 lines truncated]"))

    #expect(displayPrompt.contains("ShortB 1"))
    #expect(displayPrompt.contains("ShortB 3"))
  }

  @Test("✅ truncatePromptForDisplay 能將完整 prompt 中的長附加檔案區塊安全截斷，且不重複截斷")
  func testTruncatePromptForDisplay() throws {
    let rawPrompt = """
      以下是使用者附加的檔案內容（請參考後續提示）：

      --- 檔案：sample.txt ---
      Line 1
      Line 2
      Line 3
      Line 4
      Line 5
      Line 6
      Line 7
      Line 8
      Line 9
      Line 10
      Line 11
      Line 12
      --- 結束：sample.txt ---

      使用者提示：
      使用者自訂提示
      """

    let truncated = InteractiveSession.truncatePromptForDisplay(rawPrompt)
    #expect(truncated.contains("Line 10"))
    #expect(!truncated.contains("Line 11"))
    #expect(!truncated.contains("Line 12"))
    #expect(truncated.contains("... [2 lines truncated]"))
    #expect(truncated.contains("--- 結束：sample.txt ---"))
    #expect(truncated.contains("使用者提示：\n使用者自訂提示"))

    // 重複調用不會重複截斷
    let secondPass = InteractiveSession.truncatePromptForDisplay(truncated)
    #expect(secondPass == truncated)
  }

  @Test("✅ 使用者本身輸入的多行提示不會被截斷")
  func testUserPromptNeverTruncated() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let longUserPrompt = (1...30).map { "User instruction \($0)" }.joined(separator: "\n")
    let displayPrompt = session.buildPromptWithAttachments(longUserPrompt, forDisplay: true)

    #expect(displayPrompt.contains("User instruction 1"))
    #expect(displayPrompt.contains("User instruction 30"))
  }
}
