import Foundation

public protocol AgentTool: Sendable {
  var name: String { get }
  var description: String { get }
  var parametersSchema: [String: Any]? { get }
  func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult
}

extension AgentTool {
  public var parametersSchema: [String: Any]? {
    nil
  }
}
