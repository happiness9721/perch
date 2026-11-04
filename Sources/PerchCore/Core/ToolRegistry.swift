import Foundation

public struct ToolRegistry: Sendable {
  private let toolMap: [String: any AgentTool]

  public var tools: [any AgentTool] {
    Array(toolMap.values)
  }

  public init(tools: [any AgentTool] = []) {
    var map: [String: any AgentTool] = [:]
    for tool in tools {
      map[tool.name] = tool
    }
    self.toolMap = map
  }

  public static func createDefault() -> ToolRegistry {
    ToolRegistry(tools: [
      ViewFileTool(),
      WriteFileTool(),
      ListDirTool(),
      BashTool(),
    ])
  }

  public func tool(named name: String) -> (any AgentTool)? {
    toolMap[name]
  }

  public func execute(
    toolName: String,
    arguments: [String: Any],
    context: ToolContext
  ) async throws -> ToolResult {
    guard let targetTool = tool(named: toolName) else {
      return .failure("Tool '\(toolName)' not found in registry.")
    }
    let rawResult = try await targetTool.execute(arguments: arguments, context: context)
    return rawResult.truncated()
  }
}
