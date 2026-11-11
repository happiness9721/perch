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

  @Test("✅ 附加文字檔案時，forDisplay=true 不輸出檔案內容（螢幕輸出僅保留提示），forDisplay=false 保留完整內容給模型 API")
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
    #expect(fullPrompt.contains("--- File: long.txt ---"))

    // 2. 螢幕顯示用的 prompt (forDisplay: true)：不應輸出檔案內容
    let displayPrompt = session.buildPromptWithAttachments("請分析此檔案", forDisplay: true)
    #expect(!displayPrompt.contains("Line 1 of the long file content"))
    #expect(!displayPrompt.contains("--- File: long.txt ---"))
    #expect(displayPrompt == "請分析此檔案")
  }

  @Test("✅ 附加 10 行以內的文字檔案時，forDisplay=true 同樣不輸出檔案內容，直接呈現使用者提示")
  func testShortAttachedFileNotTruncated() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let shortLines = (1...5).map { "Short line \($0)" }.joined(separator: "\n")
    let testFile = tempURL.appendingPathComponent("short.txt")
    try shortLines.write(to: testFile, atomically: true, encoding: .utf8)

    session.attachFile("short.txt")

    let displayPrompt = session.buildPromptWithAttachments("請看短檔案", forDisplay: true)
    #expect(!displayPrompt.contains("Short line 1"))
    #expect(!displayPrompt.contains("--- File: short.txt ---"))
    #expect(displayPrompt == "請看短檔案")
  }

  @Test("✅ 多個附加檔案時，forDisplay=true 均不輸出檔案內容，forDisplay=false 均附上內容")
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
    #expect(!displayPrompt.contains("LongA 1"))
    #expect(!displayPrompt.contains("ShortB 1"))
    #expect(displayPrompt == "比較兩檔案")

    let fullPrompt = session.buildPromptWithAttachments("比較兩檔案", forDisplay: false)
    #expect(fullPrompt.contains("LongA 1"))
    #expect(fullPrompt.contains("ShortB 1"))
    #expect(fullPrompt.contains("--- File: fileA.txt ---"))
    #expect(fullPrompt.contains("--- File: fileB.txt ---"))
  }

  @Test("✅ processAtAttachments 確認存在之檔案在輸出時套上 []，不存在之檔案保持原樣")
  func testProcessAtAttachmentsConfirmedAndUnconfirmed() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let testFile = tempURL.appendingPathComponent("AGENTS.md")
    try "Project guidelines".write(to: testFile, atomically: true, encoding: .utf8)

    let prompt = "請看 @AGENTS.md 以及 @notfound.txt"
    let (processed, newlyAttached) = session.processAtAttachments(in: prompt)

    #expect(processed == "請看 @[AGENTS.md] 以及 @notfound.txt")
    #expect(newlyAttached == ["AGENTS.md"])
    #expect(session.attachedFiles.contains("AGENTS.md"))
    #expect(!session.attachedFiles.contains("notfound.txt"))
  }

  @Test("✅ processAtAttachments 支援行號語法 @file#L1-L10，僅附加指定行號且輸出為 @[file]#L1-L10")
  func testProcessAtAttachmentsWithLineRange() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let lines = (1...15).map { "Code line \($0)" }.joined(separator: "\n")
    let testFile = tempURL.appendingPathComponent("Code.swift")
    try lines.write(to: testFile, atomically: true, encoding: .utf8)

    let prompt = "請重構 @Code.swift#L2-L4 謝謝"
    let (processed, newlyAttached) = session.processAtAttachments(in: prompt)

    #expect(processed == "請重構 @[Code.swift]#L2-L4 謝謝")
    #expect(newlyAttached == ["Code.swift#L2-L4"])
    #expect(session.attachedFiles.contains("Code.swift#L2-L4"))

    // 檢查附加內容是否只有行號指定切片（不用附上整份 code）
    let content = session.attachedFileContents["Code.swift#L2-L4"] ?? ""
    #expect(content == "Code line 2\nCode line 3\nCode line 4")
    #expect(!content.contains("Code line 1\n"))
    #expect(!content.contains("Code line 5"))

    // 呼叫 API 用的 fullPrompt 需包含此切片內容
    let fullPrompt = session.buildPromptWithAttachments(processed, forDisplay: false)
    #expect(fullPrompt.contains("--- File: Code.swift#L2-L4 ---"))
    #expect(fullPrompt.contains("Code line 2"))
    #expect(!fullPrompt.contains("Code line 5"))

    // 輸出到畫面的 displayPrompt 則不含檔案內容
    let displayPrompt = session.buildPromptWithAttachments(processed, forDisplay: true)
    #expect(!displayPrompt.contains("Code line 2"))
    #expect(displayPrompt == "請重構 @[Code.swift]#L2-L4 謝謝")
  }

  @Test("✅ processAtAttachments 支援使用者已輸入 @[file] 或 @[file]#L1-L10 語法")
  func testProcessAtAttachmentsAlreadyBracketed() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let lines = (1...10).map { "Line \($0)" }.joined(separator: "\n")
    let testFile = tempURL.appendingPathComponent("Doc.md")
    try lines.write(to: testFile, atomically: true, encoding: .utf8)

    let prompt1 = "請看 @[Doc.md]"
    let (p1, n1) = session.processAtAttachments(in: prompt1)
    #expect(p1 == "請看 @[Doc.md]")
    #expect(n1 == ["Doc.md"])

    session.clearAttachedFiles()

    let prompt2 = "請看 @[Doc.md]#L3-L5"
    let (p2, n2) = session.processAtAttachments(in: prompt2)
    #expect(p2 == "請看 @[Doc.md]#L3-L5")
    #expect(n2 == ["Doc.md#L3-L5"])
    #expect(session.attachedFileContents["Doc.md#L3-L5"] == "Line 3\nLine 4\nLine 5")
  }

  @Test("✅ stripAttachedFileContentBlocks 正確移除檔案內容區塊，僅保留使用者提示")
  func testStripAttachedFileContentBlocks() {
    let raw = """
      Below are file contents attached by the user (refer to subsequent instructions):

      --- File: AGENTS.md ---
      Line 1
      Line 2
      --- End File: AGENTS.md ---

      User Prompt:
      請看 @[AGENTS.md]
      """

    let stripped = InteractiveSession.stripAttachedFileContentBlocks(from: raw)
    #expect(stripped == "請看 @[AGENTS.md]")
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
