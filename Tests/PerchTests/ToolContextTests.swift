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
}
