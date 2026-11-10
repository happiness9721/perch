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

  public static func parseLineNumber(_ value: Any?) -> Int? {
    guard let value else { return nil }
    if let num = value as? Int { return num }
    if let num = value as? NSNumber { return num.intValue }
    if let str = value as? String, let num = Int(str.trimmingCharacters(in: .whitespaces)) {
      return num
    }
    return nil
  }

  /// 根據參數解析是否為完整檔案讀取（未指定任何起始行、結束行或行數限制）
  public static func isFullRead(arguments: [String: Any]) -> Bool {
    let startLine = parseLineNumber(
      arguments["start_line"] ?? arguments["startLine"] ?? arguments["start"]
        ?? arguments["offset"] ?? arguments["from_line"])
    let endLine = parseLineNumber(
      arguments["end_line"] ?? arguments["endLine"] ?? arguments["end"] ?? arguments["to_line"])
    let limit = parseLineNumber(
      arguments["limit"] ?? arguments["num_lines"] ?? arguments["lines"])
    return startLine == nil && endLine == nil && limit == nil
  }

  /// 格式化 read 工具之路徑與行號範圍標示（例如 `packages-lock.json#L28-L35`）
  public static func formatPathWithLineRange(path: String, arguments: [String: Any]) -> String {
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

    if let start = startLine, let end = endLine {
      if start == end {
        return "\(path)#L\(start)"
      } else {
        return "\(path)#L\(start)-L\(end)"
      }
    } else if let start = startLine {
      return "\(path)#L\(start)"
    } else if let end = endLine {
      return "\(path)#L1-L\(end)"
    } else {
      return path
    }
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let path = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }
    let logStart =
      Self.parseLineNumber(arguments["start_line"]) ?? Self.parseLineNumber(arguments["startLine"])
      ?? 1
    let logEnd =
      (Self.parseLineNumber(arguments["end_line"]) ?? Self.parseLineNumber(arguments["endLine"]))
      .map(
        String.init) ?? "all"
    context.debugLogger?.log(
      "ReadTool: reading '\(path)' (start: \(logStart), end: \(logEnd))",
      category: "read")

    let startLine = Self.parseLineNumber(
      arguments["start_line"] ?? arguments["startLine"] ?? arguments["start"]
        ?? arguments["offset"] ?? arguments["from_line"])
    var endLine = Self.parseLineNumber(
      arguments["end_line"] ?? arguments["endLine"] ?? arguments["end"] ?? arguments["to_line"])

    if endLine == nil,
      let limit = Self.parseLineNumber(
        arguments["limit"] ?? arguments["num_lines"] ?? arguments["lines"])
    {
      endLine = (startLine ?? 1) + limit - 1
    }

    // 支援 skill://<name> (或 skill://<name>/SKILL.md) 虛擬協定，唯讀載入已註冊技能
    if let rawSkillName = SkillRegistry.parseSkillName(from: path) {
      let skillRegistry =
        context.skillRegistry ?? SkillRegistry(workspaceURL: context.workspaceURL)
      guard let skill = skillRegistry.loadSkill(named: rawSkillName) else {
        let available = skillRegistry.skillIndices.map(\.name).joined(separator: ", ")
        let hint = available.isEmpty ? "none" : available
        return .failure(
          "Skill '\(rawSkillName)' not found. Available skills: \(hint)"
        )
      }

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
