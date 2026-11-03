import Foundation

public struct LinuxBubblewrapSandboxProvider: SandboxProvider {
  public let name = "Linux Bubblewrap (bwrap)"

  public var isAvailable: Bool {
    #if os(Linux)
      return FileManager.default.isExecutableFile(atPath: "/usr/bin/bwrap")
        || FileManager.default.isExecutableFile(atPath: "/usr/local/bin/bwrap")
    #else
      return false
    #endif
  }

  public init() {}

  public func wrapCommand(_ command: String, workspaceURL: URL) throws -> SandboxedCommand {
    let canonicalWorkspace = workspaceURL.standardizedFileURL.resolvingSymlinksInPath().path
    let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path

    let executableURL = URL(fileURLWithPath: "/usr/bin/bwrap")
    var arguments = [
      "--ro-bind",
      "/",
      "/",
    ]

    // 如果 Workspace 位於使用者 Home 目錄下，透過 tmpfs 遮蔽其餘非 Workspace 的 Home 檔案
    if canonicalWorkspace.hasPrefix(homePath) {
      arguments += [
        "--tmpfs",
        homePath,
        "--bind",
        canonicalWorkspace,
        canonicalWorkspace,
      ]
    } else {
      arguments += [
        "--bind",
        canonicalWorkspace,
        canonicalWorkspace,
      ]
    }

    arguments += [
      "--dev",
      "/dev",
      "--proc",
      "/proc",
      "/bin/sh",
      "-c",
      command,
    ]

    return SandboxedCommand(executableURL: executableURL, arguments: arguments)
  }
}
