import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  @preconcurrency import Glibc
#endif

public enum MCPError: Error, LocalizedError, Sendable, Equatable {
  case executableNotFound(command: String)
  case processNotRunning(serverName: String)
  case invalidJSONRPCResponse(String)
  case rpcError(code: Int, message: String)
  case requestTimeout(method: String, seconds: TimeInterval)
  case transportClosed

  public var errorDescription: String? {
    switch self {
    case .executableNotFound(let cmd):
      return "MCP executable not found: '\(cmd)'"
    case .processNotRunning(let name):
      return "MCP server process is not running: '\(name)'"
    case .invalidJSONRPCResponse(let detail):
      return "Invalid MCP JSON-RPC response: \(detail)"
    case .rpcError(let code, let message):
      return "MCP RPC error (\(code)): \(message)"
    case .requestTimeout(let method, let seconds):
      return "MCP request '\(method)' timed out after \(Int(seconds))s"
    case .transportClosed:
      return "MCP transport closed"
    }
  }
}

/// MCP 雙向通訊抽象介面
public protocol MCPTransport: Sendable {
  func start() async throws
  func sendRequest(method: String, params: [String: Any]?) async throws -> [String: Any]
  func sendNotification(method: String, params: [String: Any]?) async throws
  func close() async
}

/// 純 Swift 標準庫 (`Foundation.Process` + `Pipe`) 實作之 Line-delimited JSON-RPC 2.0 Stdio 傳輸層
public final class MCPStdioTransport: MCPTransport, @unchecked Sendable {
  public let serverName: String
  public let config: MCPServerConfig
  public let timeoutSeconds: TimeInterval

  private let stateLock = NSLock()
  private var process: Process?
  private var stdinPipe: Pipe?
  private var stdoutPipe: Pipe?
  private var stderrPipe: Pipe?
  private var nextRequestId: Int = 1
  private var readBuffer = Data()
  private var pendingContinuations: [Int: CheckedContinuation<Data, Error>] = [:]
  private var isClosed: Bool = false

  public init(
    serverName: String,
    config: MCPServerConfig,
    timeoutSeconds: TimeInterval = 30.0
  ) {
    self.serverName = serverName
    self.config = config
    self.timeoutSeconds = timeoutSeconds
  }

  deinit {
    terminateProcessSync()
  }

  /// 建立經過安全淨化的 MCP 子行程環境變數（移除宿主機 API Keys、SSH_AUTH_SOCK 等機密）
  public static func sanitizedEnvironment(
    for config: MCPServerConfig,
    hostEnvironment: [String: String] = ProcessInfo.processInfo.environment
  ) -> [String: String] {
    var env: [String: String] = [
      "PATH":
        hostEnvironment["PATH"]
        ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
      "LANG": hostEnvironment["LANG"] ?? "en_US.UTF-8",
      "TERM": "dumb",
    ]

    // 僅白名單放行容器引擎 (apple/container, podman, docker) 與基礎系統執行所需之非機密變數
    let allowedHostKeys = [
      "HOME",
      "USER",
      "LOGNAME",
      "TMPDIR",
      "LC_ALL",
      "XDG_RUNTIME_DIR",
      "XDG_CONFIG_HOME",
      "XDG_CACHE_HOME",
      "XDG_DATA_HOME",
      "DOCKER_HOST",
      "DOCKER_CONFIG",
      "CONTAINER_HOST",
    ]
    for key in allowedHostKeys {
      if let val = hostEnvironment[key], !val.isEmpty {
        env[key] = val
      }
    }

    // 注入使用者於 mcp.json 該 Server 區塊中明確宣告之 env
    for (k, v) in config.env {
      env[k] = v
    }

    return env
  }

  /// 解析指令執行檔完整路徑；若找不到則回傳 nil 以供優雅降級
  public static func resolveExecutableURL(
    command: String,
    environment: [String: String]
  ) -> URL? {
    let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    let fm = FileManager.default
    if trimmed.contains("/") {
      let expanded = (trimmed as NSString).expandingTildeInPath
      if fm.isExecutableFile(atPath: expanded) {
        return URL(fileURLWithPath: expanded)
      }
      return nil
    }

    let pathValue =
      environment["PATH"]
      ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    let searchDirs = pathValue.split(separator: ":").map(String.init)
    for dir in searchDirs where !dir.isEmpty {
      let candidate = URL(fileURLWithPath: dir).appendingPathComponent(trimmed).path
      if fm.isExecutableFile(atPath: candidate) {
        return URL(fileURLWithPath: candidate)
      }
    }

    return nil
  }

  public func start() async throws {
    let env = Self.sanitizedEnvironment(for: config)
    guard let executableURL = Self.resolveExecutableURL(command: config.command, environment: env)
    else {
      throw MCPError.executableNotFound(command: config.command)
    }

    let setupResult: (Process, Pipe, Pipe, Pipe)? = stateLock.withLock {
      if process != nil {
        return nil
      }
      isClosed = false

      let proc = Process()
      proc.executableURL = executableURL
      proc.arguments = config.args
      proc.environment = env

      let inPipe = Pipe()
      let outPipe = Pipe()
      let errPipe = Pipe()
      proc.standardInput = inPipe
      proc.standardOutput = outPipe
      proc.standardError = errPipe

      self.process = proc
      self.stdinPipe = inPipe
      self.stdoutPipe = outPipe
      self.stderrPipe = errPipe
      return (proc, inPipe, outPipe, errPipe)
    }

    guard let (proc, _, outPipe, errPipe) = setupResult else {
      return
    }

    // 持續排空 stderr 防止緩衝區塞滿死結
    errPipe.fileHandleForReading.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
      }
    }

    outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        self?.handleEOF()
      } else {
        self?.handleIncomingStdout(chunk)
      }
    }

    proc.terminationHandler = { [weak self] _ in
      self?.handleEOF()
    }

    do {
      try proc.run()
    } catch {
      await close()
      throw error
    }
  }

  private func handleIncomingStdout(_ chunk: Data) {
    stateLock.lock()
    readBuffer.append(chunk)

    var completedLines: [(Int, CheckedContinuation<Data, Error>, Data)] = []
    let newlineByte = UInt8(ascii: "\n")

    while let newlineIndex = readBuffer.firstIndex(of: newlineByte) {
      let lineData = readBuffer.subdata(in: 0..<newlineIndex)
      readBuffer.removeSubrange(0...newlineIndex)

      let trimmedLine = lineData.drop { $0 == UInt8(ascii: "\r") || $0 == UInt8(ascii: " ") }
      if trimmedLine.isEmpty { continue }

      if let json = (try? JSONSerialization.jsonObject(with: Data(trimmedLine))) as? [String: Any],
        let id = Self.extractIntId(from: json["id"]),
        let cont = pendingContinuations.removeValue(forKey: id)
      {
        completedLines.append((id, cont, Data(trimmedLine)))
      }
    }
    stateLock.unlock()

    for (_, cont, data) in completedLines {
      cont.resume(returning: data)
    }
  }

  private static func extractIntId(from raw: Any?) -> Int? {
    if let i = raw as? Int { return i }
    if let num = raw as? NSNumber { return num.intValue }
    if let str = raw as? String, let i = Int(str) { return i }
    return nil
  }

  private func handleEOF() {
    stateLock.lock()
    let pending = Array(pendingContinuations.values)
    pendingContinuations.removeAll()
    stateLock.unlock()

    for cont in pending {
      cont.resume(throwing: MCPError.transportClosed)
    }
  }

  public func sendRequest(
    method: String,
    params: [String: Any]?
  ) async throws -> [String: Any] {
    let requestId: Int = try stateLock.withLock {
      guard !isClosed, let proc = process, proc.isRunning else {
        throw MCPError.processNotRunning(serverName: serverName)
      }
      let id = nextRequestId
      nextRequestId += 1
      return id
    }

    var payload: [String: Any] = [
      "jsonrpc": "2.0",
      "id": requestId,
      "method": method,
    ]
    if let params {
      payload["params"] = params
    }

    let serialized = try JSONSerialization.data(
      withJSONObject: payload, options: [.withoutEscapingSlashes])
    var frame = serialized
    frame.append(UInt8(ascii: "\n"))

    let timeoutNanos = UInt64(max(1.0, timeoutSeconds) * 1_000_000_000)
    let timeoutTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: timeoutNanos)
      guard !Task.isCancelled else { return }
      self?.failPendingRequest(
        id: requestId,
        error: MCPError.requestTimeout(method: method, seconds: self?.timeoutSeconds ?? 30.0)
      )
    }
    defer { timeoutTask.cancel() }

    let responseData: Data = try await withCheckedThrowingContinuation { continuation in
      stateLock.lock()
      if isClosed || process?.isRunning != true {
        stateLock.unlock()
        continuation.resume(throwing: MCPError.processNotRunning(serverName: serverName))
        return
      }
      pendingContinuations[requestId] = continuation
      let writer = stdinPipe?.fileHandleForWriting
      stateLock.unlock()

      do {
        try writer?.write(contentsOf: frame)
      } catch {
        failPendingRequest(id: requestId, error: error)
      }
    }

    guard
      let json = (try? JSONSerialization.jsonObject(with: responseData)) as? [String: Any]
    else {
      let rawStr = String(data: responseData, encoding: .utf8) ?? "<binary>"
      throw MCPError.invalidJSONRPCResponse(rawStr)
    }

    if let errDict = json["error"] as? [String: Any] {
      let code = (errDict["code"] as? Int) ?? -1
      let msg = (errDict["message"] as? String) ?? "Unknown MCP error"
      throw MCPError.rpcError(code: code, message: msg)
    }

    if let resultDict = json["result"] as? [String: Any] {
      return resultDict
    }

    return [:]
  }

  public func sendNotification(
    method: String,
    params: [String: Any]?
  ) async throws {
    let writer: FileHandle = try stateLock.withLock {
      guard !isClosed, let proc = process, proc.isRunning, let w = stdinPipe?.fileHandleForWriting
      else {
        throw MCPError.processNotRunning(serverName: serverName)
      }
      return w
    }

    var payload: [String: Any] = [
      "jsonrpc": "2.0",
      "method": method,
    ]
    if let params {
      payload["params"] = params
    }

    var frame = try JSONSerialization.data(
      withJSONObject: payload, options: [.withoutEscapingSlashes])
    frame.append(UInt8(ascii: "\n"))
    try writer.write(contentsOf: frame)
  }

  private func failPendingRequest(id: Int, error: Error) {
    stateLock.lock()
    let cont = pendingContinuations.removeValue(forKey: id)
    stateLock.unlock()
    cont?.resume(throwing: error)
  }

  public func close() async {
    terminateProcessSync()
  }

  private func terminateProcessSync() {
    stateLock.lock()
    isClosed = true
    let proc = process
    let inPipe = stdinPipe
    let outPipe = stdoutPipe
    let errPipe = stderrPipe
    let pending = Array(pendingContinuations.values)
    pendingContinuations.removeAll()
    process = nil
    stdinPipe = nil
    stdoutPipe = nil
    stderrPipe = nil
    stateLock.unlock()

    for cont in pending {
      cont.resume(throwing: MCPError.transportClosed)
    }

    outPipe?.fileHandleForReading.readabilityHandler = nil
    errPipe?.fileHandleForReading.readabilityHandler = nil
    try? inPipe?.fileHandleForWriting.close()

    guard let proc, proc.isRunning else { return }
    let pid = proc.processIdentifier
    proc.terminate()

    // 等待最多 200ms 讓子行程優雅退出，若仍未結束則送出 SIGKILL 杜絕孤兒容器行程
    for _ in 0..<20 {
      if !proc.isRunning { break }
      usleep(10_000)
    }
    if proc.isRunning && pid > 0 {
      kill(pid, SIGKILL)
    }
  }
}
