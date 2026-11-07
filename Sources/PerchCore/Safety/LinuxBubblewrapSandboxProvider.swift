import Foundation

public struct LinuxBubblewrapSandboxProvider: SandboxProvider {
  public let name = "Linux Bubblewrap (bwrap)"

  public var isAvailable: Bool {
    #if os(Linux)
      return resolvedExecutablePath != nil
    #else
      return false
    #endif
  }

  public var isEnforced: Bool { true }

  private var resolvedExecutablePath: String? {
    for candidate in ["/usr/bin/bwrap", "/usr/local/bin/bwrap", "/bin/bwrap"] {
      if FileManager.default.isExecutableFile(atPath: candidate) {
        return candidate
      }
    }
    return nil
  }

  public init() {}

  public func wrapCommand(_ command: String, workspaceURL: URL) throws -> SandboxedCommand {
    let canonicalWorkspace = workspaceURL.standardizedFileURL.resolvingSymlinksInPath().path
    let binaryPath = resolvedExecutablePath ?? "/usr/bin/bwrap"
    let executableURL = URL(fileURLWithPath: binaryPath)

    // 啟用嚴格的 Namespace 與權限隔離：
    // - 加入 --unshare-all (隔離 user, ipc, pid, net, uts, cgroup namespaces，阻擋 /proc/<host-pid> 逃逸與網路外洩)
    // - 加入 --new-session (防範 TIOCSTI 終端機按鍵注入)
    // - 加入 --cap-drop ALL (移除所有 Linux capabilities)
    // - 加入 --clearenv 與明確白名單環境變數 (防範環境變數機密外洩)
    // - 以 --tmpfs 遮蔽 /home, /root, /tmp, /var/tmp, /run, /var/run, /mnt, /media, /srv (防範 Docker/D-Bus/SSH socket 逃逸)
    var arguments: [String] = [
      "--unshare-all",
      "--new-session",
      "--cap-drop", "ALL",
      "--die-with-parent",
      "--clearenv",
      "--setenv", "PATH", "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      "--setenv", "HOME", canonicalWorkspace,
      "--setenv", "TMPDIR", "/tmp",
      "--setenv", "LANG", "C.UTF-8",
      "--setenv", "TERM", "dumb",
      // 1. 系統根目錄設為唯讀
      "--ro-bind", "/", "/",
      // 2. 虛擬設備與獨立進程系統 (因已 --unshare-pid，/proc 僅包含沙盒內進程)
      "--dev", "/dev",
      "--proc", "/proc",
      // 3. 以 tmpfs 遮蔽所有宿主機敏感目錄與 IPC Socket 目錄
      "--tmpfs", "/home",
      "--tmpfs", "/root",
      "--tmpfs", "/tmp",
      "--tmpfs", "/var/tmp",
      "--tmpfs", "/run",
      "--tmpfs", "/mnt",
      "--tmpfs", "/srv",
      // 4. 只將 Workspace 掛載為可讀寫並設為工作目錄
      "--bind", canonicalWorkspace, canonicalWorkspace,
      "--chdir", canonicalWorkspace,
    ]

    // 若 Workspace 內存在受保護的延遲執行路徑 (.git/hooks, .git/config, .vscode 等)，將其覆蓋掛載為唯讀
    // 注意：放行 .git 其餘檔案（如 .git/index.lock, .git/objects），允許正常的 git 指令運作
    var protectedPaths: [String] = []
    let gitURL = URL(fileURLWithPath: canonicalWorkspace).appendingPathComponent(".git")
    let gitHooksURL = gitURL.appendingPathComponent("hooks")
    let gitConfigURL = gitURL.appendingPathComponent("config")
    if FileManager.default.fileExists(atPath: gitHooksURL.path) {
      protectedPaths.append(gitHooksURL.path)
    }
    if FileManager.default.fileExists(atPath: gitConfigURL.path) {
      protectedPaths.append(gitConfigURL.path)
    }
    for protectedName in [
      ".vscode", ".idea", ".github", ".husky", ".envrc", ".perch", ".agents", ".agent",
      ".mcp.json", ".claude", ".cursor",
    ] {
      let u = URL(fileURLWithPath: canonicalWorkspace).appendingPathComponent(protectedName)
      if FileManager.default.fileExists(atPath: u.path) {
        protectedPaths.append(u.path)
      }
    }
    for p in protectedPaths.sorted() {
      arguments.append(contentsOf: ["--ro-bind", p, p])
    }

    // 掛載全域 Git 設定檔（~/.gitconfig 或 ~/.config/git/config）為唯讀，供 git 辨認身分
    let homeURL = FileManager.default.homeDirectoryForCurrentUser
    for cfg in [
      homeURL.appendingPathComponent(".gitconfig"),
      homeURL.appendingPathComponent(".config/git/config"),
    ] {
      let resolved = cfg.resolvingSymlinksInPath()
      if FileManager.default.fileExists(atPath: resolved.path) {
        arguments.append(contentsOf: ["--ro-bind", resolved.path, resolved.path])
        if resolved.path != cfg.path && FileManager.default.fileExists(atPath: cfg.path) {
          arguments.append(contentsOf: ["--ro-bind", resolved.path, cfg.path])
        }
      }
    }

    arguments.append(contentsOf: ["/bin/sh", "-c", command])

    return SandboxedCommand(executableURL: executableURL, arguments: arguments)
  }
}
