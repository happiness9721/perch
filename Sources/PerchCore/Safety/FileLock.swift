import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  @preconcurrency import Glibc
#endif

/// 基於 POSIX `flock` 的建議性檔案鎖（Advisory File Lock）
/// 支援跨行程並發讀寫保護，確保寫入 `models-store.json` 等快取檔案時的互斥與一致性。
public enum FileLock: Sendable {
  public enum LockError: Error, LocalizedError, Sendable {
    case cannotOpenFile(String)
    case lockFailed(Int32)

    public var errorDescription: String? {
      switch self {
      case .cannotOpenFile(let path):
        return "無法開啟鎖定檔案：\(path)"
      case .lockFailed(let code):
        return "取得檔案互斥鎖失敗（錯誤代碼：\(code)）"
      }
    }
  }

  /// 在持有建議性檔案互斥鎖的保護下執行同步閉包
  @discardableResult
  public static func withLock<T>(
    at lockFileURL: URL,
    block: () throws -> T
  ) throws -> T {
    let parentDir = lockFileURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

    let path = lockFileURL.path
    let fd = open(path, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else {
      throw LockError.cannotOpenFile(path)
    }
    defer {
      close(fd)
    }

    let lockResult = flock(fd, LOCK_EX)
    guard lockResult == 0 else {
      throw LockError.lockFailed(errno)
    }
    defer {
      flock(fd, LOCK_UN)
    }

    return try block()
  }

  /// 在持有建議性檔案互斥鎖的保護下執行非同步閉包
  @discardableResult
  public static func withLock<T: Sendable>(
    at lockFileURL: URL,
    block: () async throws -> T
  ) async throws -> T {
    let parentDir = lockFileURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

    let path = lockFileURL.path
    let fd = open(path, O_CREAT | O_RDWR, 0o644)
    guard fd >= 0 else {
      throw LockError.cannotOpenFile(path)
    }
    defer {
      close(fd)
    }

    let lockResult = flock(fd, LOCK_EX)
    guard lockResult == 0 else {
      throw LockError.lockFailed(errno)
    }
    defer {
      flock(fd, LOCK_UN)
    }

    return try await block()
  }
}
