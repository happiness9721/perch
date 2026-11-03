import Testing
import Foundation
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
        
        return (workspaceURL.standardizedFileURL.resolvingSymlinksInPath(), outsideURL.standardizedFileURL.resolvingSymlinksInPath())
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
        FileManager.default.createFile(atPath: externalSecret.path, contents: "secret".data(using: .utf8))
        
        // 在 Workspace 內建立指向外部檔案的 Symlink
        let symlinkInWorkspace = env.workspaceURL.appendingPathComponent("leak_link.txt")
        try FileManager.default.createSymbolicLink(atPath: symlinkInWorkspace.path, withDestinationPath: externalSecret.path)
        
        let resolver = SafePathResolver(workspaceURL: env.workspaceURL)
        
        #expect(throws: SecurityError.self) {
            try resolver.resolve(path: "leak_link.txt")
        }
    }
}
