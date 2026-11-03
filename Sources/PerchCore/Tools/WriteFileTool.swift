import Foundation

public struct WriteFileTool: AgentTool {
  public let name = "write_file"
  public let description = "寫入或覆寫檔案內容（支援自動建立父目錄）"

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description": "要寫入的檔案相對路徑",
        ],
        "content": [
          "type": "string",
          "description": "要寫入的完整文字內容",
        ],
        "append": [
          "type": "boolean",
          "description": "是否以附加模式寫入（預設為 false，即覆寫）",
        ],
      ],
      "required": ["path", "content"],
    ]
  }

  public init() {}

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let path = arguments["path"] as? String else {
      return .failure("Missing required argument: 'path'")
    }
    guard let content = arguments["content"] as? String else {
      return .failure("Missing required argument: 'content'")
    }

    let fileURL = try context.pathResolver.resolve(path: path)
    let parentURL = fileURL.deletingLastPathComponent()

    _ = try context.pathResolver.resolve(path: parentURL.path)
    try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

    let append = (arguments["append"] as? Bool) ?? false

    if append && FileManager.default.fileExists(atPath: fileURL.path) {
      if let handle = try? FileHandle(forWritingTo: fileURL),
        let data = content.data(using: .utf8)
      {
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        return .success("Appended to '\(path)' successfully.")
      }
    }

    try content.write(to: fileURL, atomically: true, encoding: .utf8)
    return .success("Wrote to '\(path)' successfully.")
  }
}
