import Foundation

public struct SandboxedCommand: Sendable, Equatable {
  public let executableURL: URL
  public let arguments: [String]

  public init(executableURL: URL, arguments: [String]) {
    self.executableURL = executableURL
    self.arguments = arguments
  }
}
