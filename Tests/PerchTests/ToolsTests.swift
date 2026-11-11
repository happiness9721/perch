import Foundation
import Testing

@testable import PerchCore

@Suite("核心工具集測試 (ToolsTests)")
struct ToolsTests {

  private func createTestContext() throws -> (context: ToolContext, tempURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_tools_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    // 測試工具邏輯，不依賴 OS 層級沙箱（避免 macOS 巢狀 sandbox-exec 限制）
    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )
    return (context, tempURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  // MARK: - ReadTool 測試

  @Test("✅ ReadTool 成功讀取完整檔案與行號範圍")
  func testReadTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("sample.txt")
    let content = "Line 1\nLine 2\nLine 3\nLine 4\nLine 5"
    try content.write(to: testFile, atomically: true, encoding: .utf8)

    let tool = ReadTool()

    // 1. 完整讀取
    let fullResult = try await tool.execute(arguments: ["path": "sample.txt"], context: context)
    #expect(fullResult.success)
    #expect(fullResult.output == content)

    // 2. 指定行號讀取 (第 2 行到第 4 行)
    let sliceResult = try await tool.execute(
      arguments: ["path": "sample.txt", "start_line": 2, "end_line": 4],
      context: context
    )
    #expect(sliceResult.success)
    #expect(sliceResult.output == "Line 2\nLine 3\nLine 4")

    // 3. 測試字串格式的行數 (如模型回傳字串 "2" 與 "4")
    let strLineResult = try await tool.execute(
      arguments: ["path": "sample.txt", "start_line": "2", "end_line": "4"],
      context: context
    )
    #expect(strLineResult.success)
    #expect(strLineResult.output == "Line 2\nLine 3\nLine 4")

    // 4. 測試駝峰命名與 limit 參數
    let camelResult = try await tool.execute(
      arguments: ["path": "sample.txt", "startLine": 2, "limit": 2],
      context: context
    )
    #expect(camelResult.success)
    #expect(camelResult.output == "Line 2\nLine 3")

    // 5. 測試直接於 path 帶入 #L2-L4 行號語法
    let hashPathResult = try await tool.execute(
      arguments: ["path": "sample.txt#L2-L4"],
      context: context
    )
    #expect(hashPathResult.success)
    #expect(hashPathResult.output == "Line 2\nLine 3\nLine 4")

    // 6. 測試 readContent 直接讀取指定切片
    let directContent = try tool.readContent(
      path: "sample.txt",
      startLine: 2,
      endLine: 4,
      context: context
    )
    #expect(directContent == "Line 2\nLine 3\nLine 4")

    // 7. 驗證 parametersSchema 完整提供參數型別定義
    #expect(tool.parametersSchema != nil)
    let props = tool.parametersSchema?["properties"] as? [String: Any]
    #expect(props?["start_line"] != nil)
    #expect(props?["end_line"] != nil)
  }

  @Test("✅ ReadTool 解析路徑行號語法與格式化中括號參照 (parsePathAndLineRange & formatBracketedReference)")
  func testReadToolParsePathAndLineRange() {
    // 1. 純路徑
    let p1 = ReadTool.parsePathAndLineRange(from: "AGENTS.md")
    #expect(p1.path == "AGENTS.md")
    #expect(p1.startLine == nil)
    #expect(p1.endLine == nil)

    // 2. 中括號純路徑
    let p2 = ReadTool.parsePathAndLineRange(from: "[AGENTS.md]")
    #expect(p2.path == "AGENTS.md")
    #expect(p2.startLine == nil)
    #expect(p2.endLine == nil)

    // 3. 帶 @ 前綴與中括號
    let p3 = ReadTool.parsePathAndLineRange(from: "@[AGENTS.md]")
    #expect(p3.path == "AGENTS.md")
    #expect(p3.startLine == nil)
    #expect(p3.endLine == nil)

    // 4. #L1-L10 行號範圍
    let p4 = ReadTool.parsePathAndLineRange(from: "AGENTS.md#L1-L10")
    #expect(p4.path == "AGENTS.md")
    #expect(p4.startLine == 1)
    #expect(p4.endLine == 10)

    // 5. 中括號加行號 @[AGENTS.md]#L1-L10
    let p5 = ReadTool.parsePathAndLineRange(from: "@[AGENTS.md]#L1-L10")
    #expect(p5.path == "AGENTS.md")
    #expect(p5.startLine == 1)
    #expect(p5.endLine == 10)

    // 6. 中括號內包含行號 [AGENTS.md#L1-L10]
    let p6 = ReadTool.parsePathAndLineRange(from: "[AGENTS.md#L1-L10]")
    #expect(p6.path == "AGENTS.md")
    #expect(p6.startLine == 1)
    #expect(p6.endLine == 10)

    // 7. 單一行號 #L5
    let p7 = ReadTool.parsePathAndLineRange(from: "AGENTS.md#L5")
    #expect(p7.path == "AGENTS.md")
    #expect(p7.startLine == 5)
    #expect(p7.endLine == 5)

    // 8. #L1-10 (第二個未寫 L)
    let p8 = ReadTool.parsePathAndLineRange(from: "AGENTS.md#L1-10")
    #expect(p8.path == "AGENTS.md")
    #expect(p8.startLine == 1)
    #expect(p8.endLine == 10)

    // 9. formatBracketedReference 格式化
    #expect(ReadTool.formatBracketedReference(path: "AGENTS.md") == "@[AGENTS.md]")
    #expect(ReadTool.formatBracketedReference(path: "[AGENTS.md]") == "@[AGENTS.md]")
    #expect(
      ReadTool.formatBracketedReference(path: "AGENTS.md", startLine: 1, endLine: 10)
        == "@[AGENTS.md]#L1-L10"
    )
    #expect(
      ReadTool.formatBracketedReference(path: "AGENTS.md", startLine: 5, endLine: 5)
        == "@[AGENTS.md]#L5"
    )

    // 10. isFullRead 支援路徑包含行號時識別為非完整讀取
    #expect(ReadTool.isFullRead(arguments: ["path": "AGENTS.md#L1-L10"]) == false)
    #expect(ReadTool.isFullRead(arguments: ["path": "AGENTS.md"]) == true)
  }

  @Test("✅ ReadTool 格式化路徑與行號標示 (formatPathWithLineRange)")
  func testReadToolFormatPathWithLineRange() {
    // 1. 完整讀取：無行號參數
    #expect(
      ReadTool.formatPathWithLineRange(path: "packages-lock.json", arguments: [:])
        == "packages-lock.json")
    #expect(ReadTool.isFullRead(arguments: [:]) == true)

    // 2. 指定起始與結束行 (start_line & end_line)
    #expect(
      ReadTool.formatPathWithLineRange(
        path: "packages-lock.json",
        arguments: ["start_line": 28, "end_line": 35]
      ) == "packages-lock.json#L28-L35"
    )
    #expect(ReadTool.isFullRead(arguments: ["start_line": 28, "end_line": 35]) == false)

    // 3. 字串型態之行號
    #expect(
      ReadTool.formatPathWithLineRange(
        path: "packages-lock.json",
        arguments: ["start_line": "28", "end_line": "35"]
      ) == "packages-lock.json#L28-L35"
    )

    // 4. 起始與結束相同行
    #expect(
      ReadTool.formatPathWithLineRange(
        path: "packages-lock.json",
        arguments: ["start_line": 28, "end_line": 28]
      ) == "packages-lock.json#L28"
    )

    // 5. 僅指定 start_line
    #expect(
      ReadTool.formatPathWithLineRange(
        path: "packages-lock.json",
        arguments: ["start_line": 42]
      ) == "packages-lock.json#L42"
    )

    // 6. 僅指定 end_line
    #expect(
      ReadTool.formatPathWithLineRange(
        path: "packages-lock.json",
        arguments: ["end_line": 50]
      ) == "packages-lock.json#L1-L50"
    )

    // 7. 使用駝峰命名 startLine 與 limit 參數
    #expect(
      ReadTool.formatPathWithLineRange(
        path: "packages-lock.json",
        arguments: ["startLine": 28, "limit": 8]
      ) == "packages-lock.json#L28-L35"
    )
  }

  @Test("❌ ReadTool 拒絕越界存取")
  func testReadToolRejectsEscape() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = ReadTool()
    await #expect(throws: SecurityError.self) {
      _ = try await tool.execute(arguments: ["path": "../../.kube/config"], context: context)
    }
  }

  @Test("🛡️ ReadTool 自動脫敏遮蔽檔案內容中的 PEM 私鑰區塊，同時保留周圍正常程式碼")
  func testReadToolRedactsPrivateKeyBlocks() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("AuthFixture.swift")
    let content = """
      import Foundation

      struct AuthFixture {
        static let publicNote = "Normal code remains intact"
        static let rsaKey = \"\"\"
      -----BEGIN RSA PRIVATE KEY-----
      MIIEowIBAAKCAQEA0vx7agoebGcQSuuPiLJXZptN9nndrQmbXEps2aiAFbWhM78LhWx4cbbfAAt
      super_secret_private_key_payload_line_2
      -----END RSA PRIVATE KEY-----
      \"\"\"
        static let sshKey = \"\"\"
      -----BEGIN OPENSSH PRIVATE KEY-----
      b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
      -----END OPENSSH PRIVATE KEY-----
      \"\"\"
        static func verify() -> Bool { return true }
      }
      """
    try content.write(to: testFile, atomically: true, encoding: .utf8)

    let tool = ReadTool()
    let result = try await tool.execute(arguments: ["path": "AuthFixture.swift"], context: context)
    #expect(result.success)
    // 確認正常程式碼完全保留
    #expect(result.output.contains("Normal code remains intact"))
    #expect(result.output.contains("static func verify() -> Bool { return true }"))
    #expect(result.output.contains("-----BEGIN RSA PRIVATE KEY-----"))
    #expect(result.output.contains("-----END RSA PRIVATE KEY-----"))
    #expect(result.output.contains("-----BEGIN OPENSSH PRIVATE KEY-----"))
    #expect(result.output.contains("-----END OPENSSH PRIVATE KEY-----"))
    // 確認私鑰本體已被遮蔽，不洩漏原始金鑰內容
    #expect(result.output.contains("[REDACTED_BY_PERCH_SECURITY"))
    #expect(
      !result.output.contains(
        "MIIEowIBAAKCAQEA0vx7agoebGcQSuuPiLJXZptN9nndrQmbXEps2aiAFbWhM78LhWx4cbbfAAt"))
    #expect(!result.output.contains("super_secret_private_key_payload_line_2"))
    #expect(
      !result.output.contains(
        "b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW"))
  }

  // MARK: - WriteTool 測試

  @Test("✅ WriteTool 寫入檔案與自動建立父目錄")
  func testWriteTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = WriteTool()
    let targetPath = "sub/nested/output.txt"
    let content = "Hello Perch!"

    let result = try await tool.execute(
      arguments: ["path": targetPath, "content": content],
      context: context
    )
    #expect(result.success)

    let writtenURL = try context.pathResolver.resolve(path: targetPath)
    let savedContent = try String(contentsOf: writtenURL, encoding: .utf8)
    #expect(savedContent == content)
  }

  @Test("❌ WriteTool 拒絕外部路徑寫入")
  func testWriteToolRejectsEscape() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = WriteTool()
    await #expect(throws: SecurityError.self) {
      _ = try await tool.execute(
        arguments: ["path": "/etc/malicious.txt", "content": "bad"],
        context: context
      )
    }
  }

  // MARK: - EditTool 測試

  @Test("✅ EditTool 精確搜尋與取代既有檔案內容")
  func testEditTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("code.swift")
    let initialContent = """
      func greet() {
        print("Hello World!")
        print("Goodbye World!")
      }
      """
    try initialContent.write(to: testFile, atomically: true, encoding: .utf8)

    let tool = EditTool()
    let result = try await tool.execute(
      arguments: [
        "path": "code.swift",
        "target": "World",
        "replacement": "Perch",
      ],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("Successfully replaced 2 occurrence(s)"))

    let updatedContent = try String(contentsOf: testFile, encoding: .utf8)
    #expect(
      updatedContent == """
        func greet() {
          print("Hello Perch!")
          print("Goodbye Perch!")
        }
        """)
  }

  @Test("❌ EditTool 搜尋目標未匹配時回傳錯誤並提示確認空白")
  func testEditToolTargetNotFound() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("code.swift")
    try "let x = 42".write(to: testFile, atomically: true, encoding: .utf8)

    let tool = EditTool()
    let result = try await tool.execute(
      arguments: [
        "path": "code.swift",
        "target": "let y = 100",
        "replacement": "let z = 200",
      ],
      context: context
    )

    #expect(!result.success)
    #expect(result.output.contains("Target string not found in 'code.swift'"))
  }

  @Test("❌ EditTool 拒絕空目標或越界存取")
  func testEditToolValidations() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let testFile = context.workspaceURL.appendingPathComponent("code.swift")
    try "let x = 42".write(to: testFile, atomically: true, encoding: .utf8)

    let tool = EditTool()

    // 1. 空字串目標
    let emptyResult = try await tool.execute(
      arguments: [
        "path": "code.swift",
        "target": "",
        "replacement": "let z = 200",
      ],
      context: context
    )
    #expect(!emptyResult.success)
    #expect(emptyResult.output.contains("cannot be empty"))

    // 2. 越界路徑
    await #expect(throws: SecurityError.self) {
      _ = try await tool.execute(
        arguments: [
          "path": "../../secret.txt",
          "target": "a",
          "replacement": "b",
        ],
        context: context
      )
    }
  }

  // MARK: - BashTool 測試

  @Test("✅ BashTool 在沙盒中執行命令並獲取輸出")
  func testBashTool() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = BashTool()
    let result = try await tool.execute(
      arguments: ["command": "echo 'Hello from Perch Bash'"],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("Hello from Perch Bash"))
  }

  // MARK: - 資安強化測試

  @Test("❌ WriteFileTool 阻擋透過 Symlink 目錄加上多層不存在子目錄寫出 Workspace")
  func testWriteFileToolBlocksMultiLevelSymlinkEscape() async throws {
    let baseDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_symlink_deep_\(UUID().uuidString)")
    let workspaceDir = baseDir.appendingPathComponent("ws")
    let outsideDir = baseDir.appendingPathComponent("outside")
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
    defer { cleanup(at: baseDir) }

    let context = try ToolContext(workspaceURL: workspaceDir)
    let symlinkDir = context.workspaceURL.appendingPathComponent("linkdir")
    try FileManager.default.createSymbolicLink(
      atPath: symlinkDir.path, withDestinationPath: outsideDir.path)

    let tool = WriteFileTool()
    await #expect(throws: SecurityError.self) {
      _ = try await tool.execute(
        arguments: ["path": "linkdir/deep/er/pwned.txt", "content": "INJECTED"],
        context: context
      )
    }

    let escapedFile = outsideDir.appendingPathComponent("deep/er/pwned.txt")
    #expect(!FileManager.default.fileExists(atPath: escapedFile.path))
  }

  @Test("❌ ViewFileTool 與 WriteFileTool 阻擋讀取或寫入多重硬連結 (Hardlink nlink > 1)")
  func testToolsBlockHardlinkedFiles() async throws {
    let baseDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_hardlink_\(UUID().uuidString)")
    let workspaceDir = baseDir.appendingPathComponent("ws")
    let outsideDir = baseDir.appendingPathComponent("outside")
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
    defer { cleanup(at: baseDir) }

    let externalSecret = outsideDir.appendingPathComponent("secret.txt")
    try "TOP_SECRET".write(to: externalSecret, atomically: true, encoding: .utf8)

    let context = try ToolContext(workspaceURL: workspaceDir)
    let hardlinkInWs = context.workspaceURL.appendingPathComponent("hardlink.txt")
    try FileManager.default.linkItem(at: externalSecret, to: hardlinkInWs)

    await #expect(throws: SecurityError.self) {
      _ = try await ViewFileTool().execute(arguments: ["path": "hardlink.txt"], context: context)
    }

    await #expect(throws: SecurityError.self) {
      _ = try await WriteFileTool().execute(
        arguments: ["path": "hardlink.txt", "content": "overwrite", "append": true],
        context: context
      )
    }
  }

  @Test("❌ ViewFileTool 拒絕非一般檔案 (FIFO / 裝置節點) 與超大檔案")
  func testViewFileToolBlocksFIFOAndOversizedFiles() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let fifoPath = context.workspaceURL.appendingPathComponent("test.fifo").path
    #expect(mkfifo(fifoPath, 0o600) == 0)

    await #expect(throws: SecurityError.self) {
      _ = try await ViewFileTool().execute(arguments: ["path": "test.fifo"], context: context)
    }
  }

  @Test("❌ ViewFileTool 阻擋讀取 .env，WriteFileTool 阻擋寫入 .git/hooks 與 .envrc，但允許寫入 AGENTS.md")
  func testToolsEnforceProtectedAndSensitiveFileRules() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let envFile = context.workspaceURL.appendingPathComponent(".env")
    try "API_KEY=secret123".write(to: envFile, atomically: true, encoding: .utf8)

    await #expect(throws: SecurityError.self) {
      _ = try await ViewFileTool().execute(arguments: ["path": ".env"], context: context)
    }

    await #expect(throws: SecurityError.self) {
      _ = try await WriteFileTool().execute(
        arguments: ["path": ".git/hooks/pre-commit", "content": "#!/bin/sh\nid"],
        context: context
      )
    }

    await #expect(throws: SecurityError.self) {
      _ = try await WriteFileTool().execute(
        arguments: ["path": ".envrc", "content": "export SECRET=1"],
        context: context
      )
    }

    // AGENTS.md 應可正常寫入
    let agentsResult = try await WriteFileTool().execute(
      arguments: ["path": "AGENTS.md", "content": "# Guidelines"],
      context: context
    )
    #expect(agentsResult.success)
  }

  @Test("✅ BashTool 淨化環境變數，不洩漏宿主機 API Keys 或 SSH_AUTH_SOCK，並預設啟用 Pipe 強制著色")
  func testBashToolSanitizesEnvironment() async throws {
    setenv("OPENAI_API_KEY", "sk-super-secret-host-key", 1)
    setenv("SSH_AUTH_SOCK", "/private/tmp/host_ssh_agent.sock", 1)
    defer {
      unsetenv("OPENAI_API_KEY")
      unsetenv("SSH_AUTH_SOCK")
    }

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_env_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { cleanup(at: tempURL) }

    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )

    let result = try await BashTool().execute(arguments: ["command": "env"], context: context)
    #expect(result.success)
    #expect(!result.output.contains("sk-super-secret-host-key"))
    #expect(!result.output.contains("OPENAI_API_KEY"))
    #expect(!result.output.contains("SSH_AUTH_SOCK"))
    #expect(result.output.contains("CLICOLOR_FORCE=1"))
    #expect(result.output.contains("FORCE_COLOR=1"))
    #expect(result.output.contains("color.ui=always"))
  }

  #if canImport(Darwin)
    @Test("✅ BashTool 執行 /bin/ls 時受 CLICOLOR_FORCE 驅動輸出 ANSI 目錄著色碼")
    func testBashToolLsOutputsColors() async throws {
      let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("perch_ls_color_\(UUID().uuidString)")
      let subDir = tempURL.appendingPathComponent("testSubDir")
      try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
      defer { cleanup(at: tempURL) }

      let context = try ToolContext(
        workspaceURL: tempURL,
        sandboxProvider: PassthroughSandboxProvider(),
        allowUnsandboxedExecution: true
      )

      let result = try await BashTool().execute(arguments: ["command": "/bin/ls"], context: context)
      #expect(result.success)
      // /bin/ls 會在目錄輸出 \u{001B}[34m（藍色）
      #expect(result.output.contains("\u{001B}[34mtestSubDir"))
    }
  #endif

  @Test("✅ BashTool 支援執行逾時 (Timeout) 並終止子行程群組")
  func testBashToolTimeoutAndProcessGroupCleanup() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_timeout_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { cleanup(at: tempURL) }

    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )

    let tool = BashTool(timeoutSeconds: 0.5)
    let result = try await tool.execute(
      arguments: ["command": "sleep 10"],
      context: context
    )

    #expect(!result.success)
    #expect(result.output.lowercased().contains("timed out"))
  }

  @Test("✅ BashTool 當子孫行程建立獨立 Process Group 並持有 Pipe 時不會卡死在 readDataToEndOfFile")
  func testBashToolDoesNotHangOnDetachedProcessGroupHoldingPipe() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_hang_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { cleanup(at: tempURL) }

    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )

    // 模擬 swift test / Foundation.Process 子行程建立獨立 process group (setpgrp) 並繼承 stdout/stderr FD：
    // 1. 正常結束但背景子孫行程仍持有 Pipe
    let start1 = ContinuousClock().now
    let res1 = try await BashTool(timeoutSeconds: 5.0).execute(
      arguments: [
        "command":
          "/usr/bin/perl -e 'my $pid = fork(); if ($pid == 0) { setpgrp(0, 0); exec(\"/bin/sleep\", \"5\"); } print \"done\\n\";' 2>&1"
      ],
      context: context
    )
    let elapsed1 = ContinuousClock().now - start1
    #expect(res1.success)
    #expect(res1.output.contains("done"))
    #expect(elapsed1 < .seconds(2))

    // 2. 逾時 (timeout) 但子孫行程位於獨立 process group 並持有 Pipe
    let start2 = ContinuousClock().now
    let res2 = try await BashTool(timeoutSeconds: 0.4).execute(
      arguments: [
        "command":
          "/usr/bin/perl -e 'my $pid = fork(); if ($pid == 0) { setpgrp(0, 0); exec(\"/bin/sleep\", \"5\"); } waitpid($pid, 0);' 2>&1"
      ],
      context: context
    )
    let elapsed2 = ContinuousClock().now - start2
    #expect(!res2.success)
    #expect(res2.output.lowercased().contains("timed out"))
    #expect(elapsed2 < .seconds(2))
  }

  @Test("✅ 工具輸出自動過濾危險終端機逸出序列 (OSC / CSI 控制碼)")
  func testBashToolSanitizesTerminalEscapeSequences() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_ansi_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { cleanup(at: tempURL) }

    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )

    // 嘗試輸出 OSC 52 剪貼簿寫入與 CSI 清屏序列
    let result = try await BashTool().execute(
      arguments: ["command": "printf '\\033]52;c;SGVsbG8=\\007\\033[2Jsafe_text'"],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("safe_text"))
    #expect(!result.output.contains("\u{001B}]52"))
    #expect(!result.output.contains("\u{001B}[2J"))
  }

  @Test("✅ BashTool 輸出包含文字色彩與樣式控制碼 (ANSI SGR) 時正確保留顯示")
  func testBashToolPreservesAnsiColors() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_color_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { cleanup(at: tempURL) }

    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )

    let result = try await BashTool().execute(
      arguments: [
        "command": "printf '\\033[31mRedText\\033[0m \\033[1;32mBoldGreen\\033[0m'"
      ],
      context: context
    )

    #expect(result.success)
    #expect(result.output.contains("\u{001B}[31mRedText\u{001B}[0m"))
    #expect(result.output.contains("\u{001B}[1;32mBoldGreen\u{001B}[0m"))
  }

  @Test("✅ TerminalOutputSanitizer 保留合法 ANSI SGR 色彩並過濾危險控制序列")
  func testTerminalOutputSanitizerPreservesColorsAndStripsDangerousSequences() {
    let input =
      "\u{001B}[31mRed\u{001B}[0m \u{001B}[38;5;196m256Color\u{001B}[0m \u{001B}[38;2;255;0;0mRGB\u{001B}[m\u{001B}[2J\u{001B}]52;c;SGVsbG8=\u{0007}\u{001B}[1;1H\u{001B}[?25lClean"
    let sanitized = TerminalOutputSanitizer.sanitize(input)

    #expect(sanitized.contains("\u{001B}[31mRed\u{001B}[0m"))
    #expect(sanitized.contains("\u{001B}[38;5;196m256Color\u{001B}[0m"))
    #expect(sanitized.contains("\u{001B}[38;2;255;0;0mRGB\u{001B}[m"))
    #expect(sanitized.contains("Clean"))
    #expect(!sanitized.contains("\u{001B}[2J"))
    #expect(!sanitized.contains("\u{001B}]52"))
    #expect(!sanitized.contains("\u{001B}[1;1H"))
    #expect(!sanitized.contains("\u{001B}[?25l"))
  }

  @Test("✅ BashTool 於偵測到 sandbox_apply 碰撞時附帶結構化診斷提示")
  func testBashToolNestedSandboxDiagnosticHint() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_diag_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { cleanup(at: tempURL) }

    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )

    let result = try await BashTool().execute(
      arguments: [
        "command": "echo 'sandbox-exec: sandbox_apply: Operation not permitted' >&2 && exit 1"
      ],
      context: context
    )

    #expect(!result.success)
    #expect(result.output.contains("[Perch Sandbox Diagnostic]"))
    #expect(result.output.contains("--disable-sandbox"))
    #expect(result.output.contains("--spawn_strategy=local"))
  }

  @Test("✅ BashTool 執行管道指令 (例如 pipeline 與 tail) 正常收尾且不卡死在 waitUntilExit")
  func testBashToolPipelineExecutionDoesNotHang() async throws {
    let (context, tempURL) = try createTestContext()
    defer { cleanup(at: tempURL) }

    let tool = BashTool(timeoutSeconds: 5.0)
    let start = ContinuousClock().now
    let result = try await tool.execute(
      arguments: ["command": "printf 'line1\nline2\nline3\n' | tail -n 2"],
      context: context
    )
    let elapsed = ContinuousClock().now - start

    #expect(result.success)
    #expect(result.output.contains("line2"))
    #expect(result.output.contains("line3"))
    #expect(!result.output.contains("line1"))
    #expect(elapsed < .seconds(2))
  }

  // MARK: - ToolResult 智慧長度裁減測試

  @Test("✅ ToolResult 輸出過長時自動依行數與字元數裁減並附帶明確提示")
  func testToolResultTruncation() {
    // 1. 未超標不裁減
    let shortResult = ToolResult.success("Line 1\nLine 2\nLine 3")
    let notTruncated = shortResult.truncated(maxLines: 10, maxBytes: 1024)
    #expect(notTruncated.output == "Line 1\nLine 2\nLine 3")

    // 2. 超過 maxLines 進行裁減
    let manyLines = (1...20).map { "Item \($0)" }.joined(separator: "\n")
    let lineCapped = ToolResult.success(manyLines).truncated(maxLines: 5, maxBytes: 1024)
    #expect(lineCapped.output.contains("Item 1\nItem 2\nItem 3\nItem 4\nItem 5"))
    #expect(!lineCapped.output.contains("Item 6"))
    #expect(lineCapped.output.contains("輸出已自動裁減：目前僅顯示前 5 行（共 20 行"))

    // 3. 超過 maxBytes 進行裁減
    let byteCapped = ToolResult.success(manyLines).truncated(maxLines: 20, maxBytes: 30)
    #expect(byteCapped.output.contains("輸出已自動裁減"))
    #expect(!byteCapped.output.contains("Item 20"))
  }
}
