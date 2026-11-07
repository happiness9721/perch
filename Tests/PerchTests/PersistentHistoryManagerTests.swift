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

    let historyFile = tempDir.appendingPathComponent("history.sqlite3")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    manager.append("command 1")
    manager.append("command 2")
    manager.append("")

    let entries = manager.load()
    #expect(entries == ["command 1", "command 2"])
    #expect(FileManager.default.fileExists(atPath: historyFile.path))
  }

  @Test("✅ 載入不存在的歷史檔案回傳空陣列")
  func testLoadNonExistentReturnsEmpty() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let historyFile = tempDir.appendingPathComponent("history.sqlite3")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    let entries = manager.load()
    #expect(entries.isEmpty)
  }

  @Test("✅ 完整保留多行輸入之換行與空行格式")
  func testMultilineInputPreservation() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let historyFile = tempDir.appendingPathComponent("history.sqlite3")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    let multiline = """
      func example() {
        print("line 1")

        print("line 3")
      }
      """
    manager.append(multiline)
    manager.append("single line command")

    let entries = manager.load()
    #expect(entries.count == 2)
    #expect(entries[0] == multiline)
    #expect(entries[1] == "single line command")
    #expect(entries[0].components(separatedBy: "\n").count == 5)
  }

  @Test("✅ 自動過濾連續相同的歷史紀錄")
  func testConsecutiveDuplicatesSkipped() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let historyFile = tempDir.appendingPathComponent("history.sqlite3")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    manager.append("git status")
    manager.append("git status")
    manager.append("git diff")
    manager.append("git status")

    let entries = manager.load()
    #expect(entries == ["git status", "git diff", "git status"])
  }

  @Test("✅ saveAll 覆寫與 clear 清空資料庫")
  func testSaveAllAndClear() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let historyFile = tempDir.appendingPathComponent("history.sqlite3")
    let manager = PersistentHistoryManager(historyURL: historyFile)

    manager.saveAll(["cmd A\nline 2", "cmd B", "cmd C"])
    #expect(manager.load().count == 3)

    manager.clear()
    #expect(manager.load().isEmpty)
  }
}
