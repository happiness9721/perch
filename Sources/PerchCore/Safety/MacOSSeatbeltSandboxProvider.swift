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

  public var isEnforced: Bool { true }

  public init() {}

  /// 跳脫 SBPL 字串常數中的特殊字元，防止路徑中含有 `"` 或 `\` 造成 SBPL 注入
  public static func escapeSBPLString(_ value: String) -> String {
    var result = ""
    result.reserveCapacity(value.count)
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\\":
        result.append("\\\\")
      case "\"":
        result.append("\\\"")
      case "\n", "\r", "\0":
        continue
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    return result
  }

  /// 將路徑轉為 SBPL 正規表示式中的安全字面量
  /// 注意：在 SBPL `#"..."` 正規表示式字面量中，單一反斜線 `\` 即為 regex 跳脫字元（不需像一般字串寫成 `\\`）
  public static func escapeSBPLRegex(_ value: String) -> String {
    let metaCharacters: Set<Character> = [
      "\\", ".", "+", "*", "?", "[", "^", "]", "$", "(", ")", "{", "}", "=", "!", "<", ">", "|",
      ":", "-", "\"",
    ]
    var result = ""
    result.reserveCapacity(value.count * 2)
    for ch in value {
      if ch == "\n" || ch == "\r" || ch == "\0" { continue }
      if metaCharacters.contains(ch) {
        result.append("\\")
      }
      result.append(ch)
    }
    return result
  }

  public func wrapCommand(_ command: String, workspaceURL: URL) throws -> SandboxedCommand {
    let standardizedWorkspace = workspaceURL.standardizedFileURL.path
    let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    let homePath = homeURL.path

    // 同時涵蓋標準化路徑、realpath 與 /System/Volumes/Data firmlink
    var workspacePaths = [standardizedWorkspace]
    #if canImport(Darwin)
      var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
      if realpath(standardizedWorkspace, &buffer) != nil {
        let realPathStr = buffer.withUnsafeBufferPointer {
          $0.baseAddress.map { String(cString: $0) } ?? standardizedWorkspace
        }
        if !workspacePaths.contains(realPathStr) {
          workspacePaths.append(realPathStr)
        }
      }
    #endif
    for p in workspacePaths {
      let dataFirmlink = "/System/Volumes/Data" + (p.hasPrefix("/") ? p : "/" + p)
      if !workspacePaths.contains(dataFirmlink) {
        workspacePaths.append(dataFirmlink)
      }
    }

    var homePaths = [homePath]
    let resolvedHome = homeURL.resolvingSymlinksInPath().path
    if !homePaths.contains(resolvedHome) {
      homePaths.append(resolvedHome)
    }
    for hp in homePaths {
      let dataHome = "/System/Volumes/Data" + (hp.hasPrefix("/") ? hp : "/" + hp)
      if !homePaths.contains(dataHome) {
        homePaths.append(dataHome)
      }
    }

    // 計算從 Workspace 到根目錄的所有父目錄路徑（僅提供 literal metadata 存取）
    var ancestorPaths: [String] = []
    var currentURL = workspaceURL.deletingLastPathComponent()
    while currentURL.path != "/" && !currentURL.path.isEmpty {
      let p = currentURL.standardizedFileURL.path
      if !ancestorPaths.contains(p) { ancestorPaths.append(p) }
      #if canImport(Darwin)
        var ancestorBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(p, &ancestorBuf) != nil {
          let realA = ancestorBuf.withUnsafeBufferPointer {
            $0.baseAddress.map { String(cString: $0) } ?? p
          }
          if !ancestorPaths.contains(realA) { ancestorPaths.append(realA) }
        }
      #endif
      currentURL = currentURL.deletingLastPathComponent()
    }

    let allowWriteClauses = workspacePaths.map {
      "(allow file-write* (subpath \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    let allowReadClauses = workspacePaths.map {
      "(allow file-read* (subpath \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    let denyHomeReadClauses = homePaths.map {
      "(deny file-read* (subpath \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    let ancestorMetadataClauses = ancestorPaths.map {
      "(allow file-read-metadata (literal \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    // 收集全域 Git 設定檔（~/.gitconfig 與 ~/.config/git/config，含 symlink 目標路徑與其父層目錄 metadata）
    var gitConfigFiles: [String] = []
    var gitConfigDirs: [String] = []
    let candidateGitConfigs = [
      homeURL.appendingPathComponent(".gitconfig"),
      homeURL.appendingPathComponent(".config/git/config"),
    ]
    for cfg in candidateGitConfigs {
      if FileManager.default.fileExists(atPath: cfg.path) {
        if !gitConfigFiles.contains(cfg.path) { gitConfigFiles.append(cfg.path) }
        let resolved = cfg.resolvingSymlinksInPath()
        if !gitConfigFiles.contains(resolved.path) { gitConfigFiles.append(resolved.path) }

        for target in [cfg, resolved] {
          var d = target.deletingLastPathComponent()
          while d.path != "/" && !d.path.isEmpty {
            if !gitConfigDirs.contains(d.path) { gitConfigDirs.append(d.path) }
            d = d.deletingLastPathComponent()
          }
        }
      }
    }

    let gitConfigReadClauses = gitConfigFiles.map {
      "(allow file-read* (literal \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    let gitConfigMetadataClauses = gitConfigDirs.map {
      "(allow file-read-metadata (literal \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    // 取得當前使用者專屬的 Darwin 暫存與快取路徑（供 swiftc, clang, xcrun 編譯器寫入 ModuleCache 與暫存檔）
    var userDarwinDirs: [String] = []
    #if canImport(Darwin)
      var darwinBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
      let tempLen = confstr(_CS_DARWIN_USER_TEMP_DIR, &darwinBuf, darwinBuf.count)
      if tempLen > 0 {
        let tempPath = darwinBuf.withUnsafeBufferPointer {
          $0.baseAddress.map { String(cString: $0) } ?? ""
        }
        let userDir = URL(fileURLWithPath: tempPath).deletingLastPathComponent().path
        if !userDarwinDirs.contains(userDir) { userDarwinDirs.append(userDir) }
        var realBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(userDir, &realBuf) != nil {
          let realU = realBuf.withUnsafeBufferPointer {
            $0.baseAddress.map { String(cString: $0) } ?? userDir
          }
          if !userDarwinDirs.contains(realU) { userDarwinDirs.append(realU) }
        }
      }
      if let envTmp = ProcessInfo.processInfo.environment["TMPDIR"], !envTmp.isEmpty {
        let envUserDir = URL(fileURLWithPath: envTmp).deletingLastPathComponent().path
        if !userDarwinDirs.contains(envUserDir) { userDarwinDirs.append(envUserDir) }
        var realBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(envUserDir, &realBuf) != nil {
          let realU = realBuf.withUnsafeBufferPointer {
            $0.baseAddress.map { String(cString: $0) } ?? envUserDir
          }
          if !userDarwinDirs.contains(realU) { userDarwinDirs.append(realU) }
        }
      }
    #endif

    let userDarwinClauses = userDarwinDirs.map {
      "(allow file-read* file-write* (subpath \"\(Self.escapeSBPLString($0))\"))"
    }.joined(separator: "\n")

    // 保護 Workspace 內的延遲執行與設定檔 (.git/hooks, .git/config, .vscode, .idea, .github, .husky, .envrc, .perch, .agents, .agent, .mcp.json, .claude, .cursor)
    // 注意：放行 .git 其餘目錄與檔案（如 .git/index.lock, .git/objects, .git/refs），允許正常的 git 指令運作
    let protectedWriteClauses = workspacePaths.map { ws -> String in
      let esc = Self.escapeSBPLRegex(ws)
      return
        "(deny file-write* (regex #\"^\(esc)/(.*/)?(\\.git/(hooks|config)|\\.vscode|\\.idea|\\.github|\\.husky|\\.envrc|\\.perch|\\.agents|\\.agent|\\.mcp\\.json|\\.claude|\\.cursor)(/.*)?$\"))"
    }.joined(separator: "\n")

    // 阻擋讀取或寫入 Workspace 內的 .env 機密檔（放行 .env.example 等範本）與私鑰
    let envProtectionClauses = workspacePaths.map { ws -> String in
      let esc = Self.escapeSBPLRegex(ws)
      return """
        (deny file-read-data file-write* (regex #\"^\(esc)/(.*/)?(\\.env(\\.[^/]*)?|id_rsa|id_ed25519|id_ecdsa|.*\\.(pem|key|p12|pfx|kdbx))$\"))
        (allow file-read-data (regex #\"^\(esc)/(.*/)?\\.env\\.(example|sample|template|dist|defaults|schema)$\"))
        """
    }.joined(separator: "\n")

    let profile = """
      (version 1)
      (allow default)

      ;; 嚴禁一切外部與本機網路連線，杜絕資料外洩與 SSRF
      (deny network*)

      ;; 嚴禁讀取或發送訊號給沙盒外的其他行程
      (deny process-info*)
      (allow process-info* (target same-sandbox))
      (deny signal)
      (allow signal (target same-sandbox))

      ;; 封鎖可用於逃逸沙盒、讀取 Keychain、剪貼簿與竄改系統設定的 Mach / XPC 服務
      (deny mach-lookup
        (global-name "com.apple.SecurityServer")
        (global-name "com.apple.securityd")
        (global-name "com.apple.securityd.xpc")
        (global-name "com.apple.ctkd.token-client")
        (global-name "com.apple.CoreAuthentication.agent")
        (global-name "com.apple.pasteboard.1")
        (global-name "com.apple.pbs.fetch_services")
        (global-name "com.apple.coreservices.launchservicesd")
        (global-name "com.apple.coreservices.appleevents")
        (global-name "com.apple.lsd.ModifyDB")
        (global-name "com.apple.cfprefsd.daemon")
        (global-name "com.apple.cfprefsd.agent")
        (global-name "com.apple.distributed_notifications@Uv3")
        (global-name-prefix "com.apple.containermanagerd"))

      ;; 寫入權限防護：預設拒絕所有寫入，僅開放 Workspace 與必要虛設裝置 (移除 /tmp, /var/folders, /dev/tty)
      (deny file-write*)
      \(allowWriteClauses)
      \(userDarwinClauses)
      (allow file-write* (literal "/dev/null"))
      (allow file-write* (literal "/dev/zero"))
      (allow file-write* (literal "/dev/dtracehelper"))

      ;; 讀取與列表權限防護：阻擋 Home、外接磁碟 (/Volumes)、使用者暫存 (/var/folders, /tmp) 等外部路徑
      \(denyHomeReadClauses)
      (deny file-read*
        (subpath "/Users")
        (subpath "/System/Volumes/Data/Users")
        (subpath "/Volumes")
        (subpath "/System/Volumes/Data/Volumes")
        (subpath "/Network")
        (subpath "/var/folders")
        (subpath "/private/var/folders")
        (subpath "/tmp")
        (subpath "/private/tmp")
        (subpath "/var/tmp")
        (subpath "/private/var/tmp"))
      \(allowReadClauses)
      \(userDarwinClauses)
      (allow file-read* (subpath "\(Self.escapeSBPLString(homePath))/Library/Developer"))
      \(gitConfigReadClauses)

      ;; 僅允許系統根路徑與 Workspace 父目錄的 literal metadata（支援 getcwd 與 stat ..，嚴禁列出目錄內容）
      (allow file-read-metadata
        (literal "/")
        (literal "/Users")
        (literal "/Volumes")
        (literal "/var")
        (literal "/private")
        (literal "/private/var")
        (literal "/private/tmp")
        (literal "/tmp"))
      \(ancestorMetadataClauses)
      \(gitConfigMetadataClauses)

      ;; 保護 Workspace 內敏感憑證與延遲執行路徑 (.git, .vscode, .envrc, .env)
      \(protectedWriteClauses)
      \(envProtectionClauses)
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
