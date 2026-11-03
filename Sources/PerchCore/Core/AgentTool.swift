import Foundation

public protocol AgentTool: Sendable {
  var name: String { get }
  var description: String { get }
  func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult
}
