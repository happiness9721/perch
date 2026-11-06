import Foundation
import Testing

@testable import PerchCLI

@Suite("PersistentHistoryManager 持久化命令歷史測試")
struct PersistentHistoryManagerTests {

  @Test("✅ 追加與載入歷史條目")
  func testAppendAndLoad() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let historyFile = tempDir.appendingPathComponent(".perch_history")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    manager.append("command 1")
    manager.append("command 2")
    manager.append("")

    let entries = manager.load()
    #expect(entries == ["command 1", "command 2"])

    let raw = try String(contentsOf: historyFile, encoding: .utf8)
    #expect(raw.contains("command 1"))
    #expect(raw.contains("command 2"))
  }

  @Test("✅ 載入不存在的歷史檔案回傳空陣列")
  func testLoadNonExistentReturnsEmpty() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let historyFile = tempDir.appendingPathComponent(".perch_history")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    let entries = manager.load()
    #expect(entries.isEmpty)
  }
}
