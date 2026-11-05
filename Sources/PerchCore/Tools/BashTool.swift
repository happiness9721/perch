import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

/// I4: 過濾工具輸出中的危險終端機控制序列（如 OSC 52 剪貼簿注入、畫面覆寫 CSI 控制碼與原始控制字元）
public enum TerminalOutputSanitizer {
  public static func sanitize(_ input: String) -> String {
    guard !input.isEmpty else { return input }
    var out = ""
    out.reserveCapacity(input.count)

    let scalars = Array(input.unicodeScalars)
    var i = 0
    while i < scalars.count {
      let s = scalars[i]
      // ESC (0x1B) 或 C1 CSI (0x9B) / OSC (0x9D)
      if s.value == 0x1B {
        i += 1
        guard i < scalars.count else { break }
        let next = scalars[i]
        if next == "[" {
          // CSI sequence: ESC [ ... final byte (0x40..0x7E)
          i += 1
          while i < scalars.count {
            let v = scalars[i].value
            i += 1
            if v >= 0x40 && v <= 0x7E { break }
          }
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

  /// C3: 建立最小化、經過淨化的環境變數白名單，徹底移除 API Keys、SSH_AUTH_SOCK 等宿主機敏感資訊
  public static func sanitizedEnvironment(for workspaceURL: URL) -> [String: String] {
    let wsPath = workspaceURL.standardizedFileURL.path
    let tmpDir = ProcessInfo.processInfo.environment["TMPDIR"] ?? wsPath
    var env: [String: String] = [
      "PATH": "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin",
      "HOME": wsPath,
      "TMPDIR": tmpDir,
      "LANG": "en_US.UTF-8",
      "LC_ALL": "en_US.UTF-8",
      "TERM": "dumb",
    ]

    let hostEnv = ProcessInfo.processInfo.environment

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

    // C6: Fail-closed — 若 SandboxProvider 未強制啟用 OS 沙盒，且未明確授權無沙盒執行，立即拋出安全錯誤
    if !context.sandboxProvider.isEnforced && !context.allowUnsandboxedExecution {
      throw SecurityError.sandboxUnavailable(
        reason:
          "Provider '\(context.sandboxProvider.name)' does not enforce OS-level isolation and allowUnsandboxedExecution is false"
      )
    }

    let sandboxed = try context.sandboxProvider.wrapCommand(
      command, workspaceURL: context.workspaceURL)

    let process = Process()
    process.executableURL = sandboxed.executableURL
    process.arguments = sandboxed.arguments
    process.currentDirectoryURL = context.workspaceURL

    // C3: 強制淨化環境變數
    process.environment = Self.sanitizedEnvironment(for: context.workspaceURL)

    // M3: 將 standardInput 綁定至 /dev/null，防止背景行程搶讀使用者終端機輸入
    if let devNull = FileHandle(forReadingAtPath: "/dev/null") {
      process.standardInput = devNull
    }

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    // M4: 非同步讀取 Pipe 避免 >64KB Buffer 死結，並限制最大輸出上限防 DoS
    final class PipeBuffer: @unchecked Sendable {
      private let lock = NSLock()
      private var data = Data()
      private(set) var truncated = false
      let limit: Int

      init(limit: Int) {
        self.limit = limit
      }

      func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !truncated else { return }
        let remaining = limit - data.count
        if chunk.count <= remaining {
          data.append(chunk)
        } else {
          if remaining > 0 {
            data.append(chunk.prefix(remaining))
          }
          truncated = true
        }
      }

      func snapshot() -> (Data, Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (data, truncated)
      }
    }

    let stdoutBuffer = PipeBuffer(limit: maxOutputBytes)
    let stderrBuffer = PipeBuffer(limit: maxOutputBytes)

    stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if !chunk.isEmpty {
        stdoutBuffer.append(chunk)
      }
    }
    stderrPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if !chunk.isEmpty {
        stderrBuffer.append(chunk)
      }
    }

    try process.run()
    let childPid = process.processIdentifier

    // 嘗試將子行程放入獨立 Process Group，以便逾時或結束時清理整個行程樹 (M4 / H6)
    setpgid(childPid, childPid)

    let deadline = Date().addingTimeInterval(timeoutSeconds)
    var didTimeout = false

    while process.isRunning {
      // M7: 支援取消 — 當任務被使用者透過 ESC 中斷時，立即終止子行程並拋出 CancellationError
      if Task.isCancelled {
        kill(-childPid, SIGTERM)
        process.terminate()
        usleep(50_000)
        kill(-childPid, SIGKILL)
        kill(childPid, SIGKILL)
        throw CancellationError()
      }

      if Date() >= deadline {
        didTimeout = true
        // 先對整個 Process Group 與主行程發送 SIGTERM，再發送 SIGKILL
        kill(-childPid, SIGTERM)
        process.terminate()
        usleep(50_000)
        kill(-childPid, SIGKILL)
        kill(childPid, SIGKILL)
        break
      }
      try await Task.sleep(nanoseconds: 10_000_000)  // 10ms
    }

    process.waitUntilExit()
    // 確保遺留的背景子行程一併被清理
    kill(-childPid, SIGKILL)

    stdoutPipe.fileHandleForReading.readabilityHandler = nil
    stderrPipe.fileHandleForReading.readabilityHandler = nil

    let restOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    if !restOut.isEmpty { stdoutBuffer.append(restOut) }
    let restErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
    if !restErr.isEmpty { stderrBuffer.append(restErr) }

    let (stdoutData, outTrunc) = stdoutBuffer.snapshot()
    let (stderrData, errTrunc) = stderrBuffer.snapshot()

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

    // I4: 淨化終端機逸出序列
    let sanitized = TerminalOutputSanitizer.sanitize(output)
    var trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)

    // 檢測是否遭遇 macOS 核心禁止的巢狀 Seatbelt 沙盒碰撞 (sandbox_apply: Operation not permitted)
    if process.terminationStatus != 0 && trimmed.contains("sandbox_apply") {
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

    if process.terminationStatus == 0 {
      return .success(trimmed)
    } else {
      return .failure(
        "Command exited with code \(process.terminationStatus)\(trimmed.isEmpty ? "" : "\n" + trimmed)"
      )
    }
  }
}
