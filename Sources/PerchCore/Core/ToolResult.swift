import Foundation

public struct ToolResult: Sendable, Equatable {
  public let success: Bool
  public let output: String

  public init(success: Bool, output: String) {
    self.success = success
    self.output = output
  }

  public static func success(_ output: String) -> ToolResult {
    ToolResult(success: true, output: output)
  }

  public static func failure(_ output: String) -> ToolResult {
    ToolResult(success: false, output: output)
  }
}
