import Foundation
import Testing

@testable import PerchCore

@Suite("ToolContext 測試")
struct ToolContextTests {

  @Test("❌ 阻擋將根目錄設為 Workspace")
  func testBlockRootDirectoryAsWorkspace() {
    let rootURL = URL(fileURLWithPath: "/")
    #expect(throws: SecurityError.self) {
      try ToolContext(workspaceURL: rootURL)
    }
  }

  @Test("❌ 阻擋將使用者家目錄設為 Workspace")
  func testBlockHomeDirectoryAsWorkspace() {
    let homeURL = FileManager.default.homeDirectoryForCurrentUser
    #expect(throws: SecurityError.self) {
      try ToolContext(workspaceURL: homeURL)
    }
  }

  @Test("✅ 合法子目錄正常初始化 ToolContext")
  func testValidWorkspaceDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_ctx_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let context = try ToolContext(workspaceURL: tempDir)
    #expect(context.workspaceURL.path == tempDir.standardizedFileURL.resolvingSymlinksInPath().path)
  }

  @Test(
    "❌ M1: 阻擋將 $HOME 之祖先目錄 (/Users, /home) 或敏感子目錄 (~/.ssh, ~/Library) 與共享系統目錄 (/tmp, /Volumes) 設為 Workspace"
  )
  func testBlockDangerousAncestorsAndSensitiveSubtrees() {
    let home = FileManager.default.homeDirectoryForCurrentUser
      .standardizedFileURL.resolvingSymlinksInPath()

    let dangerousPaths: [URL] = [
      home.deletingLastPathComponent(),  // /Users or /home
      URL(fileURLWithPath: "/Users"),
      URL(fileURLWithPath: "/Volumes"),
      URL(fileURLWithPath: "/Library"),
      URL(fileURLWithPath: "/Applications"),
      URL(fileURLWithPath: "/opt"),
      URL(fileURLWithPath: "/tmp"),
      URL(fileURLWithPath: "/private/tmp"),
      URL(fileURLWithPath: "/var/tmp"),
      home.appendingPathComponent(".ssh"),
      home.appendingPathComponent(".aws"),
      home.appendingPathComponent(".gnupg"),
      home.appendingPathComponent(".kube"),
      home.appendingPathComponent(".config"),
      home.appendingPathComponent("Library"),
      home.appendingPathComponent("Library/LaunchAgents"),
    ]

    for url in dangerousPaths {
      #expect(
        throws: SecurityError.self,
        "Expected '\(url.path)' to be rejected as dangerous workspace root"
      ) {
        _ = try ToolContext(workspaceURL: url)
      }
    }
  }

  @Test("✅ useSandboxedBash 為 false 時預設使用 PassthroughSandboxProvider")
  func testToolContextUseSandboxedBashConfig() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_ctx_sandbox_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let defaultContext = try ToolContext(workspaceURL: tempDir)
    #expect(defaultContext.useSandboxedBash == true)

    let noSandboxContext = try ToolContext(
      workspaceURL: tempDir,
      useSandboxedBash: false
    )
    #expect(noSandboxContext.useSandboxedBash == false)
    #expect(noSandboxContext.sandboxProvider is PassthroughSandboxProvider)
  }
}
