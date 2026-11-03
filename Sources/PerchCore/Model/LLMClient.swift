import Foundation

public protocol LLMClient: Sendable {
  var name: String { get }
  func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse
}
