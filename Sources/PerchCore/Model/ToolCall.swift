import Foundation

public struct ToolCall: @unchecked Sendable, Equatable {
  public let id: String
  public let name: String
  public let arguments: [String: Any]

  public init(id: String = UUID().uuidString, name: String, arguments: [String: Any]) {
    self.id = id
    self.name = name
    self.arguments = arguments
  }

  public static func == (lhs: ToolCall, rhs: ToolCall) -> Bool {
    lhs.id == rhs.id && lhs.name == rhs.name
      && NSDictionary(dictionary: lhs.arguments).isEqual(to: rhs.arguments)
  }
}
