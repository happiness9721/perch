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

  public static let coreToolNames: Set<String> = ["read", "write", "edit", "bash"]

  public static let defaultInteractiveToolNames: Set<String> = ["ask_question", "save_todo"]

  public static let defaultInteractiveTools: [any AgentTool] = [
    AskQuestionTool(),
    SaveTodoTool(),
  ]

  public static func createDefault(additionalTools: [any AgentTool] = []) -> ToolRegistry {
    var allTools: [any AgentTool] = [
      ReadTool(),
      WriteTool(),
      EditTool(),
      BashTool(),
    ]
    for extra in additionalTools where !coreToolNames.contains(extra.name) {
      allTools.append(extra)
    }
    return ToolRegistry(tools: allTools)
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
