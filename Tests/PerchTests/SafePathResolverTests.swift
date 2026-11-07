import Foundation
import Testing

@testable import PerchCore

@Suite("SafePathResolver 安全路徑解析測試")
struct SafePathResolverTests {

  // 建立臨時獨立工作目錄與外部目錄
  private func createTestEnvironment() throws -> (workspaceURL: URL, outsideURL: URL) {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_tests_\(UUID().uuidString)")
    let workspaceURL = tempDir.appendingPathComponent("workspace")
    let outsideURL = tempDir.appendingPathComponent("outside")

    try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: true)

    return (
      workspaceURL.standardizedFileURL.resolvingSymlinksInPath(),
      outsideURL.standardizedFileURL.resolvingSymlinksInPath()
    )
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ 正確解析工作目錄內的相對路徑")
  func testResolveValidRelativePath() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    let subDir = env.workspaceURL.appendingPathComponent("Sources")
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
    let filePath = subDir.appendingPathComponent("main.swift")
    FileManager.default.createFile(atPath: filePath.path, contents: "// test".data(using: .utf8))

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)
    let resolvedURL = try resolver.resolve(path: "Sources/main.swift")

    #expect(resolvedURL.path == filePath.path)
  }

  @Test("❌ 阻擋向上穿越的相對路徑")
  func testBlockPathTraversal() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)

    #expect(throws: SecurityError.self) {
      try resolver.resolve(path: "../../.kube/config")
    }
  }

  @Test("❌ 阻擋絕對路徑跨目錄存取")
  func testBlockExternalAbsolutePath() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)

    #expect(throws: SecurityError.self) {
      try resolver.resolve(path: "/etc/passwd")
    }

    #expect(throws: SecurityError.self) {
      try resolver.resolve(path: env.outsideURL.path)
    }
  }

  @Test("❌ 阻擋透過 Symlink 指向外部目錄的檔案")
  func testBlockSymlinkEscape() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    // 在外部建立敏感檔案
    let externalSecret = env.outsideURL.appendingPathComponent("secret.txt")
    FileManager.default.createFile(
      atPath: externalSecret.path, contents: "secret".data(using: .utf8))

    // 在 Workspace 內建立指向外部檔案的 Symlink
    let symlinkInWorkspace = env.workspaceURL.appendingPathComponent("leak_link.txt")
    try FileManager.default.createSymbolicLink(
      atPath: symlinkInWorkspace.path, withDestinationPath: externalSecret.path)

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)

    #expect(throws: SecurityError.self) {
      try resolver.resolve(path: "leak_link.txt")
    }
  }

  @Test("❌ 阻擋透過指向外部目錄的 Symlink 加上多層不存在子目錄逃逸")
  func testBlockMultiLevelNonExistentSymlinkEscape() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    let symlinkDir = env.workspaceURL.appendingPathComponent("linkdir")
    try FileManager.default.createSymbolicLink(
      atPath: symlinkDir.path, withDestinationPath: env.outsideURL.path)

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)

    #expect(throws: SecurityError.self) {
      try resolver.resolve(path: "linkdir/deep/er/pwned.txt")
    }
  }

  @Test("❌ 阻擋寫入受保護路徑 (.git, .vscode, .envrc, .env)")
  func testBlockProtectedPathModification() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)

    let protectedWritePaths = [
      ".git/hooks/pre-commit",
      ".git/config",
      ".vscode/tasks.json",
      ".vscode/settings.json",
      ".envrc",
      ".github/workflows/ci.yml",
      ".agents/mcp.json",
      ".agents/skills/custom/SKILL.md",
      ".mcp.json",
      ".claude/settings.json",
      ".cursor/mcp.json",
      ".env",
      ".env.local",
      "sub/.git/hooks/post-checkout",
      "sub/.env.production",
      "sub/.mcp.json",
    ]

    for path in protectedWritePaths {
      #expect(throws: SecurityError.self, "Expected write to '\(path)' to be blocked") {
        try resolver.resolveForWrite(path: path)
      }
    }

    // 允許寫入一般檔案、專案規範 (AGENTS.md) 與 .env 範本
    let allowedWritePaths = [
      "src/main.swift",
      "AGENTS.md",
      ".env.example",
      ".env.sample",
      ".env.template",
    ]
    for path in allowedWritePaths {
      _ = try resolver.resolveForWrite(path: path)
    }
  }

  @Test("❌ 阻擋讀取機密環境檔 (.env) 與包含憑證之設定，但允許範本檔")
  func testBlockSensitiveFileRead() throws {
    let env = try createTestEnvironment()
    defer { cleanup(at: env.workspaceURL.deletingLastPathComponent()) }

    let resolver = SafePathResolver(workspaceURL: env.workspaceURL)

    let blockedReadPaths = [
      ".env",
      ".env.local",
      ".env.production",
      "config/.env",
      "id_rsa",
      "keys/server.pem",
    ]
    for path in blockedReadPaths {
      #expect(throws: SecurityError.self, "Expected read of '\(path)' to be blocked") {
        try resolver.resolveForRead(path: path)
      }
    }

    // .env.example 等範本檔應允許讀取
    let allowedReadPaths = [
      ".env.example",
      ".env.sample",
      ".env.template",
      ".env.dist",
      "README.md",
    ]
    for path in allowedReadPaths {
      _ = try resolver.resolveForRead(path: path)
    }
  }
}
