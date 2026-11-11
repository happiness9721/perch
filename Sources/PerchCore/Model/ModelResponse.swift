import Foundation

public struct ModelResponse: Sendable, Equatable {
  public let content: String?
  public let toolCalls: [ToolCall]?

  public init(content: String? = nil, toolCalls: [ToolCall]? = nil) {
    self.content = content
    self.toolCalls = toolCalls
  }

  public static func message(_ text: String) -> ModelResponse {
    ModelResponse(content: text, toolCalls: nil)
  }

  public static func toolCalls(_ calls: [ToolCall], content: String? = nil) -> ModelResponse {
    ModelResponse(content: content, toolCalls: calls)
  }
}
