import Foundation
import PerchCore
import Testing

@Suite("SessionDatabase 持久化與 Session 管理測試")
struct SessionDatabaseTests {

  private func createTempDatabase() -> (URL, URL) {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let dbURL = tempDir.appendingPathComponent("sessions.sqlite3")
    return (tempDir, dbURL)
  }

  @Test("✅ 建立、儲存與載入完整 Session（含工具調用與 BLOB 附件）")
  func testSaveAndLoadSession() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let workspacePath = tempDir.path

    let initialUsage = TokenUsage(promptTokens: 100, completionTokens: 50, cachedTokens: 20)
    let record = SessionRecord(
      id: "session-1",
      workspacePath: workspacePath,
      title: "First prompt test",
      model: "mock-local",
      reasoningTier: "standard",
      createdAt: Date(timeIntervalSince1970: 1000),
      updatedAt: Date(timeIntervalSince1970: 1050),
      cumulativeUsage: initialUsage,
      messageCount: 3
    )

    let testImageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let attachment = Attachment(
      relativePath: "test.png",
      absolutePath: "/tmp/test.png",
      mimeType: "image/png",
      data: testImageBytes
    )

    let messages: [ChatMessage] = [
      ChatMessage(role: .user, content: "Hello with image", attachments: [attachment]),
      ChatMessage(
        role: .assistant,
        content: "I will run bash",
        toolCalls: [
          ToolCall(id: "call-1", name: "bash", arguments: ["command": "echo 123", "flag": true])
        ]
      ),
      ChatMessage(role: .tool, content: "123\n", toolCallId: "call-1"),
    ]

    try db.saveSession(record, messages: messages)

    let loaded = db.loadSession(id: "session-1")
    #expect(loaded != nil)
    guard let (loadedRecord, loadedMessages) = loaded else { return }

    #expect(loadedRecord.id == "session-1")
    #expect(loadedRecord.title == "First prompt test")
    #expect(loadedRecord.model == "mock-local")
    #expect(loadedRecord.cumulativeUsage.promptTokens == 100)
    #expect(loadedRecord.cumulativeUsage.completionTokens == 50)
    #expect(loadedRecord.messageCount == 3)

    #expect(loadedMessages.count == 3)
    #expect(loadedMessages[0].role == .user)
    #expect(loadedMessages[0].content == "Hello with image")
    #expect(loadedMessages[0].attachments.count == 1)
    #expect(loadedMessages[0].attachments[0].relativePath == "test.png")
    #expect(loadedMessages[0].attachments[0].data == testImageBytes)

    #expect(loadedMessages[1].role == .assistant)
    #expect(loadedMessages[1].toolCalls?.count == 1)
    #expect(loadedMessages[1].toolCalls?[0].name == "bash")
    #expect(loadedMessages[1].toolCalls?[0].arguments["command"] as? String == "echo 123")

    #expect(loadedMessages[2].role == .tool)
    #expect(loadedMessages[2].toolCallId == "call-1")
  }

  @Test("✅ 依 Workspace 查詢列表與最新一筆 Session")
  func testListAndLatestSession() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let workspacePath = tempDir.path

    let s1 = SessionRecord(
      id: "s1",
      workspacePath: workspacePath,
      title: "Session 1",
      model: "mock-local",
      reasoningTier: "standard",
      createdAt: Date(timeIntervalSince1970: 100),
      updatedAt: Date(timeIntervalSince1970: 200),
      cumulativeUsage: TokenUsage(),
      messageCount: 1
    )
    let s2 = SessionRecord(
      id: "s2",
      workspacePath: workspacePath,
      title: "Session 2",
      model: "mock-local",
      reasoningTier: "standard",
      createdAt: Date(timeIntervalSince1970: 300),
      updatedAt: Date(timeIntervalSince1970: 400),
      cumulativeUsage: TokenUsage(),
      messageCount: 2
    )

    try db.saveSession(s1, messages: [ChatMessage(role: .user, content: "hi 1")])
    try db.saveSession(s2, messages: [ChatMessage(role: .user, content: "hi 2")])

    let list = db.listSessions(workspacePath: workspacePath)
    #expect(list.count == 2)
    #expect(list[0].id == "s2")
    #expect(list[1].id == "s1")

    let latest = db.latestSession(workspacePath: workspacePath)
    #expect(latest?.id == "s2")
  }

  @Test("✅ 刪除 Session 時連帶刪除關聯的 Messages (CASCADE)")
  func testDeleteSessionCascade() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let workspacePath = tempDir.path

    let s1 = SessionRecord(
      id: "s-delete",
      workspacePath: workspacePath,
      title: "To be deleted",
      model: "mock-local",
      reasoningTier: "standard",
      createdAt: Date(),
      updatedAt: Date(),
      cumulativeUsage: TokenUsage(),
      messageCount: 2
    )

    try db.saveSession(
      s1,
      messages: [
        ChatMessage(role: .user, content: "msg1"),
        ChatMessage(role: .assistant, content: "msg2"),
      ])

    #expect(db.loadSession(id: "s-delete") != nil)

    try db.deleteSession(id: "s-delete")
    #expect(db.loadSession(id: "s-delete") == nil)
    #expect(db.listSessions(workspacePath: workspacePath).isEmpty)
  }

  @Test("✅ Workspace 超過 50 筆 Session 時自動修剪最舊紀錄")
  func testAutoPruneOver50Sessions() throws {
    let (tempDir, dbURL) = createTempDatabase()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let db = SessionDatabase(databaseURL: dbURL)
    let workspacePath = tempDir.path

    for i in 1...55 {
      let record = SessionRecord(
        id: "sess-\(i)",
        workspacePath: workspacePath,
        title: "Session \(i)",
        model: "mock-local",
        reasoningTier: "standard",
        createdAt: Date(timeIntervalSince1970: Double(i * 10)),
        updatedAt: Date(timeIntervalSince1970: Double(i * 10)),
        cumulativeUsage: TokenUsage(),
        messageCount: 1
      )
      try db.saveSession(record, messages: [ChatMessage(role: .user, content: "Hello \(i)")])
    }

    let list = db.listSessions(workspacePath: workspacePath, limit: 100)
    #expect(list.count == 50)
    // 最新的應為 55，最舊被修剪掉的是 1..5
    #expect(list.first?.id == "sess-55")
    #expect(list.last?.id == "sess-6")
    #expect(db.loadSession(id: "sess-1") == nil)
  }
}
