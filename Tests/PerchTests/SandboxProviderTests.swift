import Foundation
@testable import PerchCore
import Testing

@Suite("SandboxProvider 沙箱提供者測試")
struct SandboxProviderTests {

  private func createTempWorkspace() throws -> URL {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_sbx_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    return tempDir.standardizedFileURL.resolvingSymlinksInPath()
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  #if os(macOS)
    @Test("✅ macOS Seatbelt 成功包裝並在沙盒內限制寫入權限")
    func testMacOSSeatbeltSandboxExecution() throws {
      let workspace = try createTempWorkspace()
      defer { cleanup(at: workspace) }

      let provider = MacOSSeatbeltSandboxProvider()
      #expect(provider.isAvailable)

      // 測試寫入內部允許、寫入外部遭拒
      let insideFile = workspace.appendingPathComponent("allowed.txt").path
      let outsideFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("outside_\(UUID().uuidString).txt").path
      defer { try? FileManager.default.removeItem(atPath: outsideFile) }

      let command = "echo 'inside' > \(insideFile) && echo 'outside' > \(outsideFile)"
      let sandboxed = try provider.wrapCommand(command, workspaceURL: workspace)

      #expect(sandboxed.executableURL.path == "/usr/bin/sandbox-exec")
      #expect(sandboxed.arguments.contains("-p"))

      // 若處於巢狀沙箱環境（macOS 核心禁止 nested sandbox_apply），sandbox-exec 本身會失敗。
      // 此時僅驗證 Profile 生成正確，跳過實際執行（見 AGENTS.md Nested Sandbox Notice）。
      let testProcess = Process()
      testProcess.executableURL = sandboxed.executableURL
      testProcess.arguments = sandboxed.arguments
      testProcess.currentDirectoryURL = workspace
      let errPipe = Pipe()
      testProcess.standardError = errPipe
      try testProcess.run()
      testProcess.waitUntilExit()

      let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
      let errStr = String(data: errData, encoding: .utf8) ?? ""

      if errStr.contains("sandbox_apply") || testProcess.terminationStatus == 71 {
        // 巢狀沙箱限制：macOS 核心禁止 nested sandbox_apply。
        // 無法在 swift test 環境中實際執行 sandbox-exec，僅驗證 Profile 生成即可
        // (見 AGENTS.md Nested Sandbox Notice)。測試視為通過，不記錄失敗。
        return
      }

      #expect(testProcess.terminationStatus != 0)
      #expect(FileManager.default.fileExists(atPath: insideFile))
      #expect(!FileManager.default.fileExists(atPath: outsideFile))
    }

    @Test("✅ macOS Seatbelt 支援執行 swift 指令與編譯器運作")
    func testMacOSSeatbeltAllowsSwiftExecution() throws {
      let workspace = try createTempWorkspace()
      defer { cleanup(at: workspace) }

      let provider = MacOSSeatbeltSandboxProvider()
      let sandboxed = try provider.wrapCommand("swift --version", workspaceURL: workspace)

      // 驗證 wrapCommand 生成正確的 sandbox-exec 指令結構
      #expect(sandboxed.executableURL.path == "/usr/bin/sandbox-exec")
      #expect(sandboxed.arguments.contains("-p"))
      #expect(sandboxed.arguments.contains("/bin/sh"))
      #expect(sandboxed.arguments.contains("-c"))

      // 若處於巢狀沙箱環境（macOS 核心禁止 nested sandbox_apply），sandbox-exec 本身會失敗。
      // 此時僅驗證 Profile 生成正確，跳過實際執行（見 AGENTS.md Nested Sandbox Notice）。
      let process = Process()
      process.executableURL = sandboxed.executableURL
      process.arguments = sandboxed.arguments
      process.currentDirectoryURL = workspace
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      try process.run()
      process.waitUntilExit()

      let errData = pipe.fileHandleForReading.readDataToEndOfFile()
      let errStr = String(data: errData, encoding: .utf8) ?? ""

      if errStr.contains("sandbox_apply") || process.terminationStatus == 71 {
        return
      }

      #expect(process.terminationStatus == 0)
    }

    @Test("❌ macOS Seatbelt 阻擋存取使用者家目錄外的敏感檔案 (如 ~/.bashrc)")
    func testMacOSSeatbeltDeniesReadingHomeFiles() throws {
      let workspace = try createTempWorkspace()
      defer { cleanup(at: workspace) }

      let provider = MacOSSeatbeltSandboxProvider()
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      let testSensitive = "\(home)/.bashrc"

      let command = "cat \(testSensitive)"
      let sandboxed = try provider.wrapCommand(command, workspaceURL: workspace)

      let process = Process()
      process.executableURL = sandboxed.executableURL
      process.arguments = sandboxed.arguments
      process.currentDirectoryURL = workspace
      let pipe = Pipe()
      process.standardError = pipe
      try process.run()
      process.waitUntilExit()

      let errData = pipe.fileHandleForReading.readDataToEndOfFile()
      let errStr = String(data: errData, encoding: .utf8) ?? ""

      #expect(process.terminationStatus != 0)
      if FileManager.default.fileExists(atPath: testSensitive) {
        #expect(errStr.contains("Operation not permitted"))
      }
    }

    @Test("❌ macOS Seatbelt 阻擋列出使用者家目錄 (ls ~)")
    func testMacOSSeatbeltDeniesListingHomeDirectory() throws {
      let workspace = try createTempWorkspace()
      defer { cleanup(at: workspace) }

      let provider = MacOSSeatbeltSandboxProvider()
      let home = FileManager.default.homeDirectoryForCurrentUser.path

      let command = "ls \(home)"
      let sandboxed = try provider.wrapCommand(command, workspaceURL: workspace)

      let process = Process()
      process.executableURL = sandboxed.executableURL
      process.arguments = sandboxed.arguments
      process.currentDirectoryURL = workspace
      let pipe = Pipe()
      process.standardError = pipe
      try process.run()
      process.waitUntilExit()

      let errData = pipe.fileHandleForReading.readDataToEndOfFile()
      let errStr = String(data: errData, encoding: .utf8) ?? ""

      #expect(process.terminationStatus != 0)
      #expect(errStr.contains("Operation not permitted"))
    }

    @Test("✅ macOS Seatbelt Profile 採用嚴格加強規則 (阻擋網路、機密 IPC、保護區寫入與外部臨時目錄)")
    func testMacOSSeatbeltHardenedProfileRules() throws {
      let workspace = try createTempWorkspace()
      defer { cleanup(at: workspace) }

      let provider = MacOSSeatbeltSandboxProvider()
      let sandboxed = try provider.wrapCommand("echo ok", workspaceURL: workspace)

      guard let pIndex = sandboxed.arguments.firstIndex(of: "-p"),
        pIndex + 1 < sandboxed.arguments.count
      else {
        Issue.record("Missing -p profile argument")
        return
      }
      let profile = sandboxed.arguments[pIndex + 1]

      // 阻擋網路外洩與連線
      #expect(profile.contains("(deny network*)"))

      // 阻擋危險 Mach 服務 (launchd, securityd/Keychain, pasteboard, AppleEvents, cfprefsd)
      #expect(profile.contains("com.apple.SecurityServer"))
      #expect(profile.contains("com.apple.securityd"))
      #expect(profile.contains("com.apple.pasteboard.1"))
      #expect(profile.contains("com.apple.coreservices.launchservicesd"))
      #expect(profile.contains("com.apple.coreservices.appleevents"))
      #expect(profile.contains("com.apple.cfprefsd.daemon"))
      #expect(profile.contains("com.apple.cfprefsd.agent"))

      // 阻擋讀取其他行程資訊
      #expect(profile.contains("(deny process-info*"))

      // 不得開放整個 /var/folders 或 /tmp 寫入，也不得開放 ~/Library/Caches 讀取
      #expect(!profile.contains("(allow file-write* (subpath \"/var/folders\"))"))
      #expect(!profile.contains("(allow file-write* (subpath \"/private/var/folders\"))"))
      #expect(!profile.contains("(allow file-write* (subpath \"/tmp\"))"))
      #expect(!profile.contains("(allow file-write* (subpath \"/private/tmp\"))"))
      #expect(!profile.contains("Library/Caches"))
      #expect(!profile.contains("(allow file-write* (literal \"/dev/tty\"))"))

      // 保護 Workspace 內的 .git, .vscode, .envrc, .env
      #expect(profile.contains(".git"))
      #expect(profile.contains(".envrc"))
      #expect(profile.contains(".env"))
    }

    @Test(
      "🛡️ macOS Seatbelt 實測攔截：阻擋讀取 Workspace 內 .env、阻擋寫入 .git/hooks 與 .envrc、阻擋寫入 /tmp、允許寫入 AGENTS.md",
      .disabled(
        if: ProcessInfo.processInfo.environment["CI"] == "true"
          || ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
        "CI runners do not provide macOS Seatbelt sandbox access")
    )
    func testMacOSSeatbeltBlocksEnvReadAndProtectedWritesAndTmpWrite() throws {
      let workspace = try createTempWorkspace()
      defer { cleanup(at: workspace) }

      let envFile = workspace.appendingPathComponent(".env")
      let envExample = workspace.appendingPathComponent(".env.example")
      try "SECRET=123".write(to: envFile, atomically: true, encoding: .utf8)
      try "SECRET=example".write(to: envExample, atomically: true, encoding: .utf8)

      let provider = MacOSSeatbeltSandboxProvider()

      func runInSeatbelt(_ cmd: String) throws -> (status: Int32, err: String) {
        let sbx = try provider.wrapCommand(cmd, workspaceURL: workspace)
        let p = Process()
        p.executableURL = sbx.executableURL
        p.arguments = sbx.arguments
        p.currentDirectoryURL = workspace
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        try p.run()
        p.waitUntilExit()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errStr = String(data: errData, encoding: .utf8) ?? ""
        return (p.terminationStatus, errStr)
      }

      // 若處於巢狀沙箱環境，sandbox-exec 會因 sandbox_apply 失敗而退出碼 71，
      // 此時所有依賴實際執行 sandbox-exec 的斷言皆無法判定，視為環境限制而非 Profile 問題。
      let probe = try runInSeatbelt("echo probe")
      if probe.err.contains("sandbox_apply") || probe.status == 71 {
        return
      }

      // 1. 讀取 .env 應遭阻擋，但 .env.example 應放行
      #expect(try runInSeatbelt("cat .env").status != 0)
      #expect(try runInSeatbelt("cat .env.example").status == 0)

      // 2. 寫入 .git/hooks, .git/config 或 .envrc 應遭阻擋，但 AGENTS.md 應允許寫入
      #expect(
        try runInSeatbelt("mkdir -p .git/hooks && echo x > .git/hooks/pre-commit").status != 0)
      #expect(try runInSeatbelt("echo hacked > .git/config").status != 0)
      #expect(try runInSeatbelt("echo hacked > .envrc").status != 0)
      #expect(try runInSeatbelt("echo 'updated guidelines' > AGENTS.md").status == 0)

      // 3. Git 正常操作（如建立 .git/index.lock 與寫入索引）應被允許
      #expect(try runInSeatbelt("touch .git/index.lock && rm -f .git/index.lock").status == 0)

      // 4. 寫入外部 /tmp 應遭阻擋
      let tmpProbe = "/tmp/perch_sbx_probe_\(UUID().uuidString)"
      defer { try? FileManager.default.removeItem(atPath: tmpProbe) }
      #expect(try runInSeatbelt("echo x > \(tmpProbe)").status != 0)
      #expect(!FileManager.default.fileExists(atPath: tmpProbe))

      // 5. 允許讀取全域 .gitconfig (若存在) 以辨認使用者 Git 身分
      let homeGitConfig =
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gitconfig")
      if FileManager.default.fileExists(atPath: homeGitConfig.path) {
        #expect(
          try runInSeatbelt("GIT_CONFIG_GLOBAL=\(homeGitConfig.path) git config user.name").status
            == 0)
      }
    }

    @Test("❌ macOS Seatbelt 正確跳脫包含引號或反斜線的路徑，防止 SBPL 注入")
    func testMacOSSeatbeltEscapesSBPLSpecialCharacters() throws {
      let base = try createTempWorkspace()
      defer { cleanup(at: base) }

      let trickyDir = base.appendingPathComponent("ws\"inject)(allow default)")
      try FileManager.default.createDirectory(at: trickyDir, withIntermediateDirectories: true)

      let provider = MacOSSeatbeltSandboxProvider()
      let sandboxed = try provider.wrapCommand("echo hi", workspaceURL: trickyDir)
      let profile = sandboxed.arguments[sandboxed.arguments.firstIndex(of: "-p")! + 1]

      // 確認引號已被跳脫為 \"，不會形成未預期的頂層 S-expression
      #expect(profile.contains("ws\\\"inject)(allow default)"))
    }
  #endif

  @Test(
    "✅ Linux Bubblewrap 啟用完整 Namespace 隔離 (--unshare-all, --new-session, --cap-drop ALL, --clearenv)"
  )
  func testLinuxBubblewrapCommandWrapping() throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let provider = LinuxBubblewrapSandboxProvider()
    let sandboxed = try provider.wrapCommand("ls -la", workspaceURL: workspace)

    #expect(sandboxed.arguments.contains("--ro-bind"))
    #expect(sandboxed.arguments.contains("--tmpfs"))
    #expect(sandboxed.arguments.contains("/home"))
    #expect(sandboxed.arguments.contains("--bind"))
    #expect(sandboxed.arguments.contains(workspace.path))
    #expect(sandboxed.arguments.contains("--unshare-all"))
    #expect(sandboxed.arguments.contains("--new-session"))
    #expect(sandboxed.arguments.contains("--cap-drop"))
    #expect(sandboxed.arguments.contains("ALL"))
    #expect(sandboxed.arguments.contains("--clearenv"))
  }

  @Test("❌ PassthroughSandboxProvider 預設標記為非安全沙盒，未授權時拒絕在 BashTool 執行")
  func testPassthroughSandboxRequiresExplicitOptIn() async throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let provider = PassthroughSandboxProvider()
    #expect(!provider.isEnforced)

    let context = try ToolContext(
      workspaceURL: workspace,
      sandboxProvider: provider,
      allowUnsandboxedExecution: false
    )
    await #expect(throws: SecurityError.self) {
      _ = try await BashTool().execute(arguments: ["command": "echo should_fail"], context: context)
    }
  }

  @Test("✅ 當 useSandboxedBash 為 false 時，BashTool 允許無沙盒執行指令")
  func testBashToolAllowsUnsandboxedWhenSettingDisabled() async throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let context = try ToolContext(
      workspaceURL: workspace,
      allowUnsandboxedExecution: false,
      useSandboxedBash: false
    )
    let result = try await BashTool().execute(
      arguments: ["command": "echo test_unsandboxed_ok"],
      context: context
    )
    #expect(result.success)
    #expect(result.output.contains("test_unsandboxed_ok"))
  }

  @Test("✅ Passthrough 沙盒在明確授權時可生成指令")
  func testPassthroughSandbox() throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let provider = PassthroughSandboxProvider()
    let sandboxed = try provider.wrapCommand("echo 123", workspaceURL: workspace)

    #expect(sandboxed.arguments.contains("echo 123"))
  }

  @Test("✅ 工廠方法能依據當前平台回傳可用沙盒")
  func testFactoryCreatesAvailableSandbox() {
    let provider = SandboxProviderFactory.createDefault()
    #expect(provider.isAvailable)
  }
}
