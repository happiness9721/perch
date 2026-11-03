import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

public struct SafePathResolver: Sendable {
  public let workspaceURL: URL

  /// 受保護之不可寫入目錄/檔案名稱（防範延遲執行注入 I2：git hooks, IDE tasks, direnv, AGENTS.md）
  public static let protectedWriteComponentNames: Set<String> = [
    ".git",
    ".vscode",
    ".idea",
    ".github",
    ".husky",
    ".envrc",
    ".perch",
    "AGENTS.md",
    "CLAUDE.md",
  ]

  /// 允許讀取與寫入之 .env 範本檔後綴
  public static let allowedEnvTemplateSuffixes: [String] = [
    ".example",
    ".sample",
    ".template",
    ".dist",
    ".defaults",
    ".schema",
  ]

  /// 禁止讀取之高風險機密檔名或副檔名（H8）
  public static let blockedSecretFileNames: Set<String> = [
    "id_rsa",
    "id_ed25519",
    "id_ecdsa",
    "id_dsa",
    ".netrc",
    ".npmrc",
    ".pypirc",
    "auth.json",
  ]

  public static let blockedSecretExtensions: Set<String> = [
    "pem",
    "key",
    "p12",
    "pfx",
    "kdbx",
  ]

  public init(workspaceURL: URL) {
    self.workspaceURL = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
  }

  /// 安全解析路徑，嚴格防範目錄穿越、多層不存在目錄之 Symlink 逃逸 (C1) 與外部存取
  /// - Parameter path: 相對路徑或絕對路徑字串
  /// - Returns: 通過安全驗證的標準化檔案 URL
  public func resolve(path: String) throws -> URL {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains("\0") {
      throw SecurityError.outsideWorkspace(path: path)
    }

    let rawComponents = path.split(separator: "/", omittingEmptySubsequences: false).map(
      String.init)
    let hasTraversalSegment = rawComponents.contains("..")

    let candidateURL: URL
    if path.hasPrefix("/") {
      candidateURL = URL(fileURLWithPath: path)
    } else {
      candidateURL = workspaceURL.appendingPathComponent(path)
    }

    let standardizedURL = candidateURL.standardizedFileURL
    let normalizedWorkspacePath = workspaceURL.path

    // 先檢查語意標準化後的路徑是否仍在 Workspace 內
    let rawInside =
      standardizedURL.path == normalizedWorkspacePath
      || standardizedURL.path.hasPrefix(normalizedWorkspacePath + "/")

    if !rawInside {
      if hasTraversalSegment {
        throw SecurityError.pathTraversal(path: path)
      } else {
        throw SecurityError.outsideWorkspace(path: path)
      }
    }

    // C1 修復：從 Workspace 根目錄開始，逐層檢查每一個已存在的路徑前綴（含末端本身為 symlink 之情況）
    // 因為 URL.resolvingSymlinksInPath() 在目標或中間層不存在時不會解析上層 symlink。
    let relativeSuffix = String(standardizedURL.path.dropFirst(normalizedWorkspacePath.count))
    let subComponents = relativeSuffix.split(separator: "/", omittingEmptySubsequences: true).map(
      String.init)

    var currentURL = workspaceURL
    for component in subComponents {
      currentURL = currentURL.appendingPathComponent(component)
      if Self.pathOrSymlinkExists(atPath: currentURL.path) {
        let resolvedStep = Self.canonicalPath(for: currentURL)
        let stepInside =
          resolvedStep == normalizedWorkspacePath
          || resolvedStep.hasPrefix(normalizedWorkspacePath + "/")
        if !stepInside {
          throw SecurityError.symlinkEscape(path: path, destination: resolvedStep)
        }
        currentURL = URL(fileURLWithPath: resolvedStep)
      }
    }

    let finalResolvedPath = currentURL.standardizedFileURL.path
    let finalInside =
      finalResolvedPath == normalizedWorkspacePath
      || finalResolvedPath.hasPrefix(normalizedWorkspacePath + "/")
    if !finalInside {
      throw SecurityError.symlinkEscape(path: path, destination: finalResolvedPath)
    }

    return URL(fileURLWithPath: finalResolvedPath)
  }

  /// 解析讀取路徑，額外攔截 Workspace 內的機密憑證檔案 (H8: .env, 私鑰等)
  public func resolveForRead(path: String) throws -> URL {
    let resolvedURL = try resolve(path: path)
    let components = relativeComponents(for: resolvedURL)

    for comp in components {
      if Self.isSensitiveEnvFileName(comp) || Self.isBlockedSecretFile(comp) {
        throw SecurityError.sensitiveFileBlocked(path: path)
      }
    }
    if components.count >= 2 && components[components.count - 2] == ".git"
      && components.last == "config"
    {
      throw SecurityError.sensitiveFileBlocked(path: path)
    }

    return resolvedURL
  }

  /// 解析寫入路徑，額外攔截延遲執行注入目標 (I2: .git, .vscode, .envrc, AGENTS.md) 與機密檔 (.env)
  public func resolveForWrite(path: String) throws -> URL {
    let resolvedURL = try resolve(path: path)
    let components = relativeComponents(for: resolvedURL)

    for comp in components {
      if Self.protectedWriteComponentNames.contains(comp) {
        throw SecurityError.protectedWorkspacePath(path: path)
      }
      if Self.isSensitiveEnvFileName(comp) {
        throw SecurityError.protectedWorkspacePath(path: path)
      }
    }

    return resolvedURL
  }

  // MARK: - Low-Level File Descriptor Safety (C2 TOCTOU, M5 FIFO/Size, M6 Hardlink)

  /// 安全讀取一般檔案：使用 O_NOFOLLOW 開啟並透過 fstat 驗證一般檔案、nlink == 1 與檔案大小上限
  public func readRegularFileSafely(
    path: String,
    maxBytes: Int = 10 * 1024 * 1024
  ) throws -> Data {
    let fileURL = try resolveForRead(path: path)

    let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    if fd < 0 {
      if errno == ELOOP {
        throw SecurityError.symlinkEscape(path: path, destination: fileURL.path)
      }
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    defer { close(fd) }

    var st = stat()
    guard fstat(fd, &st) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    // M5: 僅允許一般檔案 (S_IFREG)，拒絕 FIFO / Socket / Device / Directory
    if (st.st_mode & S_IFMT) != S_IFREG {
      throw SecurityError.irregularFileBlocked(path: path)
    }

    // M6: 拒絕 nlink > 1 的硬連結檔案，防止透過硬連結讀取 Workspace 外部機密
    if st.st_nlink > 1 {
      throw SecurityError.hardlinkBlocked(path: path, linkCount: Int(st.st_nlink))
    }

    // M5: 檢查檔案大小上限
    let fileSize = Int(st.st_size)
    if fileSize > maxBytes {
      throw SecurityError.fileTooLarge(path: path, sizeBytes: fileSize, limitBytes: maxBytes)
    }

    // 關閉 O_NONBLOCK 並讀取內容
    let flags = fcntl(fd, F_GETFL)
    if flags >= 0 {
      _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
    }

    var data = Data()
    data.reserveCapacity(max(0, fileSize))
    let chunkSize = 64 * 1024
    var buffer = [UInt8](repeating: 0, count: chunkSize)
    while true {
      let bytesRead = read(fd, &buffer, chunkSize)
      if bytesRead > 0 {
        data.append(buffer, count: bytesRead)
        if data.count > maxBytes {
          throw SecurityError.fileTooLarge(path: path, sizeBytes: data.count, limitBytes: maxBytes)
        }
      } else if bytesRead == 0 {
        break
      } else {
        if errno == EINTR { continue }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
    }

    return data
  }

  /// 安全寫入一般檔案：逐層確保父目錄無 Symlink 逃逸，並以 O_NOFOLLOW 檢查既有目標不為 Symlink 或多重硬連結 (C1, C2, M6)
  public func writeRegularFileSafely(
    path: String,
    data: Data,
    append: Bool
  ) throws {
    let fileURL = try resolveForWrite(path: path)
    let parentURL = fileURL.deletingLastPathComponent()

    // 再次驗證父目錄並建立中間目錄
    _ = try resolveForWrite(path: parentURL.path)
    try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

    // 建立目錄後再次驗證完整路徑沒有因競態被替換成外部 Symlink
    let postCreateResolved = try resolveForWrite(path: path)
    guard postCreateResolved.path == fileURL.path else {
      throw SecurityError.symlinkEscape(path: path, destination: postCreateResolved.path)
    }

    var lstatBuf = stat()
    if lstat(fileURL.path, &lstatBuf) == 0 {
      if (lstatBuf.st_mode & S_IFMT) == S_IFLNK {
        throw SecurityError.symlinkEscape(path: path, destination: fileURL.path)
      }
      if (lstatBuf.st_mode & S_IFMT) != S_IFREG {
        throw SecurityError.irregularFileBlocked(path: path)
      }
      if lstatBuf.st_nlink > 1 {
        throw SecurityError.hardlinkBlocked(path: path, linkCount: Int(lstatBuf.st_nlink))
      }
    }

    let openFlags: Int32 =
      append
      ? (O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW)
      : (O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW)

    let fd = open(fileURL.path, openFlags, 0o644)
    if fd < 0 {
      if errno == ELOOP {
        throw SecurityError.symlinkEscape(path: path, destination: fileURL.path)
      }
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    defer { close(fd) }

    var st = stat()
    guard fstat(fd, &st) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    if (st.st_mode & S_IFMT) != S_IFREG {
      throw SecurityError.irregularFileBlocked(path: path)
    }
    if st.st_nlink > 1 {
      throw SecurityError.hardlinkBlocked(path: path, linkCount: Int(st.st_nlink))
    }

    try data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return }
      var totalWritten = 0
      while totalWritten < rawBuffer.count {
        let written = write(fd, base.advanced(by: totalWritten), rawBuffer.count - totalWritten)
        if written > 0 {
          totalWritten += written
        } else if written < 0 {
          if errno == EINTR { continue }
          throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        } else {
          break
        }
      }
    }
  }

  // MARK: - Helpers

  private func relativeComponents(for resolvedURL: URL) -> [String] {
    let wsPath = workspaceURL.path
    guard resolvedURL.path.hasPrefix(wsPath) else { return [] }
    let rel = String(resolvedURL.path.dropFirst(wsPath.count))
    return rel.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
  }

  public static func isSensitiveEnvFileName(_ name: String) -> Bool {
    let lower = name.lowercased()
    guard lower == ".env" || lower.hasPrefix(".env.") else { return false }
    for allowedSuffix in allowedEnvTemplateSuffixes {
      if lower.hasSuffix(allowedSuffix) {
        return false
      }
    }
    return true
  }

  public static func isBlockedSecretFile(_ name: String) -> Bool {
    let lower = name.lowercased()
    if blockedSecretFileNames.contains(lower) {
      return true
    }
    if let ext = lower.split(separator: ".").last, lower.contains(".") {
      if blockedSecretExtensions.contains(String(ext)) {
        return true
      }
    }
    return false
  }

  private static func pathOrSymlinkExists(atPath path: String) -> Bool {
    var st = stat()
    return lstat(path, &st) == 0
  }

  private static func canonicalPath(for url: URL) -> String {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    if realpath(url.path, &buffer) != nil {
      let str = buffer.withUnsafeBufferPointer {
        $0.baseAddress.map { String(cString: $0) } ?? url.standardizedFileURL.path
      }
      // 標準化 macOS /System/Volumes/Data firmlink 與 symlink
      return URL(fileURLWithPath: str).standardizedFileURL.resolvingSymlinksInPath().path
    }
    return url.standardizedFileURL.resolvingSymlinksInPath().path
  }
}
