import Foundation

public struct ReadTool: AgentTool {
  public let name = "read"
  public let description = "Read file contents (supports full read or line range)."
  public let isReadOnlySafe = true
  public let maxFileBytes: Int

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description":
            "Path to the file to read (relative to workspace), or skill://<name> to load an available skill.",
        ],
        "start_line": [
          "type": "integer",
          "description": "Optional 1-based start line number to begin reading from.",
        ],
        "end_line": [
          "type": "integer",
          "description": "Optional 1-based end line number to stop reading at (inclusive).",
        ],
      ],
      "required": ["path"],
    ]
  }

  public init(maxFileBytes: Int = 10 * 1024 * 1024) {
    self.maxFileBytes = maxFileBytes
  }

  private func parseLineNumber(_ value: Any?) -> Int? {
    guard let value else { return nil }
    if let num = value as? Int { return num }
    if let num = value as? NSNumber { return num.intValue }
    if let str = value as? String, let num = Int(str.trimmingCharacters(in: .whitespaces)) {
      return num
    }
    return nil
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let path = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }
    let logStart =
      parseLineNumber(arguments["start_line"]) ?? parseLineNumber(arguments["startLine"]) ?? 1
    let logEnd =
      (parseLineNumber(arguments["end_line"]) ?? parseLineNumber(arguments["endLine"])).map(
        String.init) ?? "all"
    context.debugLogger?.log(
      "ReadTool: reading '\(path)' (start: \(logStart), end: \(logEnd))",
      category: "read")

    let startLine = parseLineNumber(
      arguments["start_line"] ?? arguments["startLine"] ?? arguments["start"]
        ?? arguments["offset"] ?? arguments["from_line"])
    var endLine = parseLineNumber(
      arguments["end_line"] ?? arguments["endLine"] ?? arguments["end"] ?? arguments["to_line"])

    if endLine == nil,
      let limit = parseLineNumber(
        arguments["limit"] ?? arguments["num_lines"] ?? arguments["lines"])
    {
      endLine = (startLine ?? 1) + limit - 1
    }

    // 支援 skill://<name> (或 skill://<name>/SKILL.md) 虛擬協定，唯讀載入已註冊技能
    let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedPath.lowercased().hasPrefix("skill://") {
      var rawSkillName = String(trimmedPath.dropFirst("skill://".count))
      while rawSkillName.hasSuffix("/") {
        rawSkillName.removeLast()
      }
      if rawSkillName.lowercased().hasSuffix("/skill.md") {
        rawSkillName = String(rawSkillName.dropLast("/skill.md".count))
      }
      let skillRegistry =
        context.skillRegistry ?? SkillRegistry(workspaceURL: context.workspaceURL)
      guard let skill = skillRegistry.loadSkill(named: rawSkillName) else {
        let available = skillRegistry.skillIndices.map(\.name).joined(separator: ", ")
        let hint = available.isEmpty ? "none" : available
        return .failure(
          "Skill '\(rawSkillName)' not found. Available skills: \(hint)"
        )
      }

      // 讀取技能成功：在畫面上印出黃色單行 log
      print("\u{001B}[33m✅ Skill loaded: \(rawSkillName)\u{001B}[0m")

      let text = TerminalOutputSanitizer.sanitize(skill.content)
      return sliceLines(text: text, startLine: startLine, endLine: endLine)
    }

    // 先驗證讀取安全規則，並使用 O_NOFOLLOW + fstat 安全讀取一般檔案
    let fileURL: URL
    do {
      fileURL = try context.pathResolver.resolveForRead(path: path)
    } catch let err as SecurityError {
      throw err
    } catch {
      return .failure("Path resolution failed: \(error.localizedDescription)")
    }

    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      // 檔案不存在時，提供模糊比對建議
      let matcher = FuzzyPathMatcher(workspaceURL: context.workspaceURL)
      let suggestions = matcher.findSuggestions(for: path)
      let suggestionMsg = matcher.formatSuggestions(suggestions, for: path)
      return .failure(suggestionMsg)
    }

    let fileData = try context.pathResolver.readRegularFileSafely(
      path: path,
      maxBytes: maxFileBytes
    )
    guard let rawText = String(data: fileData, encoding: .utf8) else {
      return .failure("Unable to decode file content as UTF-8: '\(path)'")
    }
    let sanitized = TerminalOutputSanitizer.sanitize(rawText)
    let text = Self.redactPrivateKeyBlocks(sanitized)
    return sliceLines(text: text, startLine: startLine, endLine: endLine)
  }

  /// 自動脫敏遮蔽文字內容中的多行 PEM 私鑰區塊（保留 BEGIN/END 標頭與周圍程式碼，僅遮蔽金鑰本體）
  public static func redactPrivateKeyBlocks(_ text: String) -> String {
    guard text.contains("PRIVATE KEY-----") else { return text }

    let lines = text.components(separatedBy: "\n")
    var outputLines: [String] = []
    outputLines.reserveCapacity(lines.count)

    var i = 0
    while i < lines.count {
      let line = lines[i]
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.hasPrefix("-----BEGIN ") && trimmed.hasSuffix("PRIVATE KEY-----") {
        // 尋找對應的 -----END ... PRIVATE KEY-----
        var endIndex: Int? = nil
        var j = i + 1
        while j < lines.count {
          let candidate = lines[j].trimmingCharacters(in: .whitespacesAndNewlines)
          if candidate.hasPrefix("-----END ") && candidate.hasSuffix("PRIVATE KEY-----") {
            endIndex = j
            break
          }
          if candidate.hasPrefix("-----BEGIN ") && candidate.hasSuffix("PRIVATE KEY-----") {
            break
          }
          j += 1
        }

        if let matchedEnd = endIndex {
          outputLines.append(line)
          outputLines.append(
            "[REDACTED_BY_PERCH_SECURITY: Private key data masked to prevent context leakage]"
          )
          outputLines.append(lines[matchedEnd])
          i = matchedEnd + 1
          continue
        }
      }
      outputLines.append(line)
      i += 1
    }

    return outputLines.joined(separator: "\n")
  }

  private func sliceLines(text: String, startLine: Int?, endLine: Int?) -> ToolResult {
    if startLine == nil && endLine == nil {
      return .success(text)
    }

    let lines = text.components(separatedBy: "\n")
    let totalLines = lines.count
    let start = max(1, startLine ?? 1)
    let end = min(totalLines, endLine ?? totalLines)

    if start > totalLines || start > end {
      return .success("")
    }

    let selectedLines = lines[(start - 1)..<end]
    return .success(selectedLines.joined(separator: "\n"))
  }
}

public typealias ViewFileTool = ReadTool
