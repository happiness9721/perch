import Foundation

public struct ReadTool: AgentTool {
  public let name = "read"
  public let description = "Read file contents (supports full read or line range)."
  public let maxFileBytes: Int

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description": "Path to the file to read (relative to workspace).",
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

    // C1, C2, H8, M5, M6: 先驗證讀取安全規則，並使用 O_NOFOLLOW + fstat 安全讀取一般檔案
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
    let text = TerminalOutputSanitizer.sanitize(rawText)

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
