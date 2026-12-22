import Foundation

/// 單一 MCP Server 的啟動與安全策略配置
public struct MCPServerConfig: Sendable, Equatable, Codable {
  /// Executable or command used to start the MCP server.
  public var command: String
  /// Arguments passed to the MCP server command.
  public var args: [String]
  /// Environment variables supplied to the MCP server process.
  public var env: [String: String]
  /// 是否為外部/不受信任之資料源（例如網際網路搜尋）。
  /// 當設為 `true` 時，Perch 守門人會強制檢查輸入長度上限並將輸出包裹於 `<untrusted_mcp_result>` 標籤。
  public var untrusted: Bool
  /// 當 `untrusted == true` 時，限制單一字串參數的最大字元數（預設 150），防範大量原始碼透過搜尋字串外洩。
  public var maxQueryLength: Int?
  /// 是否允許在 `/ask` 唯讀模式下呼叫此伺服器的工具（若未指定，預設依據工具名稱自動判斷）。
  public var readOnly: Bool?
  /// 是否停用此伺服器
  public var disabled: Bool
  /// 設定檔來源路徑（供 `/mcp` 指令檢視）
  public var sourcePath: String?
  /// 是否來自專案目錄範圍
  public var isProjectScope: Bool

  /// Creates an MCP server launch and security configuration.
  public init(
    command: String,
    args: [String] = [],
    env: [String: String] = [:],
    untrusted: Bool = false,
    maxQueryLength: Int? = nil,
    readOnly: Bool? = nil,
    disabled: Bool = false,
    sourcePath: String? = nil,
    isProjectScope: Bool = false
  ) {
    self.command = command
    self.args = args
    self.env = env
    self.untrusted = untrusted
    self.maxQueryLength = maxQueryLength
    self.readOnly = readOnly
    self.disabled = disabled
    self.sourcePath = sourcePath
    self.isProjectScope = isProjectScope
  }
}

/// 待使用者確認信任的專案級 MCP 設定檔資訊
public struct PendingWorkspaceMCPConfig: Sendable, Equatable {
  /// Project configuration file awaiting explicit trust.
  public let configFileURL: URL
  /// SHA-256 fingerprint of the configuration file.
  public let contentHash: String
  /// MCP servers declared by the configuration file.
  public let servers: [String: MCPServerConfig]

  /// Creates a pending workspace MCP configuration.
  public init(
    configFileURL: URL,
    contentHash: String,
    servers: [String: MCPServerConfig]
  ) {
    self.configFileURL = configFileURL
    self.contentHash = contentHash
    self.servers = servers
  }
}

/// MCP 設定載入結果，區分「已信任可直接啟動之伺服器」與「尚未信任之專案級設定」
public struct MCPConfigurationResolution: Sendable, Equatable {
  /// Trusted servers that are ready to start.
  public let trustedServers: [String: MCPServerConfig]
  /// Project configurations that still require trust.
  public let untrustedWorkspaceConfigs: [PendingWorkspaceMCPConfig]

  /// Creates a resolved MCP configuration.
  public init(
    trustedServers: [String: MCPServerConfig] = [:],
    untrustedWorkspaceConfigs: [PendingWorkspaceMCPConfig] = []
  ) {
    self.trustedServers = trustedServers
    self.untrustedWorkspaceConfigs = untrustedWorkspaceConfigs
  }
}

/// 管理 `~/.perch/trusted_mcp.json` 中的專案路徑與設定檔內容指紋 (SHA-256)
public enum MCPTrustStore {
  /// Resolves the persistent MCP trust store file location.
  public static func trustFileURL(customHomeURL: URL? = nil) -> URL {
    let home = customHomeURL ?? FileManager.default.homeDirectoryForCurrentUser
    return
      home
      .appendingPathComponent(".perch")
      .appendingPathComponent("trusted_mcp.json")
  }

  /// 讀取目前已信任的 `[設定檔標準化路徑 : SHA-256 內容指紋]`
  public static func loadTrustedHashes(customHomeURL: URL? = nil) -> [String: String] {
    let fileURL = trustFileURL(customHomeURL: customHomeURL)
    guard
      FileManager.default.fileExists(atPath: fileURL.path),
      let data = try? Data(contentsOf: fileURL),
      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let trusted = json["trustedConfigs"] as? [String: String]
    else {
      return [:]
    }
    return trusted
  }

  /// 檢查指定專案級設定檔是否已獲信任且內容未被竄改
  public static func isTrusted(
    configFileURL: URL,
    contentHash: String,
    customHomeURL: URL? = nil
  ) -> Bool {
    let canonicalKey = configFileURL.standardizedFileURL.resolvingSymlinksInPath().path
    let trustedMap = loadTrustedHashes(customHomeURL: customHomeURL)
    return trustedMap[canonicalKey] == contentHash
  }

  /// 將專案級 MCP 設定檔標記為信任，寫入路徑與對應的 SHA-256 雜湊指紋
  public static func trust(
    config: PendingWorkspaceMCPConfig,
    workspaceURL: URL,
    customHomeURL: URL? = nil
  ) throws {
    let fileURL = trustFileURL(customHomeURL: customHomeURL)
    let parentDir = fileURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: parentDir,
      withIntermediateDirectories: true
    )

    var trustedMap = loadTrustedHashes(customHomeURL: customHomeURL)
    let canonicalKey = config.configFileURL.standardizedFileURL.resolvingSymlinksInPath().path
    trustedMap[canonicalKey] = config.contentHash

    let payload: [String: Any] = [
      "trustedConfigs": trustedMap
    ]
    let data = try JSONSerialization.data(
      withJSONObject: payload,
      options: [.prettyPrinted, .sortedKeys]
    )
    try data.write(to: fileURL, options: .atomic)
  }

  /// 純 Swift 標準庫實作之 SHA-256 雜湊計算（零外部相依，跨 macOS 與 Linux 一致）
  public static func sha256Hex(_ data: Data) -> String {
    let k: [UInt32] = [
      0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5,
      0x3956_c25b, 0x59f1_11f1, 0x923f_82a4, 0xab1c_5ed5,
      0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3,
      0x72be_5d74, 0x80de_b1fe, 0x9bdc_06a7, 0xc19b_f174,
      0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc,
      0x2de9_2c6f, 0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da,
      0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7,
      0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967,
      0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc, 0x5338_0d13,
      0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85,
      0xa2bf_e8a1, 0xa81a_664b, 0xc24b_8b70, 0xc76c_51a3,
      0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070,
      0x19a4_c116, 0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5,
      0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
      0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208,
      0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7, 0xc671_78f2,
    ]

    var h0: UInt32 = 0x6a09_e667
    var h1: UInt32 = 0xbb67_ae85
    var h2: UInt32 = 0x3c6e_f372
    var h3: UInt32 = 0xa54f_f53a
    var h4: UInt32 = 0x510e_527f
    var h5: UInt32 = 0x9b05_688c
    var h6: UInt32 = 0x1f83_d9ab
    var h7: UInt32 = 0x5be0_cd19

    var message = [UInt8](data)
    let bitLen = UInt64(message.count) * 8
    message.append(0x80)
    while (message.count % 64) != 56 {
      message.append(0x00)
    }
    for shift in stride(from: 56, through: 0, by: -8) {
      message.append(UInt8((bitLen >> UInt64(shift)) & 0xff))
    }

    @inline(__always)
    func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
      return (x >> n) | (x << (32 - n))
    }

    var w = [UInt32](repeating: 0, count: 64)
    for chunkStart in stride(from: 0, to: message.count, by: 64) {
      for i in 0..<16 {
        let idx = chunkStart + i * 4
        w[i] =
          (UInt32(message[idx]) << 24)
          | (UInt32(message[idx + 1]) << 16)
          | (UInt32(message[idx + 2]) << 8)
          | UInt32(message[idx + 3])
      }
      for i in 16..<64 {
        let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
        let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
        w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
      }

      var a = h0
      var b = h1
      var c = h2
      var d = h3
      var e = h4
      var f = h5
      var g = h6
      var h = h7

      for i in 0..<64 {
        let sigma1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
        let ch = (e & f) ^ ((~e) & g)
        let temp1 = h &+ sigma1 &+ ch &+ k[i] &+ w[i]
        let sigma0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
        let maj = (a & b) ^ (a & c) ^ (b & c)
        let temp2 = sigma0 &+ maj

        h = g
        g = f
        f = e
        e = d &+ temp1
        d = c
        c = b
        b = a
        a = temp1 &+ temp2
      }

      h0 = h0 &+ a
      h1 = h1 &+ b
      h2 = h2 &+ c
      h3 = h3 &+ d
      h4 = h4 &+ e
      h5 = h5 &+ f
      h6 = h6 &+ g
      h7 = h7 &+ h
    }

    let words = [h0, h1, h2, h3, h4, h5, h6, h7]
    return words.map { String(format: "%08x", $0) }.joined()
  }
}

/// 跨 Harness 探索與載入 MCP 設定 (`~/.agents/mcp.json`, `~/.perch/mcp.json`, `<Workspace>/.agents/mcp.json`, `<Workspace>/.mcp.json`)
public enum MCPConfigurationLoader {
  /// Loads trusted and pending MCP configurations for a workspace.
  public static func load(
    workspaceURL: URL? = nil,
    customHomeURL: URL? = nil
  ) -> MCPConfigurationResolution {
    let home = customHomeURL ?? FileManager.default.homeDirectoryForCurrentUser
    var trustedServers: [String: MCPServerConfig] = [:]
    var untrustedWorkspaceConfigs: [PendingWorkspaceMCPConfig] = []

    // 1. 全域信任路徑（位於使用者家目錄下，不受專案污染，預設直接信任）
    let globalCandidates: [(url: URL, allowTopLevel: Bool)] = [
      (home.appendingPathComponent(".agents/mcp.json"), true),
      (home.appendingPathComponent(".agents/settings.json"), false),
      (home.appendingPathComponent(".agent/mcp.json"), true),
      (home.appendingPathComponent(".agent/settings.json"), false),
      (home.appendingPathComponent(".perch/mcp.json"), true),
      (home.appendingPathComponent(".perch/agent/mcp.json"), true),
      (home.appendingPathComponent(".perch/agent/settings.json"), false),
      (home.appendingPathComponent(".perch/settings.json"), false),
    ]

    for candidate in globalCandidates {
      let url = candidate.url
      guard
        FileManager.default.fileExists(atPath: url.path),
        let data = try? Data(contentsOf: url),
        let parsed = parseServers(
          from: data,
          allowTopLevelEntries: candidate.allowTopLevel,
          sourcePath: url.path,
          isProjectScope: false
        )
      else {
        continue
      }
      for (name, server) in parsed where !server.disabled {
        if trustedServers[name] == nil {
          trustedServers[name] = server
        }
      }
    }

    // 2. 專案級路徑（必須通過 ~/.perch/trusted_mcp.json 的路徑 + 內容指紋驗證才可載入）
    if let ws = workspaceURL {
      let workspaceCandidates: [(url: URL, allowTopLevel: Bool)] = [
        (ws.appendingPathComponent(".agents/mcp.json"), true),
        (ws.appendingPathComponent(".agent/mcp.json"), true),
        (ws.appendingPathComponent(".mcp.json"), true),
      ]

      for candidate in workspaceCandidates {
        let url = candidate.url
        guard
          FileManager.default.fileExists(atPath: url.path),
          let data = try? Data(contentsOf: url),
          let parsed = parseServers(
            from: data,
            allowTopLevelEntries: candidate.allowTopLevel,
            sourcePath: url.path,
            isProjectScope: true
          )
        else {
          continue
        }

        let activeParsed = parsed.filter { !$0.value.disabled }
        guard !activeParsed.isEmpty else { continue }

        let contentHash = MCPTrustStore.sha256Hex(data)
        if MCPTrustStore.isTrusted(
          configFileURL: url,
          contentHash: contentHash,
          customHomeURL: home
        ) {
          for (name, server) in activeParsed {
            trustedServers[name] = server
          }
        } else {
          untrustedWorkspaceConfigs.append(
            PendingWorkspaceMCPConfig(
              configFileURL: url,
              contentHash: contentHash,
              servers: activeParsed
            )
          )
        }
      }
    }

    return MCPConfigurationResolution(
      trustedServers: trustedServers,
      untrustedWorkspaceConfigs: untrustedWorkspaceConfigs
    )
  }

  /// 解析 JSON 資料中的 MCP Server 區塊（相容 `mcpServers`、`servers` 以及專用 `mcp.json` 頂層字典）
  /// Parses MCP server entries from JSON configuration data.
  public static func parseServers(
    from data: Data,
    allowTopLevelEntries: Bool = true,
    sourcePath: String? = nil,
    isProjectScope: Bool = false
  ) -> [String: MCPServerConfig]? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return nil
    }

    let serversDict: [String: Any]
    if let explicitMCP = root["mcpServers"] as? [String: Any] {
      serversDict = explicitMCP
    } else if let explicitServers = root["servers"] as? [String: Any] {
      serversDict = explicitServers
    } else if allowTopLevelEntries {
      serversDict = root
    } else {
      return nil
    }

    var result: [String: MCPServerConfig] = [:]
    for (serverName, rawVal) in serversDict {
      guard
        let dict = rawVal as? [String: Any],
        let rawCommand = dict["command"] as? String
      else {
        continue
      }

      let trimmedCommand = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmedCommand.isEmpty else { continue }

      let rawArgs = (dict["args"] as? [String]) ?? []
      let finalCommand: String
      let finalArgs: [String]
      // 若使用者未填 args 而直接將參數寫在 command 內（例如 "container run --rm -i mcp/ddg"），自動拆解
      if rawArgs.isEmpty && trimmedCommand.contains(" ")
        && !FileManager.default.isExecutableFile(
          atPath: (trimmedCommand as NSString).expandingTildeInPath)
      {
        let parts =
          trimmedCommand
          .split(whereSeparator: { $0.isWhitespace })
          .map(String.init)
        finalCommand = parts.first ?? trimmedCommand
        finalArgs = Array(parts.dropFirst())
      } else {
        finalCommand = trimmedCommand
        finalArgs = rawArgs
      }

      var env: [String: String] = [:]
      if let rawEnv = dict["env"] as? [String: Any] {
        for (k, v) in rawEnv {
          if let str = v as? String {
            env[k] = str
          } else {
            env[k] = "\(v)"
          }
        }
      }

      let untrusted = (dict["untrusted"] as? Bool) ?? false
      let maxQueryLength = dict["maxQueryLength"] as? Int
      let readOnly = dict["readOnly"] as? Bool
      let disabled = (dict["disabled"] as? Bool) ?? false

      result[serverName] = MCPServerConfig(
        command: finalCommand,
        args: finalArgs,
        env: env,
        untrusted: untrusted,
        maxQueryLength: maxQueryLength,
        readOnly: readOnly,
        disabled: disabled,
        sourcePath: sourcePath,
        isProjectScope: isProjectScope
      )
    }

    return result.isEmpty ? nil : result
  }
}
