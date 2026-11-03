import Foundation

public enum ModelResponse: Sendable, Equatable {
  case message(String)
  case toolCalls([ToolCall])
}
