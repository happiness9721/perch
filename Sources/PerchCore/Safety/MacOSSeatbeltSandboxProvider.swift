import Foundation

#if canImport(Darwin)
  import Darwin
#endif

public struct MacOSSeatbeltSandboxProvider: SandboxProvider {
  public let name = "macOS Seatbelt (sandbox-exec)"

  public var isAvailable: Bool {
    #if os(macOS)
      return FileManager.default.isExecutableFile(atPath: "/usr/bin/sandbox-exec")
    #else
      return false
    #endif
  }

  public init() {}

  public func wrapCommand(_ command: String, workspaceURL: URL) throws -> SandboxedCommand {
    let standardizedWorkspace = workspaceURL.standardizedFileURL.path
    let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    let homePath = homeURL.path

    // 同時允許標準化路徑與 realpath（解析 /var -> /private/var 等 macOS 核心路徑）
    var workspacePaths = [standardizedWorkspace]
    #if canImport(Darwin)
      var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
      if realpath(standardizedWorkspace, &buffer) != nil {
        let realPathStr = buffer.withUnsafeBufferPointer {
          $0.baseAddress.map { String(cString: $0) } ?? standardizedWorkspace
        }
        if realPathStr != standardizedWorkspace {
          workspacePaths.append(realPathStr)
        }
      }
    #endif

    // 計算從 Workspace 到根目錄的所有父目錄路徑（僅提供 literal metadata 存取）
    var ancestorPaths: [String] = []
    var currentURL = workspaceURL.deletingLastPathComponent()
    while currentURL.path != "/" && !currentURL.path.isEmpty {
      let p = currentURL.standardizedFileURL.path
      ancestorPaths.append(p)
      #if canImport(Darwin)
        var ancestorBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(p, &ancestorBuf) != nil {
          let realA = ancestorBuf.withUnsafeBufferPointer {
            $0.baseAddress.map { String(cString: $0) } ?? p
          }
          if realA != p { ancestorPaths.append(realA) }
        }
      #endif
      currentURL = currentURL.deletingLastPathComponent()
    }

    let allowWriteClauses = workspacePaths.map { "(allow file-write* (subpath \"\($0)\"))" }.joined(
      separator: "\n")
    let allowReadClauses = workspacePaths.map { "(allow file-read* (subpath \"\($0)\"))" }.joined(
      separator: "\n")
    let ancestorMetadataClauses = ancestorPaths.map {
      "(allow file-read-metadata (literal \"\($0)\"))"
    }.joined(separator: "\n")

    let profile = """
      (version 1)
      (allow default)

      ;; 寫入權限防護：只允許 Workspace 與系統必要臨時檔
      (deny file-write*)
      \(allowWriteClauses)
      (allow file-write* (subpath "/var/folders"))
      (allow file-write* (subpath "/private/var/folders"))
      (allow file-write* (subpath "/tmp"))
      (allow file-write* (subpath "/private/tmp"))
      (allow file-write* (literal "/dev/null"))
      (allow file-write* (literal "/dev/zero"))
      (allow file-write* (literal "/dev/dtracehelper"))
      (allow file-write* (literal "/dev/tty"))

      ;; 讀取與列表權限防護：阻擋 Home 目錄下非 Workspace 的一切存取 (包含 ls 與讀檔)
      (deny file-read* (subpath "\(homePath)"))
      \(allowReadClauses)
      (allow file-read* (subpath "\(homePath)/Library/Developer"))
      (allow file-read* (subpath "\(homePath)/Library/Caches"))

      ;; 僅允許 Workspace 之父目錄的 literal metadata（支援 getcwd 與 stat ..，嚴禁讀取目錄內容）
      \(ancestorMetadataClauses)
      """

    let executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    let arguments = [
      "-p",
      profile,
      "/bin/sh",
      "-c",
      command,
    ]

    return SandboxedCommand(executableURL: executableURL, arguments: arguments)
  }
}
