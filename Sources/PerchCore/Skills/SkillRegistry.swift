import Foundation

/// 輕量級技能索引，僅包含中繼資料，不包含完整內容。
/// 用於 lazy-loading：初始化時只掃描路徑與 frontmatter，完整內容僅在需要時才讀取。
public struct SkillIndex: Sendable, Equatable {
  public let name: String
  public let description: String
  public let sourcePath: String
  public let isProjectScope: Bool

  public init(
    name: String,
    description: String,
    sourcePath: String,
    isProjectScope: Bool
  ) {
    self.name = name
    self.description = description
    self.sourcePath = sourcePath
    self.isProjectScope = isProjectScope
  }
}

/// 技能註冊表。初始化時僅掃描 skill 索引（中繼資料），完整內容採用
/// lazy-loading：僅在 `loadSkill(named:)` 被呼叫時才讀取檔案，並快取結果。
/// 所有可變快取狀態皆經 `cacheLock` 保護，符合 Sendable 執行緒安全。
public final class SkillRegistry: @unchecked Sendable {
  public let workspaceURL: URL
  public let globalSearchPaths: [URL]
  public let skillIndices: [SkillIndex]

  private var skillCache: [String: Skill] = [:]
  private let cacheLock = NSLock()

  public init(workspaceURL: URL, globalSearchPaths: [URL]? = nil) {
    self.workspaceURL = workspaceURL
    self.globalSearchPaths = globalSearchPaths ?? []
    var indices: [SkillIndex] = []
    var seenNames: Set<String> = []

    let fm = FileManager.default

    // 1. Project skills directories
    let projectRelativePaths = [".agents/skills", "skills", ".skills"]
    for rel in projectRelativePaths {
      let dir = workspaceURL.appendingPathComponent(rel)
      let found = Self.scanDirectoryIndices(dir, isProjectScope: true, fileManager: fm)
      for index in found {
        if !seenNames.contains(index.name) {
          seenNames.insert(index.name)
          indices.append(index)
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
        home.appendingPathComponent(".agents/skills")
      ]
    }

    for dir in globalPaths {
      let found = Self.scanDirectoryIndices(dir, isProjectScope: false, fileManager: fm)
      for index in found {
        if !seenNames.contains(index.name) {
          seenNames.insert(index.name)
          indices.append(index)
        }
      }
    }

    self.skillIndices = indices
  }

  /// Lazy-load 特定名稱的技能完整內容。首次呼叫會讀取檔案並快取，後續命中快取。
  public func loadSkill(named name: String) -> Skill? {
    cacheLock.lock()
    if let cached = skillCache[name] {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    guard let index = skillIndices.first(where: { $0.name == name }) else {
      return nil
    }

    let url = URL(fileURLWithPath: index.sourcePath)
    guard
      let content = try? String(contentsOf: url, encoding: .utf8),
      let skill = Skill.parse(
        content: content, filePath: index.sourcePath, isProjectScope: index.isProjectScope)
    else {
      return nil
    }

    cacheLock.lock()
    skillCache[name] = skill
    cacheLock.unlock()
    return skill
  }

  /// 載入所有技能完整內容（向後相容，僅在確實需要全部內容時呼叫）。
  public func loadAllSkills() -> [Skill] {
    return skillIndices.compactMap { loadSkill(named: $0.name) }
  }

  /// 向後相容：回傳目前已快取的完整技能。若未 lazy-load 過，則為空陣列。
  public var loadedSkills: [Skill] {
    cacheLock.lock()
    defer { cacheLock.unlock() }
    return Array(skillCache.values)
  }

  private static func scanDirectoryIndices(
    _ directoryURL: URL,
    isProjectScope: Bool,
    fileManager: FileManager
  ) -> [SkillIndex] {
    var results: [SkillIndex] = []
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
            let index = parseSkillIndex(from: validFile, isProjectScope: isProjectScope)
          {
            results.append(index)
          }
        } else if item.pathExtension.lowercased() == "md" {
          // Direct markdown file
          if let index = parseSkillIndex(from: item, isProjectScope: isProjectScope) {
            results.append(index)
          }
        }
      }
    }

    return results
  }

  /// 僅解析 frontmatter 中繼資料，不保留完整內容，以降低初始化記憶體佔用。
  private static func parseSkillIndex(from fileURL: URL, isProjectScope: Bool) -> SkillIndex? {
    guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    var parsedName: String?
    var parsedDescription: String?

    if trimmed.hasPrefix("---") {
      let scanner = trimmed.dropFirst(3)
      if let endRange = scanner.range(of: "---") {
        let frontmatter = String(scanner[..<endRange.lowerBound])
        for line in frontmatter.components(separatedBy: "\n") {
          let lineTrimmed = line.trimmingCharacters(in: .whitespaces)
          if lineTrimmed.hasPrefix("name:") {
            parsedName = lineTrimmed.dropFirst(5).trimmingCharacters(
              in: .whitespaces.union(CharacterSet(charactersIn: "\"'")))
          } else if lineTrimmed.hasPrefix("description:") {
            parsedDescription = lineTrimmed.dropFirst(12).trimmingCharacters(
              in: .whitespaces.union(CharacterSet(charactersIn: "\"'")))
          }
        }
      }
    }

    let url = URL(fileURLWithPath: fileURL.path)
    let finalName: String
    if let name = parsedName, !name.isEmpty {
      finalName = name
    } else {
      let lastComponent = url.lastPathComponent
      if lastComponent.lowercased() == "skill.md" {
        finalName = url.deletingLastPathComponent().lastPathComponent
      } else {
        finalName = url.deletingPathExtension().lastPathComponent
      }
    }

    let finalDescription: String
    if let desc = parsedDescription, !desc.isEmpty {
      finalDescription = desc
    } else {
      let lines = trimmed.components(separatedBy: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      if let first = lines.first {
        let clean = first.replacingOccurrences(of: "#", with: "").trimmingCharacters(
          in: .whitespaces)
        finalDescription = clean.isEmpty ? finalName : clean
      } else {
        finalDescription = finalName
      }
    }

    return SkillIndex(
      name: finalName,
      description: finalDescription,
      sourcePath: fileURL.path,
      isProjectScope: isProjectScope
    )
  }

  public var systemPromptSummary: String {
    guard !skillIndices.isEmpty else { return "" }
    var lines: [String] = [
      "# Available Skills",
      "The following skills provide specialized instructions for specific tasks. When a task matches a skill's description, you MUST first use the `read` tool to load its file from `<location>` (e.g. `skill://<name>`) before executing the task.",
      "",
      "<available_skills>",
    ]
    for index in skillIndices {
      lines.append("  <skill>")
      lines.append("    <name>\(Self.escapeXML(index.name))</name>")
      lines.append("    <description>\(Self.escapeXML(index.description))</description>")
      lines.append("    <location>skill://\(Self.escapeXML(index.name))</location>")
      lines.append("  </skill>")
    }
    lines.append("</available_skills>")
    return lines.joined(separator: "\n")
  }

  private static func escapeXML(_ text: String) -> String {
    text
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }

  public static func formatSkillsList(_ indices: [SkillIndex]) -> String {
    guard !indices.isEmpty else {
      return "  No skills loaded. Add skills to .agents/skills/ or ~/.agents/skills/."
    }

    var lines: [String] = ["Loaded Skills (\(indices.count)):"]
    for index in indices {
      let scope = index.isProjectScope ? "[project]" : "[global]"
      lines.append("  ● \(index.name) \(scope)")
      lines.append("    \(index.description)")
      lines.append("    Path: \(index.sourcePath)")
      lines.append("")
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
