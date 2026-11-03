import Foundation

public final class SkillRegistry: Sendable {
  public let loadedSkills: [Skill]

  public init(loadedSkills: [Skill] = []) {
    self.loadedSkills = loadedSkills
  }

  public convenience init(
    workspaceURL: URL,
    globalSearchPaths: [URL]? = nil
  ) {
    var skills: [Skill] = []
    var seenNames: Set<String> = []

    let fm = FileManager.default

    // 1. Project skills directories
    let projectRelativePaths = [".agent/skills", ".perch/skills", "skills", ".skills"]
    for rel in projectRelativePaths {
      let dir = workspaceURL.appendingPathComponent(rel)
      let found = Self.scanDirectory(dir, isProjectScope: true, fileManager: fm)
      for skill in found {
        if !seenNames.contains(skill.name) {
          seenNames.insert(skill.name)
          skills.append(skill)
        }
      }
    }

    // 2. Global skills directories
    let globalPaths: [URL]
    if let explicitGlobals = globalSearchPaths {
      globalPaths = explicitGlobals
    } else {
      let home = fm.homeDirectoryForCurrentUser
      globalPaths = [
        home.appendingPathComponent(".agent/skills"),
        home.appendingPathComponent(".perch/skills"),
        home.appendingPathComponent(".perch/agent/skills"),
      ]
    }

    for dir in globalPaths {
      let found = Self.scanDirectory(dir, isProjectScope: false, fileManager: fm)
      for skill in found {
        if !seenNames.contains(skill.name) {
          seenNames.insert(skill.name)
          skills.append(skill)
        }
      }
    }

    self.init(loadedSkills: skills)
  }

  private static func scanDirectory(
    _ directoryURL: URL,
    isProjectScope: Bool,
    fileManager: FileManager
  ) -> [Skill] {
    var results: [Skill] = []
    var isDir: ObjCBool = false
    guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDir), isDir.boolValue
    else {
      return []
    }

    guard
      let contents = try? fileManager.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }

    for item in contents {
      var itemIsDir: ObjCBool = false
      if fileManager.fileExists(atPath: item.path, isDirectory: &itemIsDir) {
        if itemIsDir.boolValue {
          // Look for SKILL.md inside subdirectory
          let skillMd = item.appendingPathComponent("SKILL.md")
          let lowercaseSkillMd = item.appendingPathComponent("skill.md")
          let target =
            fileManager.fileExists(atPath: skillMd.path)
            ? skillMd
            : (fileManager.fileExists(atPath: lowercaseSkillMd.path) ? lowercaseSkillMd : nil)
          if let validFile = target,
            let text = try? String(contentsOf: validFile, encoding: .utf8),
            let skill = Skill.parse(
              content: text, filePath: validFile.path, isProjectScope: isProjectScope)
          {
            results.append(skill)
          }
        } else if item.pathExtension.lowercased() == "md" {
          // Direct markdown file
          if let text = try? String(contentsOf: item, encoding: .utf8),
            let skill = Skill.parse(
              content: text, filePath: item.path, isProjectScope: isProjectScope)
          {
            results.append(skill)
          }
        }
      }
    }

    return results
  }

  public var systemPromptSummary: String {
    guard !loadedSkills.isEmpty else { return "" }
    var lines: [String] = [
      "# Available Skills",
      "The following skills are available to assist with specific tasks. You can reference their knowledge or follow their workflows:",
    ]
    for skill in loadedSkills {
      lines.append("- \(skill.name): \(skill.description)")
    }
    return lines.joined(separator: "\n")
  }

  public static func formatSkillsList(_ skills: [Skill]) -> String {
    guard !skills.isEmpty else {
      return "  No skills loaded. Add skills to .agent/skills/ or .perch/skills/."
    }

    var lines: [String] = ["Loaded Skills (\(skills.count)):"]
    for skill in skills {
      let scope = skill.isProjectScope ? "[project]" : "[global]"
      lines.append("  ● \(skill.name) \(scope)")
      lines.append("    \(skill.description)")
      lines.append("    Path: \(skill.sourcePath)")
      lines.append("")
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
