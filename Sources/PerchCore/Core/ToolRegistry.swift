import Foundation

public struct ToolRegistry: Sendable {
  private let toolMap: [String: any AgentTool]
  public let tools: [any AgentTool]

  public init(tools: [any AgentTool] = []) {
    var map: [String: any AgentTool] = [:]
    var orderedNames: [String] = []
    for tool in tools {
      if map[tool.name] == nil {
        orderedNames.append(tool.name)
      }
      map[tool.name] = tool
    }
    self.toolMap = map
    self.tools = orderedNames.compactMap { map[$0] }
  }

  public static func createDefault() -> ToolRegistry {
    ToolRegistry(tools: [
      ReadTool(),
      WriteTool(),
      EditTool(),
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
