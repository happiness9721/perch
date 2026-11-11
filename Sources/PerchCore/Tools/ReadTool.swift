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
    if let path = arguments["path"] as? String {
      let parsed = parsePathAndLineRange(from: path)
      if parsed.startLine != nil || parsed.endLine != nil {
        return false
      }
    }
    return startLine == nil && endLine == nil && limit == nil
  }

  /// 解析包含行號語法的檔案路徑（例如 `file.swift#L10-L20`、`[file.swift]#L10-L20` 或 `[file.swift#L10-L20]`）
  /// 回傳純淨路徑與解析出的起始行、結束行
  public static func parsePathAndLineRange(
    from spec: String
  ) -> (path: String, startLine: Int?, endLine: Int?) {
    var raw = spec.trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.hasPrefix("@") {
      raw.removeFirst()
    }

    var candidatePath = raw
    var candidateLineSpec: String? = nil

    if candidatePath.hasPrefix("[") {
      candidatePath.removeFirst()
      if let closeIndex = candidatePath.firstIndex(of: "]") {
        let inside = String(candidatePath[..<closeIndex])
        let after = String(candidatePath[candidatePath.index(after: closeIndex)...])
        if after.hasPrefix("#") {
          candidatePath = inside
          candidateLineSpec = after
        } else if after.isEmpty {
          candidatePath = inside
        } else {
          candidatePath = inside + after
        }
      }
    }

    if candidateLineSpec == nil, let hashIndex = candidatePath.lastIndex(of: "#") {
      let suffix = String(candidatePath[hashIndex...])
      if isLineSpec(suffix) {
        candidateLineSpec = suffix
        candidatePath = String(candidatePath[..<hashIndex])
      }
    }

    var startLine: Int? = nil
    var endLine: Int? = nil
    if let lineSpec = candidateLineSpec {
      (startLine, endLine) = parseLineSpec(lineSpec)
    }

    return (path: candidatePath, startLine: startLine, endLine: endLine)
  }

  private static func isLineSpec(_ suffix: String) -> Bool {
    var s = suffix
    guard s.hasPrefix("#") else { return false }
    s.removeFirst()
    return s.wholeMatch(of: #/^[Ll]?\d+(?:\s*-\s*[Ll]?\d*)?$/#) != nil
  }

  private static func parseLineSpec(_ raw: String) -> (startLine: Int?, endLine: Int?) {
    var s = raw
    if s.hasPrefix("#") {
      s.removeFirst()
    }
    guard let match = s.wholeMatch(of: #/^[Ll]?(\d+)(?:(\s*-\s*)[Ll]?(\d*))?$/#) else {
      return (nil, nil)
    }
    let start = Int(match.1)
    if match.2 != nil {
      if let endStr = match.3, let end = Int(endStr) {
        return (start, end)
      } else {
        return (start, nil)
      }
    } else {
      return (start, start)
    }
  }

  /// 格式化為含有中括號與行號標記的輸出字串（例如 `@[AGENTS.md]` 或 `@[AGENTS.md]#L1-L10`）
  public static func formatBracketedReference(
    path: String,
    startLine: Int? = nil,
    endLine: Int? = nil
  ) -> String {
    let cleanPath: String
    if path.hasPrefix("[") && path.hasSuffix("]") {
      cleanPath = String(path.dropFirst().dropLast())
    } else {
      cleanPath = path
    }

    var result = "@[\(cleanPath)]"
    if let start = startLine, let end = endLine {
      if start == end {
        result += "#L\(start)"
      } else {
        result += "#L\(start)-L\(end)"
      }
    } else if let start = startLine {
      result += "#L\(start)"
    } else if let end = endLine {
      result += "#L1-L\(end)"
    }
    return result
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

  /// 安全讀取一般檔案或技能內容，支援選擇性起始行與結束行，並完成終端控制碼清理與敏感資訊脫敏
  public func readContent(
    path: String,
    startLine: Int? = nil,
    endLine: Int? = nil,
    context: ToolContext
  ) throws -> String {
    // 支援 skill://<name> (或 skill://<name>/SKILL.md) 虛擬協定，唯讀載入已註冊技能
    if let rawSkillName = SkillRegistry.parseSkillName(from: path) {
      let skillRegistry =
        context.skillRegistry ?? SkillRegistry(workspaceURL: context.workspaceURL)
      guard let skill = skillRegistry.loadSkill(named: rawSkillName) else {
        let available = skillRegistry.skillIndices.map(\.name).joined(separator: ", ")
        let hint = available.isEmpty ? "none" : available
        throw NSError(
          domain: "ReadTool",
          code: 404,
          userInfo: [
            NSLocalizedDescriptionKey:
              "Skill '\(rawSkillName)' not found. Available skills: \(hint)"
          ]
        )
      }

      let text = TerminalOutputSanitizer.sanitize(skill.content)
      return Self.sliceLines(text: text, startLine: startLine, endLine: endLine)
    }

    // 先驗證讀取安全規則，並使用 O_NOFOLLOW + fstat 安全讀取一般檔案
    let fileURL = try context.pathResolver.resolveForRead(path: path)
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      throw NSError(
        domain: "ReadTool",
        code: 404,
        userInfo: [NSLocalizedDescriptionKey: "File not found: '\(path)'"]
      )
    }

    let fileData = try context.pathResolver.readRegularFileSafely(
      path: path,
      maxBytes: maxFileBytes
    )
    guard let rawText = String(data: fileData, encoding: .utf8) else {
      throw NSError(
        domain: "ReadTool",
        code: 422,
        userInfo: [NSLocalizedDescriptionKey: "Unable to decode file content as UTF-8: '\(path)'"]
      )
    }
    let sanitized = TerminalOutputSanitizer.sanitize(rawText)
    let text = Self.redactPrivateKeyBlocks(sanitized)
    return Self.sliceLines(text: text, startLine: startLine, endLine: endLine)
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let rawPath = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }

    let parsedRange = Self.parsePathAndLineRange(from: rawPath)
    let path = parsedRange.path

    let argStart = Self.parseLineNumber(
      arguments["start_line"] ?? arguments["startLine"] ?? arguments["start"]
        ?? arguments["offset"] ?? arguments["from_line"])
    var argEnd = Self.parseLineNumber(
      arguments["end_line"] ?? arguments["endLine"] ?? arguments["end"] ?? arguments["to_line"])

    if argEnd == nil,
      let limit = Self.parseLineNumber(
        arguments["limit"] ?? arguments["num_lines"] ?? arguments["lines"])
    {
      argEnd = (argStart ?? 1) + limit - 1
    }

    let startLine = argStart ?? parsedRange.startLine
    let endLine = argEnd ?? parsedRange.endLine

    let logStart = startLine ?? 1
    let logEnd = endLine.map(String.init) ?? "all"
    context.debugLogger?.log(
      "ReadTool: reading '\(path)' (start: \(logStart), end: \(logEnd))",
      category: "read")

    do {
      let content = try readContent(
        path: path,
        startLine: startLine,
        endLine: endLine,
        context: context
      )
      return .success(content)
    } catch let err as SecurityError {
      throw err
    } catch {
      let fileURL = try? context.pathResolver.resolveForRead(path: path)
      if fileURL == nil || !FileManager.default.fileExists(atPath: fileURL?.path ?? "") {
        return FuzzyPathMatcher.notFoundResult(for: path, workspaceURL: context.workspaceURL)
      }
      return .failure(error.localizedDescription)
    }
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

  /// 切割字串內容之行號範圍（行號為 1-based，包含 startLine 與 endLine）
  public static func sliceLines(text: String, startLine: Int?, endLine: Int?) -> String {
    if startLine == nil && endLine == nil {
      return text
    }

    let lines = text.components(separatedBy: "\n")
    let totalLines = lines.count
    let start = max(1, startLine ?? 1)
    let end = min(totalLines, endLine ?? totalLines)

    if start > totalLines || start > end {
      return ""
    }

    let selectedLines = lines[(start - 1)..<end]
    return selectedLines.joined(separator: "\n")
  }
}

public typealias ViewFileTool = ReadTool
