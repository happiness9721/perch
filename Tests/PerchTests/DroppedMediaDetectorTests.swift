import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("圖片拖曳解析與附件狀態測試 (DroppedMediaDetector & Theme)")
struct DroppedMediaDetectorTests {

  @Test("✅ 正確解析單一未加引號的圖片路徑")
  func testSingleUnquotedImagePath() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let imageURL = tempDir.appendingPathComponent("screenshot.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageURL)

    let input = imageURL.path + " "
    let extracted = DroppedMediaDetector.extractImagePaths(from: input)
    #expect(extracted != nil)
    #expect(extracted?.count == 1)
    #expect(extracted?.first == imageURL.path)
  }

  @Test("✅ 正確解析單引號與雙引號包覆的圖片路徑")
  func testQuotedImagePath() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let imageURL = tempDir.appendingPathComponent("my photo.jpg")
    try Data([0xFF, 0xD8, 0xFF]).write(to: imageURL)

    // 單引號
    let singleQuoted = "'\(imageURL.path)'"
    let ext1 = DroppedMediaDetector.extractImagePaths(from: singleQuoted)
    #expect(ext1?.first == imageURL.path)

    // 雙引號
    let doubleQuoted = "\"\(imageURL.path)\""
    let ext2 = DroppedMediaDetector.extractImagePaths(from: doubleQuoted)
    #expect(ext2?.first == imageURL.path)
  }

  @Test("✅ 正確解析反斜線跳脫空格的路徑（Terminal 常見格式）")
  func testEscapedSpacePath() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let imageURL = tempDir.appendingPathComponent("my test image.webp")
    try Data("RIFF".utf8).write(to: imageURL)

    let escaped = imageURL.path.replacingOccurrences(of: " ", with: "\\ ")
    let extracted = DroppedMediaDetector.extractImagePaths(from: escaped)
    #expect(extracted?.first == imageURL.path)
  }

  @Test("✅ 正確解析多個同時拖曳的圖片路徑")
  func testMultipleImages() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let img1 = tempDir.appendingPathComponent("first.png")
    let img2 = tempDir.appendingPathComponent("second.jpg")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: img1)
    try Data([0xFF, 0xD8, 0xFF]).write(to: img2)

    let combined = "'\(img1.path)' '\(img2.path)'"
    let extracted = DroppedMediaDetector.extractImagePaths(from: combined)
    #expect(extracted?.count == 2)
    #expect(extracted?.contains(img1.path) == true)
    #expect(extracted?.contains(img2.path) == true)
  }

  @Test("🛡️ 非圖片檔案或不存在的檔案應回傳 nil（維持一般文字貼上處理）")
  func testNonImageReturnsNil() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    // 文字檔（即使存在也不是圖片）
    let textURL = tempDir.appendingPathComponent("notes.txt")
    try "hello".write(to: textURL, atomically: true, encoding: .utf8)
    #expect(DroppedMediaDetector.extractImagePaths(from: textURL.path) == nil)

    // 不存在的圖片檔案
    let missing = tempDir.appendingPathComponent("ghost.png").path
    #expect(DroppedMediaDetector.extractImagePaths(from: missing) == nil)

    // 一般自然語言句子中夾雜路徑
    let sentence = "Please check this path /tmp/nonexistent.png"
    #expect(DroppedMediaDetector.extractImagePaths(from: sentence) == nil)
  }

  @Test("✅ formatFileSize 檔案大小格式化輸出正確")
  func testFormatFileSize() {
    #expect(PerchTheme.formatFileSize(500) == "500 B")
    #expect(PerchTheme.formatFileSize(31 * 1024) == "31 KB")
    #expect(PerchTheme.formatFileSize(1024 * 1024) == "1.0 MB")
    #expect(PerchTheme.formatFileSize(Int(1.5 * 1024 * 1024)) == "1.5 MB")
  }

  @Test("✅ renderMediaAttachmentLines 符合 Antigravity-CLI 樣式（單張圖片折疊與展開）")
  func testRenderMediaAttachmentLinesSingle() {
    let fakeData = Data(repeating: 0x42, count: 31 * 1024)  // 31 KB
    let att = Attachment(
      relativePath: "screenshot.png",
      absolutePath: "/tmp/screenshot.png",
      mimeType: "image/png",
      data: fakeData
    )

    // 折疊狀態
    let collapsedLines = PerchTheme.renderMediaAttachmentLines(
      attachments: [att],
      isExpanded: false,
      includeHints: true
    )
    #expect(collapsedLines.count == 1)
    let firstLine = collapsedLines[0]
    #expect(firstLine.contains("▸"))
    #expect(firstLine.contains("📎"))
    #expect(firstLine.contains("1 media attached (file, 31 KB, image/png)"))
    #expect(firstLine.contains("ctrl+o to expand"))

    // 展開狀態
    let expandedLines = PerchTheme.renderMediaAttachmentLines(
      attachments: [att],
      isExpanded: true,
      includeHints: true
    )
    #expect(expandedLines.count == 2)
    #expect(expandedLines[0].contains("▾"))
    #expect(expandedLines[0].contains("ctrl+o to collapse"))
    #expect(expandedLines[1].contains("screenshot.png"))
    #expect(expandedLines[1].contains("31 KB"))
    #expect(expandedLines[1].contains("image/png"))
  }

  @Test("✅ renderMediaAttachmentLines 多張圖片顯示數量與清單")
  func testRenderMediaAttachmentLinesMultiple() {
    let data1 = Data(repeating: 0x42, count: 10 * 1024)
    let data2 = Data(repeating: 0x43, count: 20 * 1024)
    let att1 = Attachment(
      relativePath: "a.png",
      absolutePath: "/tmp/a.png",
      mimeType: "image/png",
      data: data1
    )
    let att2 = Attachment(
      relativePath: "b.jpg",
      absolutePath: "/tmp/b.jpg",
      mimeType: "image/jpeg",
      data: data2
    )

    let collapsed = PerchTheme.renderMediaAttachmentLines(
      attachments: [att1, att2],
      isExpanded: false,
      includeHints: true
    )
    #expect(collapsed.count == 1)
    #expect(collapsed[0].contains("2 media attached"))
    #expect(collapsed[0].contains("ctrl+o to expand"))

    let expanded = PerchTheme.renderMediaAttachmentLines(
      attachments: [att1, att2],
      isExpanded: true,
      includeHints: true
    )
    #expect(expanded.count == 3)
    #expect(expanded[0].contains("2 media attached"))
    #expect(expanded[0].contains("ctrl+o to collapse"))
    #expect(expanded[1].contains("a.png"))
    #expect(expanded[2].contains("b.jpg"))
  }

  @Test("✅ 移除媒體附件時 Prompt 頂部收縮計算正確（不造成多餘空白或位置漂移）")
  func testPromptStateShrinkCalculation() {
    var state = PromptRenderState()
    // 模擬已附加圖片時的狀態
    state.previousHeight = 5
    state.previousTopHeight = 1
    state.previousBottomMenuHeight = 0
    state.previousCursorLine = 0

    // 刪除附件後：topHeight 降為 0，currentHeight 降為 4
    let newTopHeight = 0
    let newCurrentHeight = 4
    let newBottomMenuHeight = 0

    let topShrink = max(0, state.previousTopHeight - newTopHeight)
    let bottomShrink = max(0, state.previousBottomMenuHeight - newBottomMenuHeight)
    let linesBelow = (state.previousHeight - newCurrentHeight) - topShrink - bottomShrink

    #expect(topShrink == 1)
    #expect(bottomShrink == 0)
    // 頂部收縮量已由頂部清除並向下推移吸收，底部不應額外向下滾動或清除（linesBelow 必須為 0）
    #expect(linesBelow == 0)
  }
}
