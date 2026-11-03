import Foundation

public struct Skill: Sendable, Equatable {
  public let name: String
  public let description: String
  public let content: String
  public let sourcePath: String
  public let isProjectScope: Bool

  public init(
    name: String,
    description: String,
    content: String,
    sourcePath: String,
    isProjectScope: Bool
  ) {
    self.name = name
    self.description = description
    self.content = content
    self.sourcePath = sourcePath
    self.isProjectScope = isProjectScope
  }

  public static func parse(content: String, filePath: String, isProjectScope: Bool) -> Skill? {
    let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    var parsedName: String?
    var parsedDescription: String?
    var body = trimmed

    if trimmed.hasPrefix("---") {
      let scanner = trimmed.dropFirst(3)
      if let endRange = scanner.range(of: "---") {
        let frontmatter = String(scanner[..<endRange.lowerBound])
        body = String(scanner[endRange.upperBound...]).trimmingCharacters(
          in: .whitespacesAndNewlines)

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

    let url = URL(fileURLWithPath: filePath)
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
      let lines = body.components(separatedBy: "\n")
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

    return Skill(
      name: finalName,
      description: finalDescription,
      content: body,
      sourcePath: filePath,
      isProjectScope: isProjectScope
    )
  }
}
