import Foundation

public protocol LLMClient: Sendable {
  var name: String { get }
  var contextWindow: Int { get }
  var latestUsage: TokenUsage? { get }
  var capabilities: ModelCapabilities { get }
  var endpointDescription: String { get }
  func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse
}

extension LLMClient {
  public var contextWindow: Int {
    128_000
  }

  public var latestUsage: TokenUsage? {
    nil
  }

  public var capabilities: ModelCapabilities {
    ModelCapabilities(supportsVision: false)
  }

  public var endpointDescription: String {
    name
  }
}
