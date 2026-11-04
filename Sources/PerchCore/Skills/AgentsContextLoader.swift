import Foundation

public struct AgentsContextLoader: Sendable {
  public let workspaceURL: URL
  public let globalSearchPaths: [URL]?

  public init(workspaceURL: URL, globalSearchPaths: [URL]? = nil) {
    self.workspaceURL = workspaceURL
    self.globalSearchPaths = globalSearchPaths
  }

  public func locateAgentsFile() -> URL? {
    let fm = FileManager.default

    // 1. Workspace root AGENTS.md, .agents/AGENTS.md, or .perch/AGENTS.md
    let candidates = [
      workspaceURL.appendingPathComponent("AGENTS.md"),
      workspaceURL.appendingPathComponent(".agents/AGENTS.md"),
      workspaceURL.appendingPathComponent(".perch/AGENTS.md"),
    ]
    for candidate in candidates {
      if fm.fileExists(atPath: candidate.path) {
        return candidate
      }
    }

    // 2. Global AGENTS.md
    let globalCandidates: [URL]
    if let explicit = globalSearchPaths {
      globalCandidates = explicit
    } else {
      let home = fm.homeDirectoryForCurrentUser
      globalCandidates = [
        home.appendingPathComponent(".agents/AGENTS.md"),
        home.appendingPathComponent(".perch/agent/AGENTS.md"),
        home.appendingPathComponent(".perch/AGENTS.md"),
      ]
    }

    for candidate in globalCandidates {
      if fm.fileExists(atPath: candidate.path) {
        return candidate
      }
    }

    return nil
  }

  public func loadContext() -> String? {
    guard let fileURL = locateAgentsFile() else { return nil }
    guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    return """
      # Project Context (AGENTS.md)
      The following project-specific guidelines and instructions were loaded from AGENTS.md:

      \(trimmed)
      """
  }
}
