import Foundation

public struct ReadTool: AgentTool {
  public let name = "read"
  public let description = "檢視指定檔案內容（支援行號範圍或完整讀取）"
  public let maxFileBytes: Int

  public init(maxFileBytes: Int = 10 * 1024 * 1024) {
    self.maxFileBytes = maxFileBytes
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let path = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }

    // C1, C2, H8, M5, M6: 先驗證讀取安全規則，並使用 O_NOFOLLOW + fstat 安全讀取一般檔案
    let fileURL = try context.pathResolver.resolveForRead(path: path)
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return .failure("File not found: '\(path)'")
    }

    let fileData = try context.pathResolver.readRegularFileSafely(
      path: path,
      maxBytes: maxFileBytes
    )
    guard let rawText = String(data: fileData, encoding: .utf8) else {
      return .failure("Unable to decode file content as UTF-8: '\(path)'")
    }
    let text = TerminalOutputSanitizer.sanitize(rawText)

    let startLine = arguments["start_line"] as? Int
    let endLine = arguments["end_line"] as? Int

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
