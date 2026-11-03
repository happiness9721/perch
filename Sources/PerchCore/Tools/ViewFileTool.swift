import Foundation

public struct ViewFileTool: AgentTool {
  public let name = "view_file"
  public let description = "檢視指定檔案內容（支援行號範圍或完整讀取）"

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description": "要檢視的檔案相對路徑",
        ],
        "start_line": [
          "type": "integer",
          "description": "起始行號（從 1 開始）",
        ],
        "end_line": [
          "type": "integer",
          "description": "結束行號",
        ],
      ],
      "required": ["path"],
    ]
  }

  public init() {}

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let path = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }

    let fileURL = try context.pathResolver.resolve(path: path)
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      return .failure("File not found: '\(path)'")
    }

    let fileData = try Data(contentsOf: fileURL)
    guard let text = String(data: fileData, encoding: .utf8) else {
      return .failure("Unable to decode file content as UTF-8: '\(path)'")
    }

    let startLine = (arguments["start_line"] as? Int) ?? (arguments["startLine"] as? Int)
    let endLine = (arguments["end_line"] as? Int) ?? (arguments["endLine"] as? Int)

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
