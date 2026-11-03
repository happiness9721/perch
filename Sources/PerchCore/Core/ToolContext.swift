import Foundation

public struct ToolContext: Sendable {
  public let workspaceURL: URL
  public let pathResolver: SafePathResolver
  public let sandboxProvider: any SandboxProvider

  public init(
    workspaceURL: URL,
    sandboxProvider: any SandboxProvider = SandboxProviderFactory.createDefault()
  ) throws {
    let standardized = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()

    let homePath = FileManager.default.homeDirectoryForCurrentUser
      .standardizedFileURL.resolvingSymlinksInPath().path

    let forbiddenRoots: Set<String> = [
      "/",
      "/etc",
      "/var",
      "/private",
      "/System",
      "/usr",
      homePath,
    ]

    if forbiddenRoots.contains(standardized.path) {
      throw SecurityError.dangerousWorkspaceRoot(path: standardized.path)
    }

    self.workspaceURL = standardized
    self.pathResolver = SafePathResolver(workspaceURL: standardized)
    self.sandboxProvider = sandboxProvider
  }
}
