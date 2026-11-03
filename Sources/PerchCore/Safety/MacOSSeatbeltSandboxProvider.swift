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
    let standardizedPath = workspaceURL.standardizedFileURL.path

    // 同時允許標準化路徑與 realpath（解析 /var -> /private/var 等 macOS 核心路徑）
    var pathsToAllow = [standardizedPath]
    #if canImport(Darwin)
      var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
      if let resolved = realpath(standardizedPath, &buffer) {
        let realPathStr = String(cString: resolved)
        if realPathStr != standardizedPath {
          pathsToAllow.append(realPathStr)
        }
      }
    #endif

    let allowClauses = pathsToAllow.map { "(allow file-write* (subpath \"\($0)\"))" }.joined(
      separator: "\n")

    let profile = """
      (version 1)
      (allow default)
      (deny file-write*)
      \(allowClauses)
      (allow file-write* (literal "/dev/null"))
      (allow file-write* (literal "/dev/zero"))
      (allow file-write* (literal "/dev/dtracehelper"))
      (allow file-write* (literal "/dev/tty"))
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
