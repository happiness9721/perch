import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  @preconcurrency import Glibc
#endif

/// 過濾工具輸出中的危險終端機控制序列（如 OSC 52 剪貼簿注入、畫面覆寫 CSI 控制碼與原始控制字元），但保留文字色彩與樣式控制碼（ANSI SGR 序列，如 \u{001B}[31m、\u{001B}[0m 等）
public enum TerminalOutputSanitizer {
  public static func sanitize(_ input: String) -> String {
    guard !input.isEmpty else { return input }
    var out = ""
    out.reserveCapacity(input.count)

    let scalars = Array(input.unicodeScalars)
    var i = 0
    while i < scalars.count {
      let s = scalars[i]
      // ESC (0x1B) 或 8-bit CSI (0x9B) / OSC (0x9D)
      if s.value == 0x1B {
        let escIndex = i
        i += 1
        guard i < scalars.count else { break }
        let next = scalars[i]
        if next == "[" {
          // CSI sequence: ESC [ ... final byte (0x40..0x7E)
          let csiStartIndex = i + 1
          var finalByteIndex: Int?
          var idx = csiStartIndex
          while idx < scalars.count {
            let v = scalars[idx].value
            if v >= 0x40 && v <= 0x7E {
              finalByteIndex = idx
              break
            }
            idx += 1
          }

          guard let finalIdx = finalByteIndex else {
            // 未完成的 CSI 序列，安全捨棄至結尾
            break
          }

          let finalScalar = scalars[finalIdx]
          // SGR (Select Graphic Rendition) 終止字元為 'm' (0x6D)
          // 且中間參數僅能包含數字 (0-9)、分號 (;) 或冒號 (:)
          if finalScalar == "m" {
            var isValidSGR = true
            for pIdx in csiStartIndex..<finalIdx {
              let p = scalars[pIdx].value
              if (p >= 0x30 && p <= 0x39) || p == 0x3B || p == 0x3A {
                continue
              } else {
                isValidSGR = false
                break
              }
            }
            if isValidSGR {
              // 保留安全的 ANSI 顏色與樣式序列（包含 ESC [ ... m）
              for k in escIndex...finalIdx {
                out.unicodeScalars.append(scalars[k])
              }
            }
          }

          i = finalIdx + 1
          continue
        } else if next == "]" || next == "P" || next == "X" || next == "^" || next == "_" {
          // OSC / DCS / SOS / PM / APC sequence: terminated by BEL (0x07) or ST (ESC \)
          i += 1
          while i < scalars.count {
            if scalars[i].value == 0x07 {
              i += 1
              break
            }
            if scalars[i].value == 0x1B && i + 1 < scalars.count && scalars[i + 1] == "\\" {
              i += 2
              break
            }
            i += 1
          }
          continue
        } else {
          // 其他 2-byte ESC 序列
          i += 1
          continue
        }
      } else if s.value == 0x9B || s.value == 0x9D {
        i += 1
        continue
      } else if s.value < 0x20 && s != "\n" && s != "\t" && s != "\r" {
        // 過濾 BEL (0x07)、退格 (0x08) 等不可見控制字元
        i += 1
        continue
      } else if s.value == 0x7F {
        i += 1
        continue
      } else {
        out.unicodeScalars.append(s)
        i += 1
      }
    }
    return out
  }
}

public struct BashTool: AgentTool {
  public let name = "bash"
  public let description = "Execute shell command inside workspace and capture stdout/stderr/code."
  public let timeoutSeconds: TimeInterval
  public let maxOutputBytes: Int

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "command": [
          "type": "string",
          "description": "The shell command to execute inside the workspace directory.",
        ]
      ],
      "required": ["command"],
    ]
  }

  public init(
    timeoutSeconds: TimeInterval = 30.0,
    maxOutputBytes: Int = 512 * 1024
  ) {
    self.timeoutSeconds = timeoutSeconds
    self.maxOutputBytes = maxOutputBytes
  }

  /// 建立最小化、經過淨化的環境變數白名單，徹底移除 API Keys、SSH_AUTH_SOCK 等宿主機敏感資訊
  public static func sanitizedEnvironment(
    for workspaceURL: URL,
    hostEnvironment: [String: String] = ProcessInfo.processInfo.environment
  ) -> [String: String] {
    let wsPath = workspaceURL.standardizedFileURL.path
    let hostEnv = hostEnvironment
    let tmpDir = hostEnv["TMPDIR"] ?? wsPath
    let hostTerm = hostEnv["TERM"]
    let term: String
    if let hostTerm, !hostTerm.isEmpty, hostTerm != "dumb" {
      term = hostTerm
    } else {
      term = "xterm-256color"
    }
    var env: [String: String] = [
      "PATH": "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin",
      "HOME": wsPath,
      "TMPDIR": tmpDir,
      "LANG": "en_US.UTF-8",
      "LC_ALL": "en_US.UTF-8",
      "TERM": term,
      "CLICOLOR": "1",
      "CLICOLOR_FORCE": "1",
      "FORCE_COLOR": "1",
    ]

    for colorKey in ["COLORTERM", "LSCOLORS", "LS_COLORS"] {
      if let val = hostEnv[colorKey], !val.isEmpty {
        env[colorKey] = val
      }
    }

    // 注入 Git 永遠啟用顏色輸出的配置（即使輸出被導向至管道 Pipe）
    if let hostGitParams = hostEnv["GIT_CONFIG_PARAMETERS"], !hostGitParams.isEmpty {
      if !hostGitParams.contains("color.ui") {
        env["GIT_CONFIG_PARAMETERS"] = hostGitParams + " 'color.ui=always'"
      } else {
        env["GIT_CONFIG_PARAMETERS"] = hostGitParams
      }
    } else {
      env["GIT_CONFIG_PARAMETERS"] = "'color.ui=always'"
    }

    // 保留 Git 使用者身分相關環境變數（若宿主機環境有定義）
    for gitKey in [
      "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL",
      "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL",
    ] {
      if let val = hostEnv[gitKey], !val.isEmpty {
        env[gitKey] = val
      }
    }

    // 指向宿主機使用者全域 .gitconfig（使沙盒內 git 可讀取 user.name 與 user.email）
    let homeURL = FileManager.default.homeDirectoryForCurrentUser
    let standardGitConfig = homeURL.appendingPathComponent(".gitconfig")
    let xdgGitConfig = homeURL.appendingPathComponent(".config/git/config")
    if FileManager.default.fileExists(atPath: standardGitConfig.path) {
      env["GIT_CONFIG_GLOBAL"] = standardGitConfig.path
    } else if FileManager.default.fileExists(atPath: xdgGitConfig.path) {
      env["GIT_CONFIG_GLOBAL"] = xdgGitConfig.path
    }

    return env
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let command = arguments["command"] as? String else {
      return .failure("Missing required argument: 'command'")
    }

    // Fail-closed：若 SandboxProvider 未強制啟用 OS 沙盒，且未明確授權無沙盒執行，立即拋出安全錯誤
    // 當 context.useSandboxedBash 為 false 時（使用者在 settings 關閉沙盒 Bash），允許無沙盒執行。
    let effectiveProvider: any SandboxProvider =
      context.useSandboxedBash
      ? context.sandboxProvider
      : PassthroughSandboxProvider()

    if !effectiveProvider.isEnforced
      && !context.allowUnsandboxedExecution
      && context.useSandboxedBash
    {
      throw SecurityError.sandboxUnavailable(
        reason:
          "Provider '\(effectiveProvider.name)' does not enforce OS-level isolation and allowUnsandboxedExecution is false"
      )
    }

    let sandboxed = try effectiveProvider.wrapCommand(
      command, workspaceURL: context.workspaceURL)

    context.debugLogger?.log(
      "BashTool: command: '\(command)' (timeout: \(timeoutSeconds)s, maxOutput: \(maxOutputBytes) bytes)",
      category: "bash")
    context.debugLogger?.log(
      "BashTool: wrapped by \(effectiveProvider.name): \(sandboxed.executableURL.path)",
      category: "bash")

    let process = Process()
    process.executableURL = sandboxed.executableURL
    process.arguments = sandboxed.arguments
    process.currentDirectoryURL = context.workspaceURL

    // 強制淨化環境變數
    process.environment = Self.sanitizedEnvironment(for: context.workspaceURL)

    // 將 standardInput 綁定至 /dev/null，防止背景行程搶讀使用者終端機輸入
    if let devNull = FileHandle(forReadingAtPath: "/dev/null") {
      process.standardInput = devNull
    }

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    // 非同步讀取 Pipe 避免 >64KB Buffer 死結，並限制最大輸出上限防 DoS
    let stdoutBuffer = PipeBuffer(limit: maxOutputBytes)
    let stderrBuffer = PipeBuffer(limit: maxOutputBytes)

    // 當 availableData 回傳空 Data 時代表 Pipe 遇到 EOF，必須立即解除 readabilityHandler。
    // 若未解除，libdispatch 會因 EVFILT_READ 處於就緒狀態而無限循環觸發 handler，導致 100% CPU 佔用。
    stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
      } else {
        stdoutBuffer.append(chunk)
      }
    }
    stderrPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
      } else {
        stderrBuffer.append(chunk)
      }
    }

    try process.run()
    let childPid = process.processIdentifier
    context.debugLogger?.log("BashTool: spawned child process PID \(childPid)", category: "bash")

    // 嘗試將子行程放入獨立 Process Group，以便逾時或結束時清理整個行程樹
    setpgid(childPid, childPid)

    let startTime = Date()
    var lastHeartbeat = startTime
    let deadline = startTime.addingTimeInterval(timeoutSeconds)
    var didTimeout = false
    var linuxExitCode: Int32?

    while process.isRunning {
      #if canImport(Glibc)
        var waitStatus: Int32 = 0
        if waitpid(childPid, &waitStatus, WNOHANG) > 0 {
          if (waitStatus & 0x7f) == 0 {
            linuxExitCode = (waitStatus >> 8) & 0xff
          } else {
            linuxExitCode = 128 + (waitStatus & 0x7f)
          }
          break
        }
        if kill(childPid, 0) != 0 && errno == ESRCH {
          break
        }
      #endif
      // 支援取消：當任務被使用者透過 ESC 中斷時，立即終止子行程樹並拋出 CancellationError
      if Task.isCancelled {
        context.debugLogger?.log(
          "BashTool: cancelled! Terminating child PID \(childPid)...", category: "bash")
        Self.terminateProcessTree(rootPid: childPid, process: process)
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()
        throw CancellationError()
      }

      let now = Date()
      if now.timeIntervalSince(lastHeartbeat) >= 5.0 {
        lastHeartbeat = now
        let elapsed = now.timeIntervalSince(startTime)
        let (outLen, _) = stdoutBuffer.snapshot()
        let (errLen, _) = stderrBuffer.snapshot()
        context.debugLogger?.log(
          "BashTool: PID \(childPid) still running (\(String(format: "%.1f", elapsed))s elapsed, stdout: \(outLen.count)B, stderr: \(errLen.count)B)",
          category: "bash"
        )
      }

      if now >= deadline {
        didTimeout = true
        context.debugLogger?.log(
          "BashTool: command timed out after \(timeoutSeconds)s! Terminating child PID \(childPid)...",
          category: "bash"
        )
        // 對整個子孫行程樹與所有子 Process Group 發送 SIGTERM，再發送 SIGKILL
        Self.terminateProcessTree(rootPid: childPid, process: process)
        break
      }
      try await Task.sleep(nanoseconds: 10_000_000)  // 10ms
    }

    // 若遭遇超時強制終止，等待至多 500ms 確保作業系統釋放 process
    if didTimeout {
      var waitCount = 0
      while process.isRunning && waitCount < 50 {
        try? await Task.sleep(nanoseconds: 10_000_000)  // 10ms
        waitCount += 1
      }
    }

    let exitCode: Int32
    if didTimeout {
      exitCode = 124
    } else {
      #if canImport(Glibc)
        exitCode = linuxExitCode ?? (process.isRunning ? 0 : process.terminationStatus)
      #else
        exitCode = process.isRunning ? 0 : process.terminationStatus
      #endif
    }

    // 解除 readabilityHandler，避免後續事件重複觸發
    stdoutPipe.fileHandleForReading.readabilityHandler = nil
    stderrPipe.fileHandleForReading.readabilityHandler = nil

    // 清理殘留的背景子孫行程（避免子行程被 reparent 至 PID 1 後失聯或持續佔用 pipe）
    let remainingDescendants = Self.collectDescendantPids(of: childPid)
    let pipeHoldingPids = Self.collectPipeHoldingPids(
      of: [stdoutPipe.fileHandleForReading, stderrPipe.fileHandleForReading]
    )
    Self.killPidsAndProcessGroups(
      pids: [childPid] + remainingDescendants + pipeHoldingPids,
      signal: SIGKILL
    )

    // 注意：絕對不能在 Swift Concurrency 協同執行緒上呼叫 process.waitUntilExit()！
    // Foundation 的 -[NSConcreteTask waitUntilExit] 內部依賴 CFRunLoopRun 輪詢事件。
    // 在子行程結束後或管線指令/孫行程環境下，呼叫 waitUntilExit() 會因等不到事件而在 CFRunLoopServiceMachPort / mach_msg2_trap 永久死鎖。
    // 在 while process.isRunning 退出後，process.isRunning 已經為 false，系統已確認行程退出並寫入 terminationStatus，
    // 因此直接使用 process.terminationStatus 即可。
    context.debugLogger?.log(
      "BashTool: process PID \(childPid) exited with status \(exitCode)",
      category: "bash")

    // 使用非阻塞 (O_NONBLOCK) 方式將 Pipe 緩衝區剩餘資料讀完並關閉 FD，
    // 防止因背景子孫行程（如獨立 Process Group 的編譯器/daemon）仍持有 Pipe 寫入端而導致 readDataToEndOfFile 永久卡死
    Self.drainNonBlocking(from: stdoutPipe.fileHandleForReading, into: stdoutBuffer)
    Self.drainNonBlocking(from: stderrPipe.fileHandleForReading, into: stderrBuffer)

    let (stdoutData, outTrunc) = stdoutBuffer.snapshot()
    let (stderrData, errTrunc) = stderrBuffer.snapshot()

    context.debugLogger?.log(
      "BashTool: captured stdout: \(stdoutData.count) bytes, stderr: \(stderrData.count) bytes, truncated: \(outTrunc || errTrunc)",
      category: "bash")

    let stdoutStr = String(data: stdoutData, encoding: .utf8) ?? ""
    let stderrStr = String(data: stderrData, encoding: .utf8) ?? ""

    var output = stdoutStr
    if !stderrStr.isEmpty {
      if !output.isEmpty { output += "\n" }
      output += "[stderr]\n" + stderrStr
    }
    if outTrunc || errTrunc {
      output += "\n[output truncated at \(maxOutputBytes) bytes]"
    }

    // 淨化終端機逸出序列（保留 ANSI 顏色與樣式序列）
    let sanitized = TerminalOutputSanitizer.sanitize(output)
    var trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)

    // 若輸出包含 ANSI 顏色但結尾未重設，補上重設碼防止終端機文字顏色溢出污染
    if trimmed.contains("\u{001B}[") && !trimmed.hasSuffix("\u{001B}[0m")
      && !trimmed.hasSuffix("\u{001B}[m")
    {
      trimmed += "\u{001B}[0m"
    }

    // 檢測是否遭遇 macOS 核心禁止的巢狀 Seatbelt 沙盒碰撞 (sandbox_apply: Operation not permitted)
    if exitCode != 0 && trimmed.contains("sandbox_apply") {
      let diagnosticHint = """

        [Perch Sandbox Diagnostic]
        Detected nested sandbox collision (macOS kernel prohibits nested sandbox_apply).
        If running build, test, or browser tools that manage their own internal sandbox, please disable their inner sandbox:
        - Swift: pass `--disable-sandbox` (e.g. `swift build --disable-sandbox`, `swift test --disable-sandbox`)
        - Bazel: pass `--spawn_strategy=local`
        - Chromium / Puppeteer / Playwright: pass `--no-sandbox`
        - Nix: pass `--no-sandbox`
        """
      trimmed += diagnosticHint
    }

    if didTimeout {
      return .failure(
        "Command timed out after \(timeoutSeconds)s\(trimmed.isEmpty ? "" : "\n" + trimmed)")
    }

    if exitCode == 0 {
      return .success(trimmed)
    } else {
      return .failure(
        "Command exited with code \(exitCode)\(trimmed.isEmpty ? "" : "\n" + trimmed)"
      )
    }
  }

  /// 收集指定 rootPid 下所有的子孫行程 PID（包含已自行建立獨立 Process Group 的子行程）
  private static func collectDescendantPids(of rootPid: pid_t) -> [pid_t] {
    guard rootPid > 0 else { return [] }
    #if canImport(Darwin)
      var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
      var size: Int = 0
      guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
      let count = (size + MemoryLayout<kinfo_proc>.stride) / MemoryLayout<kinfo_proc>.stride
      var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
      var actualSize = procs.count * MemoryLayout<kinfo_proc>.stride
      guard sysctl(&mib, 4, &procs, &actualSize, nil, 0) == 0 else { return [] }
      let actualCount = actualSize / MemoryLayout<kinfo_proc>.stride

      var childrenMap: [pid_t: [pid_t]] = [:]
      for i in 0..<actualCount {
        let pid = procs[i].kp_proc.p_pid
        let ppid = procs[i].kp_eproc.e_ppid
        if pid > 0 && ppid > 0 && pid != ppid {
          childrenMap[ppid, default: []].append(pid)
        }

      }

      var result: [pid_t] = []
      var queue: [pid_t] = [rootPid]
      var visited: Set<pid_t> = [rootPid]
      var head = 0
      while head < queue.count {
        let current = queue[head]
        head += 1
        if let kids = childrenMap[current] {
          for kid in kids where !visited.contains(kid) {
            visited.insert(kid)
            result.append(kid)
            queue.append(kid)
          }
        }
      }
      return result
    #else
      return []
    #endif
  }

  /// 在 Linux 上找出仍持有指定 Pipe read 端對應寫入端的行程。
  /// 主行程退出後，背景子行程可能已被 reparent，不能再透過父子樹找到；此方法用 /proc 管線端點定位它們。
  private static func collectPipeHoldingPids(
    of pipeHandles: [FileHandle]
  ) -> [pid_t] {
    #if canImport(Glibc)
      let fileManager = FileManager.default
      var pipeTargets = Set<String>()
      for handle in pipeHandles {
        let fdPath = "/proc/self/fd/\(handle.fileDescriptor)"
        if let target = try? fileManager.destinationOfSymbolicLink(atPath: fdPath),
          target.hasPrefix("pipe:")
        {
          pipeTargets.insert(target)
        }
      }
      guard !pipeTargets.isEmpty,
        let entries = try? fileManager.contentsOfDirectory(atPath: "/proc")
      else {
        return []
      }

      var result = Set<pid_t>()
      for entry in entries {
        guard let pid = pid_t(entry), pid > 1 else { continue }
        let fdDirectory = "/proc/\(pid)/fd"
        guard let fds = try? fileManager.contentsOfDirectory(atPath: fdDirectory) else { continue }
        for fd in fds {
          let fdPath = "\(fdDirectory)/\(fd)"
          if let target = try? fileManager.destinationOfSymbolicLink(atPath: fdPath),
            pipeTargets.contains(target)
          {
            result.insert(pid)
            break
          }
        }
      }
      return Array(result)
    #else
      return []
    #endif
  }

  /// 對一組 PIDs 與其各自所屬的 Process Group 發送訊號
  private static func killPidsAndProcessGroups(pids: [pid_t], signal: Int32) {
    let myPgrp = getpgrp()
    let myPid = getpid()
    var signaledGroups: Set<pid_t> = []
    for pid in pids where pid > 1 && pid != myPid {
      let pgid = getpgid(pid)
      if pgid > 1 && pgid != myPgrp && !signaledGroups.contains(pgid) {
        signaledGroups.insert(pgid)
        kill(-pgid, signal)
      }
      if pid != myPgrp && !signaledGroups.contains(pid) {
        signaledGroups.insert(pid)
        kill(-pid, signal)
      }
      kill(pid, signal)
    }
  }

  /// 完整終止主行程與其下所有子孫行程樹（先 SIGTERM 後 SIGKILL）
  private static func terminateProcessTree(rootPid: pid_t, process: Process) {
    let allPids = [rootPid] + collectDescendantPids(of: rootPid)
    killPidsAndProcessGroups(pids: allPids, signal: SIGTERM)
    process.terminate()
    usleep(50_000)
    let secondPassPids = Array(Set(allPids + collectDescendantPids(of: rootPid)))
    killPidsAndProcessGroups(pids: secondPassPids, signal: SIGKILL)
  }

  /// 非同步讀取 Pipe 緩衝區，避免 >64KB Buffer 死結並限制最大輸出上限防 DoS
  private final class PipeBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var _truncated = false
    let limit: Int

    var truncated: Bool {
      lock.withLock { _truncated }
    }

    init(limit: Int) {
      self.limit = limit
    }

    func append(_ chunk: Data) {
      lock.withLock {
        guard !_truncated else { return }
        let remaining = limit - data.count
        if chunk.count <= remaining {
          data.append(chunk)
        } else {
          if remaining > 0 {
            data.append(chunk.prefix(remaining))
          }
          _truncated = true
        }
      }
    }

    func snapshot() -> (Data, Bool) {
      lock.withLock { (data, _truncated) }
    }
  }

  /// 以非阻塞 (O_NONBLOCK) 方式讀取 Pipe 中目前已緩衝的殘餘資料並關閉讀取端，避免 readDataToEndOfFile 無限期阻塞
  private static func drainNonBlocking(from handle: FileHandle, into buffer: PipeBuffer) {
    let fd = handle.fileDescriptor
    guard fd >= 0 else { return }
    let flags = fcntl(fd, F_GETFL)
    if flags != -1 {
      _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }
    var temp = [UInt8](repeating: 0, count: 16 * 1024)
    while !buffer.truncated {
      let n = read(fd, &temp, temp.count)
      if n > 0 {
        buffer.append(Data(temp[0..<n]))
      } else {
        break
      }
    }
    try? handle.close()
  }
}
