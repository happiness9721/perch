import Foundation

public protocol SandboxProvider: Sendable {
  var name: String { get }
  var isAvailable: Bool { get }
  func wrapCommand(_ command: String, workspaceURL: URL) throws -> SandboxedCommand
}

public enum SandboxProviderFactory {
  public static func createDefault() -> any SandboxProvider {
    #if os(macOS)
      let mac = MacOSSeatbeltSandboxProvider()
      if mac.isAvailable {
        return mac
      }
    #elseif os(Linux)
      let linux = LinuxBubblewrapSandboxProvider()
      if linux.isAvailable {
        return linux
      }
    #endif
    return PassthroughSandboxProvider()
  }
}
