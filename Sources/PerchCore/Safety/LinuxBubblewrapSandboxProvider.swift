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
      // 1. 系統根目錄設為唯讀
      "--ro-bind", "/", "/",
      // 2. 以 tmpfs 遮蔽 /home 與 /root，完全隱藏家目錄檔案 (防範 ls ~ 與 cat ~/.bashrc)
      "--tmpfs", "/home",
      "--tmpfs", "/root",
      // 3. 獨立的暫存區
      "--tmpfs", "/tmp",
      // 4. 只將 Workspace 掛載為可讀寫
      "--bind", canonicalWorkspace, canonicalWorkspace,
      // 5. 虛擬設備與進程系統
      "--dev", "/dev",
      "--proc", "/proc",
      "--die-with-parent",
      "/bin/sh", "-c", command,
    ]

    return SandboxedCommand(executableURL: executableURL, arguments: arguments)
  }
}
