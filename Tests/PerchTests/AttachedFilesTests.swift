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
    #expect(displayPrompt.contains("--- End File: long.txt ---"))
    #expect(displayPrompt.contains("User Prompt:\n請分析此檔案"))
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
      Below are file contents attached by the user (refer to subsequent instructions):

      --- File: sample.txt ---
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
      --- End File: sample.txt ---

      User Prompt:
      使用者自訂提示
      """

    let truncated = InteractiveSession.truncatePromptForDisplay(rawPrompt)
    #expect(truncated.contains("Line 10"))
    #expect(!truncated.contains("Line 11"))
    #expect(!truncated.contains("Line 12"))
    #expect(truncated.contains("... [2 lines truncated]"))
    #expect(truncated.contains("--- End File: sample.txt ---"))
    #expect(truncated.contains("User Prompt:\n使用者自訂提示"))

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

  @Test("✅ 附加圖片檔案時加入 attachedAttachments 供視覺能力使用，不污染文字 prompt 快取")
  func testAttachImageFile() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    // 建立 1x1 PNG 二進位檔案
    let pngBytes: [UInt8] = [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
      0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
      0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]
    let imageURL = tempURL.appendingPathComponent("sample.png")
    try Data(pngBytes).write(to: imageURL)

    session.attachFile("sample.png")

    #expect(session.attachedAttachments.count == 1)
    #expect(session.attachedAttachments.first?.isImage == true)
    #expect(session.attachedAttachments.first?.relativePath == "sample.png")
    // 文字檔案快取應為空，不應把二進位亂碼當作文字注入 prompt
    #expect(session.attachedFiles.isEmpty)

    let prompt = session.buildPromptWithAttachments("請看圖片")
    #expect(prompt == "請看圖片")
  }

  @Test("✅ 附加 Workspace 外部的本機圖片檔案時，安全容許作為視覺附件載入")
  func testAttachExternalImageFile() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let externalDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_ext_img_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: externalDir) }

    let pngBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    let externalImage = externalDir.appendingPathComponent("external.png")
    try Data(pngBytes).write(to: externalImage)

    session.attachFile(externalImage.path)

    #expect(session.attachedAttachments.count == 1)
    #expect(session.attachedAttachments.first?.isImage == true)
    #expect(session.attachedAttachments.first?.absolutePath == externalImage.path)
  }
}
