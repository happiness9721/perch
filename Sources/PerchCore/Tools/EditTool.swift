import Foundation

public struct EditTool: AgentTool {
  public let name = "edit"
  public let description = "Exact string search and replace inside an existing file."
  public let maxFileBytes: Int

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description": "Path to the file to edit (relative to workspace).",
        ],
        "target": [
          "type": "string",
          "description": "The exact existing text within the file to replace.",
        ],
        "replacement": [
          "type": "string",
          "description": "The new text to replace the target text with.",
        ],
      ],
      "required": ["path", "target", "replacement"],
    ]
  }

  public init(maxFileBytes: Int = 10 * 1024 * 1024) {
    self.maxFileBytes = maxFileBytes
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let path = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }
    guard let target = (arguments["target"] as? String) ?? (arguments["old_string"] as? String)
    else {
      return .failure("Missing required argument: 'target' (the exact text to replace)")
    }
    guard
      let replacement = (arguments["replacement"] as? String)
        ?? (arguments["new_string"] as? String)
    else {
      return .failure("Missing required argument: 'replacement' (the replacement text)")
    }

    if target.isEmpty {
      return .failure("Argument 'target' cannot be empty.")
    }

    // 驗證讀取與寫入安全性
    do {
      _ = try context.pathResolver.resolveForRead(path: path)
      _ = try context.pathResolver.resolveForWrite(path: path)
    } catch let err as SecurityError {
      throw err
    } catch {
      // 路徑解析失敗時，提供模糊比對建議
      let matcher = FuzzyPathMatcher(workspaceURL: context.workspaceURL)
      let suggestions = matcher.findSuggestions(for: path)
      if !suggestions.isEmpty {
        let suggestionMsg = matcher.formatSuggestions(suggestions, for: path)
        return .failure("Path resolution failed: \(error.localizedDescription)\n\n\(suggestionMsg)")
      }
      return .failure("Path resolution failed: \(error.localizedDescription)")
    }

    let fileData: Data
    do {
      fileData = try context.pathResolver.readRegularFileSafely(
        path: path,
        maxBytes: maxFileBytes
      )
    } catch {
      // 檔案不存在時，提供模糊比對建議
      let matcher = FuzzyPathMatcher(workspaceURL: context.workspaceURL)
      let suggestions = matcher.findSuggestions(for: path)
      let suggestionMsg = matcher.formatSuggestions(suggestions, for: path)
      return .failure(suggestionMsg)
    }

    guard let text = String(data: fileData, encoding: .utf8) else {
      return .failure("Unable to decode file content as UTF-8: '\(path)'")
    }

    guard text.contains(target) else {
      return .failure(
        "Target string not found in '\(path)'. Please check the exact whitespace and content."
      )
    }

    let occurrences = text.components(separatedBy: target).count - 1
    let newText = text.replacingOccurrences(of: target, with: replacement)

    guard let newData = newText.data(using: .utf8) else {
      return .failure("Unable to encode modified content as UTF-8.")
    }

    try context.pathResolver.writeRegularFileSafely(
      path: path,
      data: newData,
      append: false
    )

    let diff = Self.generateDiff(
      path: path,
      originalText: text,
      target: target,
      replacement: replacement
    )

    let summary = "Successfully replaced \(occurrences) occurrence(s) in '\(path)'."
    if !diff.isEmpty {
      return .success("\(summary)\n\(diff)")
    } else {
      return .success(summary)
    }
  }

  /// Generate a concise git-diff style snippet with line numbers and truncation
  public static func generateDiff(
    path: String,
    originalText: String,
    target: String,
    replacement: String,
    maxDiffLines: Int = 12
  ) -> String {
    guard let range = originalText.range(of: target) else { return "" }

    let textBefore = originalText[..<range.lowerBound]
    let startLineNumber = textBefore.components(separatedBy: "\n").count

    let removedLines = target.components(separatedBy: "\n")
    let addedLines = replacement.components(separatedBy: "\n")
    let allOriginalLines = originalText.components(separatedBy: "\n")

    var diffRows: [String] = []

    // 1 line of context before
    if startLineNumber > 1 {
      let prevIdx = startLineNumber - 2
      if prevIdx >= 0 && prevIdx < allOriginalLines.count {
        let lineNum = String(format: "%4d", startLineNumber - 1)
        diffRows.append("  \(lineNum) │ \(allOriginalLines[prevIdx])")
      }
    }

    // Removed lines (-)
    for (i, line) in removedLines.enumerated() {
      let lineNum = String(format: "%4d", startLineNumber + i)
      diffRows.append("- \(lineNum) │ \(line)")
    }

    // Added lines (+)
    for (i, line) in addedLines.enumerated() {
      let lineNum = String(format: "%4d", startLineNumber + i)
      diffRows.append("+ \(lineNum) │ \(line)")
    }

    // 1 line of context after
    let afterIdx = startLineNumber - 1 + removedLines.count
    if afterIdx >= 0 && afterIdx < allOriginalLines.count {
      let lineNum = String(format: "%4d", startLineNumber + addedLines.count)
      diffRows.append("  \(lineNum) │ \(allOriginalLines[afterIdx])")
    }

    let hunkHeader =
      "@@ -\(startLineNumber),\(removedLines.count) +\(startLineNumber),\(addedLines.count) @@"
    var outputLines: [String] = [
      "--- a/\(path)",
      "+++ b/\(path)",
      hunkHeader,
    ]

    if diffRows.count > maxDiffLines {
      outputLines.append(contentsOf: diffRows.prefix(maxDiffLines))
      let remaining = diffRows.count - maxDiffLines
      outputLines.append("  ... [\(remaining) diff lines truncated]")
    } else {
      outputLines.append(contentsOf: diffRows)
    }

    return outputLines.joined(separator: "\n")
  }
}
