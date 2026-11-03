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
      if let resolved = realpath(standardizedWorkspace, &buffer) {
        let realPathStr = String(cString: resolved)
        if realPathStr != standardizedWorkspace {
          workspacePaths.append(realPathStr)
        }
      }
    #endif

    let allowWriteClauses = workspacePaths.map { "(allow file-write* (subpath \"\($0)\"))" }.joined(
      separator: "\n")
    let allowReadClauses = workspacePaths.map { "(allow file-read* (subpath \"\($0)\"))" }.joined(
      separator: "\n")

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

      ;; 讀取權限防護：阻擋 Home 目錄外部存取，只允許 Workspace 與必要開發設定
      (deny file-read* (subpath "\(homePath)"))
      \(allowReadClauses)
      (allow file-read* (subpath "\(homePath)/Library/Developer"))
      (allow file-read* (subpath "\(homePath)/Library/Caches"))
      (allow file-read-data (literal "\(homePath)/.gitconfig"))
      (allow file-read-metadata (subpath "\(homePath)"))
      (allow file-read-data (literal "/Users"))
      (allow file-read-data (literal "\(homePath)"))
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
