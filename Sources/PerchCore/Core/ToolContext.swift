import Foundation

public struct ToolContext: Sendable {
  public let workspaceURL: URL
  public let pathResolver: SafePathResolver

  public init(workspaceURL: URL) {
    let standardized = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
    self.workspaceURL = standardized
    self.pathResolver = SafePathResolver(workspaceURL: standardized)
  }
}
