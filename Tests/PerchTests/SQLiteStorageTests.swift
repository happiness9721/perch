import Foundation
import PerchCore
import Testing

#if os(Linux)
  import CSQLite3
#else
  import SQLite3
#endif

@Suite("SQLiteStorage 基礎存儲與連線管理測試")
struct SQLiteStorageTests {

  private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch-sqlite-storage-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  @Test("✅ withDatabase 自動建立不存在的父層目錄並持久化資料")
  func testWithDatabaseCreatesParentDirectoriesAndPersistsData() throws {
    let tempDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let dbURL = tempDir.appendingPathComponent("nested/sub/test.sqlite")
    let storage = SQLiteStorage(databaseURL: dbURL)

    let created: Bool? = storage.withDatabase { db in
      let sql = "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT);"
      return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }
    #expect(created == true)
    #expect(FileManager.default.fileExists(atPath: dbURL.path))

    let inserted: Bool? = storage.withDatabase { db in
      let sql = "INSERT INTO items (name) VALUES ('alpha');"
      return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }
    #expect(inserted == true)

    let count: Int? = storage.withDatabase { db in
      var stmt: OpaquePointer?
      defer { sqlite3_finalize(stmt) }
      guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM items;", -1, &stmt, nil) == SQLITE_OK
      else {
        return -1
      }
      if sqlite3_step(stmt) == SQLITE_ROW {
        return Int(sqlite3_column_int(stmt, 0))
      }
      return -1
    }
    #expect(count == 1)
  }

  @Test("✅ 開啟指向已存在目錄的路徑時安全回傳 nil 不崩潰")
  func testWithDatabaseReturnsNilWhenTargetIsDirectory() throws {
    let tempDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let storage = SQLiteStorage(databaseURL: tempDir)
    let result: Int? = storage.withDatabase { _ in
      return 42
    }
    #expect(result == nil)
  }

  @Test("✅ normalizeWorkspacePath 能標準化相對路徑與 .. 符號")
  func testNormalizeWorkspacePath() throws {
    let tempDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let subDir = tempDir.appendingPathComponent("workspace")
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

    let unnormalized = subDir.path + "/./nested/.."
    let normalized = SQLiteStorage.normalizeWorkspacePath(unnormalized)
    let expected = subDir.standardizedFileURL.resolvingSymlinksInPath().path
    #expect(normalized == expected)
  }

  @Test(
    "✅ encodeWorkspaceDirectoryName、workspaceSessionDirectory 與 workspaceTracingDirectory 依家目錄隔離路徑")
  func testWorkspaceSessionAndTracingDirectories() throws {
    let tempDir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fakeHome = tempDir.appendingPathComponent("home")
    let workspace = fakeHome.appendingPathComponent("Documents/happiness9721/perch")
    try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

    let encoded = SQLiteStorage.encodeWorkspaceDirectoryName(
      workspacePath: workspace.path,
      homeURL: fakeHome
    )
    #expect(encoded == "-Documents-happiness9721-perch")

    let sessionDir = SQLiteStorage.workspaceSessionDirectory(
      for: workspace,
      homeURL: fakeHome
    )
    let expectedSessionDir = fakeHome.appendingPathComponent(
      ".perch/agent/sessions/-Documents-happiness9721-perch")
    #expect(sessionDir.standardizedFileURL.path == expectedSessionDir.standardizedFileURL.path)

    let tracingDir = SQLiteStorage.workspaceTracingDirectory(
      for: workspace,
      homeURL: fakeHome
    )
    let expectedTracingDir = expectedSessionDir.appendingPathComponent("tracing")
    #expect(tracingDir.standardizedFileURL.path == expectedTracingDir.standardizedFileURL.path)

    let latestLogURL = tracingDir.appendingPathComponent("latest.jsonl")
    let display = SQLiteStorage.displayPathWithTilde(latestLogURL, homeURL: fakeHome)
    #expect(
      display == "~/.perch/agent/sessions/-Documents-happiness9721-perch/tracing/latest.jsonl")

    // 當工作區等於家目錄時
    #expect(
      SQLiteStorage.encodeWorkspaceDirectoryName(workspacePath: fakeHome.path, homeURL: fakeHome)
        == "-"
    )

    // 當工作區位於家目錄外時
    let outsideWS = tempDir.appendingPathComponent("external/proj")
    try FileManager.default.createDirectory(at: outsideWS, withIntermediateDirectories: true)
    let outsideEncoded = SQLiteStorage.encodeWorkspaceDirectoryName(
      workspacePath: outsideWS.path,
      homeURL: fakeHome
    )
    #expect(outsideEncoded.hasPrefix("-"))
    #expect(outsideEncoded.hasSuffix("-external-proj"))
  }
}
