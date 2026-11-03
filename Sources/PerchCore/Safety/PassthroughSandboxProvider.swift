import Foundation

public struct PassthroughSandboxProvider: SandboxProvider {
  public let name = "Passthrough (No OS Sandbox)"

  public var isAvailable: Bool { true }
  public var isEnforced: Bool { false }

  public init() {}

  public func wrapCommand(_ command: String, workspaceURL: URL) throws -> SandboxedCommand {
    let executableURL = URL(fileURLWithPath: "/bin/sh")
    return SandboxedCommand(executableURL: executableURL, arguments: ["-c", command])
  }
}
