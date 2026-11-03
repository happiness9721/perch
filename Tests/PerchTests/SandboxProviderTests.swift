import Foundation
import Testing

@testable import PerchCore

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

      // 執行該進程，預期寫入外部檔案會被 OS 沙盒拒絕（非 0 退出）
      let process = Process()
      process.executableURL = sandboxed.executableURL
      process.arguments = sandboxed.arguments
      process.currentDirectoryURL = workspace
      let pipe = Pipe()
      process.standardError = pipe
      try process.run()
      process.waitUntilExit()

      #expect(process.terminationStatus != 0)
      #expect(FileManager.default.fileExists(atPath: insideFile))
      #expect(!FileManager.default.fileExists(atPath: outsideFile))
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
  #endif

  @Test("✅ Linux Bubblewrap 結構生成測試")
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
  }

  @Test("✅ Passthrough 沙盒直接呼叫 Shell")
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
