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
    let executableURL = URL(fileURLWithPath: "/usr/bin/bwrap")
    let arguments = [
      "--ro-bind",
      "/",
      "/",
      "--bind",
      canonicalWorkspace,
      canonicalWorkspace,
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
