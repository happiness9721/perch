import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("! 與 !! Bash 快捷指令與上下文攜帶測試 (BangCommandTests)")
struct BangCommandTests {

  private func createSession() throws -> (InteractiveSession, URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_bang_test_\(UUID().uuidString)")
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

  @Test("✅ ! 指令執行結果加入 pendingBashOutputs 並帶入下一輪對話 prompt")
  func testBangCommandCarriedIntoPrompt() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    #expect(session.pendingBashOutputs.isEmpty)

    session.addPendingBashOutput(
      command: "git status",
      output: "On branch master\nnothing to commit, working tree clean",
      exitCode: 0
    )

    #expect(session.pendingBashOutputs.count == 1)
    #expect(session.pendingBashOutputs[0].command == "git status")

    let prompt = session.buildPromptWithAttachments("請幫我分析專案狀態")

    #expect(
      prompt.contains(
        "Below are shell command executions and outputs from the user (included in conversation context):"
      ))
    #expect(prompt.contains("$ git status"))
    #expect(prompt.contains("On branch master"))
    #expect(prompt.contains("User Prompt:\n請幫我分析專案狀態"))
  }

  @Test("✅ 清除 pendingBashOutputs 後下一輪 prompt 恢復為原始提示")
  func testClearPendingBashOutputs() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    session.addPendingBashOutput(
      command: "echo test",
      output: "test",
      exitCode: 0
    )
    #expect(!session.pendingBashOutputs.isEmpty)

    session.clearPendingBashOutputs()
    #expect(session.pendingBashOutputs.isEmpty)

    let prompt = session.buildPromptWithAttachments("你好")
    #expect(prompt == "你好")
  }

  @Test("✅ 多次 ! 指令之結果依序累積於上下文")
  func testMultipleBangOutputsAccumulatedInOrder() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    session.addPendingBashOutput(
      command: "pwd",
      output: "/tmp/workspace",
      exitCode: 0
    )
    session.addPendingBashOutput(
      command: "ls -la",
      output: "total 0\n-rw-r--r-- 1 user staff 0 file.txt",
      exitCode: 0
    )

    let prompt = session.buildPromptWithAttachments("說明這兩個指令的結果")

    #expect(prompt.contains("$ pwd"))
    #expect(prompt.contains("/tmp/workspace"))
    #expect(prompt.contains("$ ls -la"))
    #expect(prompt.contains("file.txt"))

    // 確認順序：$ pwd 必須在 $ ls -la 之前
    if let rangePwd = prompt.range(of: "$ pwd"),
      let rangeLs = prompt.range(of: "$ ls -la")
    {
      #expect(rangePwd.lowerBound < rangeLs.lowerBound)
    } else {
      Issue.record("未找到 $ pwd 或 $ ls -la")
    }
  }

  @Test("✅ 當指令無輸出時顯示 (no output)")
  func testBangEmptyOutputHandled() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    session.addPendingBashOutput(
      command: "mkdir test_dir",
      output: "   \n",
      exitCode: 0
    )

    let prompt = session.buildPromptWithAttachments("目錄建好了嗎？")
    #expect(prompt.contains("$ mkdir test_dir"))
    #expect(prompt.contains("(no output)"))
  }

  @Test("✅ 附加檔案與 ! 指令結果同時存在時兩者皆納入 prompt")
  func testBangWithAttachedFiles() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let testFile = tempURL.appendingPathComponent("note.txt")
    try "hello attachment".write(to: testFile, atomically: true, encoding: .utf8)

    session.attachFile("note.txt")
    session.addPendingBashOutput(
      command: "cat note.txt",
      output: "hello attachment",
      exitCode: 0
    )

    let prompt = session.buildPromptWithAttachments("比對檔案與指令輸出")
    #expect(
      prompt.contains(
        "Below are shell command executions and outputs from the user (included in conversation context):"
      ))
    #expect(prompt.contains("$ cat note.txt"))
    #expect(
      prompt.contains(
        "Below are file contents attached by the user (refer to subsequent instructions):"
      ))
    #expect(prompt.contains("--- File: note.txt ---"))
    #expect(prompt.contains("hello attachment"))
    #expect(prompt.contains("User Prompt:\n比對檔案與指令輸出"))
  }

  @Test("✅ 透過 ! 與 !! 執行指令時不截斷輸出，帶入對話 prompt 時亦不截斷")
  func testBangCommandNeverTruncatedInConversation() throws {
    let (session, tempURL) = try createSession()
    defer { try? FileManager.default.removeItem(at: tempURL) }

    // 建立 30 行長輸出
    let longOutput = (1...30).map { "Output Line \($0)" }.joined(separator: "\n")
    session.addPendingBashOutput(
      command: "seq 1 30",
      output: longOutput,
      exitCode: 0
    )

    let promptDisplay = session.buildPromptWithAttachments("測試長輸出", forDisplay: true)
    #expect(promptDisplay.contains("Output Line 1"))
    #expect(promptDisplay.contains("Output Line 30"))
    #expect(!promptDisplay.contains("lines truncated"))

    let promptRaw = session.buildPromptWithAttachments("測試長輸出", forDisplay: false)
    #expect(promptRaw.contains("Output Line 1"))
    #expect(promptRaw.contains("Output Line 30"))
    #expect(!promptRaw.contains("lines truncated"))
  }
}
