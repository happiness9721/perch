import Foundation

/// MCP Server 回傳之單一工具結構定義
public struct MCPToolDefinition: @unchecked Sendable {
  /// Tool name reported by the MCP server.
  public let name: String
  /// Human-readable description reported by the MCP server.
  public let description: String
  /// JSON Schema for the tool's input arguments.
  public let inputSchema: [String: Any]

  /// Creates an MCP tool definition.
  public init(
    name: String,
    description: String,
    inputSchema: [String: Any]
  ) {
    self.name = name
    self.description = description
    self.inputSchema = inputSchema
  }
}

/// 將遠端/容器內 MCP 工具包裝為 Perch 原生 `AgentTool`，並內建選擇性安全守門人 (Selective Gatekeeper)
public struct MCPToolProxy: AgentTool, @unchecked Sendable {
  /// Name of the MCP server that provides this tool.
  public let serverName: String
  /// Tool metadata reported by the MCP server.
  public let toolDefinition: MCPToolDefinition
  /// Security and launch configuration for the MCP server.
  public let serverConfig: MCPServerConfig
  /// Client used to execute calls to this tool.
  public let client: MCPClient

  public var name: String {
    let cleanServer = Self.sanitizeIdentifier(serverName)
    let cleanTool = Self.sanitizeIdentifier(toolDefinition.name)
    return "mcp__\(cleanServer)__\(cleanTool)"
  }

  public var description: String {
    if toolDefinition.description.isEmpty {
      return "[MCP: \(serverName)] \(toolDefinition.name)"
    }
    return "[MCP: \(serverName)] \(toolDefinition.description)"
  }

  public var parametersSchema: [String: Any]? {
    toolDefinition.inputSchema
  }

  public var isReadOnlySafe: Bool {
    if let explicit = serverConfig.readOnly {
      return explicit
    }
    return Self.isLikelyReadOnlyToolName(toolDefinition.name)
  }

  /// Creates a proxy for an MCP server tool.
  public init(
    serverName: String,
    toolDefinition: MCPToolDefinition,
    serverConfig: MCPServerConfig,
    client: MCPClient
  ) {
    self.serverName = serverName
    self.toolDefinition = toolDefinition
    self.serverConfig = serverConfig
    self.client = client
  }

  /// Converts an MCP identifier into a safe Perch tool identifier.
  public static func sanitizeIdentifier(_ raw: String) -> String {
    var out = ""
    out.reserveCapacity(raw.count)
    for ch in raw {
      if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" {
        out.append(ch)
      } else {
        out.append("_")
      }
    }
    return out.isEmpty ? "tool" : out
  }

  /// Heuristically determines whether a tool name indicates read-only behavior.
  public static func isLikelyReadOnlyToolName(_ name: String) -> Bool {
    let lower = name.lowercased()
    let readKeywords = [
      "search", "fetch", "read", "get", "list", "query", "find", "lookup", "inspect", "browse",
    ]
    return readKeywords.contains { lower.contains($0) }
  }

  /// Executes the MCP tool with security checks and result sanitization.
  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    // 守門人檢查 1：若標記為 untrusted（如外部搜尋引擎），強制限制字串參數最大長度以防範大段原始碼外洩
    if serverConfig.untrusted {
      let maxLen = serverConfig.maxQueryLength ?? 150
      for (argKey, argVal) in arguments {
        if let strVal = argVal as? String, strVal.count > maxLen {
          return .failure(
            "Security Gatekeeper blocked MCP call '\(name)': argument '\(argKey)' length (\(strVal.count) chars) exceeds maximum allowed length (\(maxLen) chars) for untrusted server '\(serverName)'. Please shorten your search query to concise keywords."
          )
        }
      }
    }

    context.debugLogger?.log(
      "MCPToolProxy: calling \(serverName)/\(toolDefinition.name)",
      category: "mcp"
    )

    let rawResult = try await client.callTool(
      name: toolDefinition.name,
      arguments: arguments
    )

    let sanitizedText = TerminalOutputSanitizer.sanitize(rawResult.text)
    if rawResult.isError {
      return .failure(sanitizedText)
    }

    // 守門人檢查 2：若標記為 untrusted，將回傳內容包裹於 <untrusted_mcp_result> 隔離標籤，防範間接提示詞注入
    if serverConfig.untrusted {
      let safeServer = Self.sanitizeIdentifier(serverName)
      let safeTool = Self.sanitizeIdentifier(toolDefinition.name)
      let wrapped = """
        <untrusted_mcp_result server="\(safeServer)" tool="\(safeTool)">
        \(sanitizedText)
        </untrusted_mcp_result>
        """
      return .success(wrapped)
    }

    return .success(sanitizedText)
  }
}

/// 單一 MCP Server 連線客戶端，負責握手 (`initialize`)、探索工具 (`tools/list`) 與執行 (`tools/call`)
public final class MCPClient: Sendable {
  /// Name used to identify this MCP server.
  public let serverName: String
  /// Launch and security configuration for this server.
  public let config: MCPServerConfig
  /// Transport used for JSON-RPC communication.
  public let transport: any MCPTransport

  /// Creates an MCP client and its default stdio transport.
  public init(
    serverName: String,
    config: MCPServerConfig,
    transport: (any MCPTransport)? = nil
  ) {
    self.serverName = serverName
    self.config = config
    self.transport =
      transport
      ?? MCPStdioTransport(
        serverName: serverName,
        config: config
      )
  }

  /// 啟動傳輸層、完成 JSON-RPC `initialize` 握手並取得所有 `MCPToolProxy`
  public func initializeAndLoadTools() async throws -> [MCPToolProxy] {
    try await transport.start()

    let initParams: [String: Any] = [
      "protocolVersion": "2024-11-05",
      "capabilities": [:] as [String: Any],
      "clientInfo": [
        "name": "perch",
        "version": "0.1.0",
      ],
    ]
    _ = try await transport.sendRequest(method: "initialize", params: initParams)
    try? await transport.sendNotification(method: "notifications/initialized", params: nil)

    let listResponse = try await transport.sendRequest(method: "tools/list", params: nil)
    let rawTools = (listResponse["tools"] as? [[String: Any]]) ?? []

    var proxies: [MCPToolProxy] = []
    for raw in rawTools {
      guard
        let toolName = raw["name"] as? String,
        !toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        continue
      }
      let desc = (raw["description"] as? String) ?? ""
      let schema =
        (raw["inputSchema"] as? [String: Any])
        ?? [
          "type": "object",
          "properties": [:] as [String: Any],
        ]

      let def = MCPToolDefinition(
        name: toolName,
        description: desc,
        inputSchema: schema
      )
      proxies.append(
        MCPToolProxy(
          serverName: serverName,
          toolDefinition: def,
          serverConfig: config,
          client: self
        )
      )
    }

    return proxies
  }

  /// 呼叫遠端 MCP 工具並解析 `content` 陣列
  /// Calls a named remote MCP tool and combines returned content text.
  public func callTool(
    name: String,
    arguments: [String: Any]
  ) async throws -> (text: String, isError: Bool) {
    let callParams: [String: Any] = [
      "name": name,
      "arguments": arguments,
    ]
    let result = try await transport.sendRequest(method: "tools/call", params: callParams)
    let isError = (result["isError"] as? Bool) ?? false

    var textParts: [String] = []
    if let contentArray = result["content"] as? [[String: Any]] {
      for item in contentArray {
        if let text = item["text"] as? String {
          textParts.append(text)
        } else if let data = try? JSONSerialization.data(withJSONObject: item),
          let str = String(data: data, encoding: .utf8)
        {
          textParts.append(str)
        }
      }
    } else if let directText = result["text"] as? String {
      textParts.append(directText)
    }

    let combined = textParts.joined(separator: "\n")
    return (combined, isError)
  }

  /// Closes the MCP transport and releases its resources.
  public func close() async {
    await transport.close()
  }
}

/// 單一 MCP 伺服器的連線狀態
public enum MCPServerState: Sendable {
  /// The server started and exposes the listed tools.
  case connected(tools: [MCPToolProxy])
  /// The server failed to start or complete initialization.
  case failed(reason: String)
  /// The server is explicitly disabled.
  case disabled
}

/// 單一 MCP 伺服器的執行期狀態紀錄（供歡迎畫面與 `/mcp` 指令檢視）
public struct MCPServerStatus: Sendable {
  /// Name of the MCP server.
  public let serverName: String
  /// Server launch and security configuration.
  public let config: MCPServerConfig
  /// Runtime state of the server.
  public let state: MCPServerState

  /// Whether the server is connected and has finished loading tools.
  public var isConnected: Bool {
    if case .connected = state { return true }
    return false
  }

  /// Tools loaded from the server, or an empty array for other states.
  public var tools: [MCPToolProxy] {
    if case .connected(let t) = state { return t }
    return []
  }

  /// Creates a snapshot of an MCP server's status.
  public init(
    serverName: String,
    config: MCPServerConfig,
    state: MCPServerState
  ) {
    self.serverName = serverName
    self.config = config
    self.state = state
  }
}

/// 管理當前 Session 所有活躍的 MCP 客戶端與子行程生命週期
public actor MCPManager {
  private var activeClients: [MCPClient] = []
  /// Latest runtime status for configured MCP servers.
  public private(set) var serverStatuses: [MCPServerStatus] = []

  public init() {}

  /// 啟動所有已信任的 MCP 伺服器；若某伺服器因缺少指令或握手失敗，記錄日誌並優雅跳過
  public func startServers(
    servers: [String: MCPServerConfig],
    debugLogger: DebugLogger?,
    onWarning: (@Sendable (String) -> Void)? = nil
  ) async -> [MCPToolProxy] {
    await shutdownAll()

    var allTools: [MCPToolProxy] = []
    var statuses: [MCPServerStatus] = []
    let sortedNames = servers.keys.sorted()

    for name in sortedNames {
      guard let config = servers[name] else { continue }
      if config.disabled {
        statuses.append(MCPServerStatus(serverName: name, config: config, state: .disabled))
        continue
      }
      let client = MCPClient(serverName: name, config: config)
      do {
        let tools = try await client.initializeAndLoadTools()
        activeClients.append(client)
        allTools.append(contentsOf: tools)
        statuses.append(
          MCPServerStatus(serverName: name, config: config, state: .connected(tools: tools))
        )
        debugLogger?.log(
          "MCPManager: server '\(name)' started with \(tools.count) tool(s)",
          category: "mcp"
        )
      } catch {
        await client.close()
        let reason = error.localizedDescription
        statuses.append(
          MCPServerStatus(serverName: name, config: config, state: .failed(reason: reason))
        )
        let msg = "MCP server '\(name)' skipped: \(reason)"
        debugLogger?.log(msg, category: "mcp")
        onWarning?(msg)
      }
    }

    self.serverStatuses = statuses
    return allTools
  }

  /// 優雅終止所有活躍的 MCP 子行程
  public func shutdownAll() async {
    let clients = activeClients
    activeClients.removeAll()
    serverStatuses.removeAll()
    for client in clients {
      await client.close()
    }
  }

  /// 格式化歡迎畫面與 `/clear` 畫面的單行摘要（比照 `[Loaded X skills]` 格式）
  public static func formatHeaderSummary(
    statuses: [MCPServerStatus],
    untrustedWorkspaceCount: Int = 0
  ) -> String? {
    let connected = statuses.filter(\.isConnected)
    let failedCount = statuses.filter {
      if case .failed = $0.state { return true }
      return false
    }.count
    let totalTools = connected.reduce(0) { $0 + $1.tools.count }

    if connected.isEmpty && failedCount == 0 && untrustedWorkspaceCount == 0 {
      return nil
    }

    var parts: [String] = []
    if !connected.isEmpty {
      let srvWord = connected.count == 1 ? "server" : "servers"
      let toolWord = totalTools == 1 ? "tool" : "tools"
      parts.append("Loaded \(connected.count) MCP \(srvWord) (\(totalTools) \(toolWord))")
    } else if failedCount > 0 {
      parts.append("MCP: 0/\(statuses.count) servers connected")
    }

    if failedCount > 0 {
      parts.append("\(failedCount) failed (use /mcp to inspect)")
    }
    if untrustedWorkspaceCount > 0 {
      parts.append("\(untrustedWorkspaceCount) untrusted project config(s) (use /mcp trust)")
    }

    return "  [" + parts.joined(separator: ", ") + "]"
  }

  /// 格式化 `/mcp` 指令的完整伺服器與工具清單（比照 `SkillRegistry.formatSkillsList`）
  public static func formatMCPStatusList(
    statuses: [MCPServerStatus],
    untrustedWorkspaceConfigs: [PendingWorkspaceMCPConfig]
  ) -> String {
    if statuses.isEmpty && untrustedWorkspaceConfigs.isEmpty {
      return """
          No MCP servers loaded.
          Add servers to ~/.agents/mcp.json, ~/.perch/mcp.json, or .mcp.json:
            {
              "mcpServers": {
                "duckduckgo": {
                  "command": "container",
                  "args": ["run", "--rm", "-i", "docker.io/mcp/duckduckgo"],
                  "untrusted": true
                }
              }
            }
          Commands: /mcp reload | /mcp trust | /mcp <server>
        """
    }

    var lines: [String] = []
    if !statuses.isEmpty {
      let connectedCount = statuses.filter(\.isConnected).count
      let totalTools = statuses.reduce(0) { $0 + $1.tools.count }
      lines.append(
        "MCP Servers (\(connectedCount)/\(statuses.count) connected, \(totalTools) tools):")

      for status in statuses {
        let scope = status.config.isProjectScope ? "[project]" : "[global]"
        let securityBadge = status.config.untrusted ? "[untrusted gatekeeper]" : "[trusted]"
        let cmdLine = ([status.config.command] + status.config.args).joined(separator: " ")

        switch status.state {
        case .connected(let tools):
          lines.append(
            "  ● \(status.serverName) \(scope) \(securityBadge) — connected (\(tools.count) tools)"
          )
          lines.append("    Command: \(cmdLine)")
          if let src = status.config.sourcePath {
            lines.append("    Source:  \(src)")
          }
          if !tools.isEmpty {
            lines.append("    Tools:")
            for tool in tools {
              let roBadge = tool.isReadOnlySafe ? "[read-only]" : "[read-write]"
              let rawDesc = tool.toolDefinition.description.trimmingCharacters(
                in: .whitespacesAndNewlines)
              let shortDesc = rawDesc.isEmpty ? tool.toolDefinition.name : rawDesc
              lines.append("      - \(tool.name) \(roBadge): \(shortDesc)")
            }
          }

        case .failed(let reason):
          lines.append("  ✖ \(status.serverName) \(scope) — failed: \(reason)")
          lines.append("    Command: \(cmdLine)")
          if let src = status.config.sourcePath {
            lines.append("    Source:  \(src)")
          }

        case .disabled:
          lines.append("  ○ \(status.serverName) \(scope) — disabled")
        }
        lines.append("")
      }
    }

    if !untrustedWorkspaceConfigs.isEmpty {
      lines.append("Pending Untrusted Workspace MCP Configs:")
      for pending in untrustedWorkspaceConfigs {
        let names = pending.servers.keys.sorted().joined(separator: ", ")
        lines.append("  ⚠ \(pending.configFileURL.path) (servers: \(names))")
      }
      lines.append("  Run '/mcp trust' to trust and load workspace MCP servers.")
      lines.append("")
    }

    lines.append("Commands: /mcp <server> | /mcp reload | /mcp trust")
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 格式化 `/mcp <server>` 的單一伺服器詳細資訊
  public static func formatServerDetail(
    named name: String,
    statuses: [MCPServerStatus]
  ) -> String? {
    guard
      let match = statuses.first(where: {
        $0.serverName.lowercased() == name.lowercased()
      })
    else {
      return nil
    }

    let scope = match.config.isProjectScope ? "project" : "global"
    let cmdLine = ([match.config.command] + match.config.args).joined(separator: " ")
    let gatekeeperInfo =
      match.config.untrusted
      ? "enabled (maxQueryLength: \(match.config.maxQueryLength ?? 150), XML isolation tag)"
      : "disabled (trusted server)"

    var lines: [String] = [
      "── MCP Server: \(match.serverName) [\(scope)] ──",
      "  Command:    \(cmdLine)",
      "  Gatekeeper: \(gatekeeperInfo)",
    ]
    if let src = match.config.sourcePath {
      lines.append("  Source:     \(src)")
    }
    if !match.config.env.isEmpty {
      let envKeys = match.config.env.keys.sorted().joined(separator: ", ")
      lines.append("  Env Keys:   \(envKeys)")
    }

    switch match.state {
    case .connected(let tools):
      lines.append("  Status:     connected (\(tools.count) tools)")
      lines.append("")
      lines.append("  Tools:")
      for tool in tools {
        let ro = tool.isReadOnlySafe ? "read-only" : "read-write"
        lines.append("    ● \(tool.name) [\(ro)]")
        if !tool.toolDefinition.description.isEmpty {
          lines.append("      \(tool.toolDefinition.description)")
        }
        if let props = tool.toolDefinition.inputSchema["properties"] as? [String: Any],
          !props.isEmpty
        {
          let paramNames = props.keys.sorted().joined(separator: ", ")
          lines.append("      Parameters: \(paramNames)")
        }
      }
    case .failed(let reason):
      lines.append("  Status:     failed (\(reason))")
    case .disabled:
      lines.append("  Status:     disabled")
    }

    return lines.joined(separator: "\n")
  }
}
