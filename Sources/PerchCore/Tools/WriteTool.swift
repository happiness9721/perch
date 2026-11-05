import Foundation

public struct WriteTool: AgentTool {
  public let name = "write"
  public let description =
    "Write or overwrite file contents (creates parent directories automatically)."

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description": "Path to the file to write (relative to workspace).",
        ],
        "content": [
          "type": "string",
          "description": "Full text content to write into the file.",
        ],
        "append": [
          "type": "boolean",
          "description": "Whether to append to the end of file instead of overwriting.",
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

    let append = (arguments["append"] as? Bool) ?? false
    context.debugLogger?.log(
      "WriteTool: writing '\(path)' (\(content.utf8.count) bytes, append: \(append))",
      category: "write")
    guard let data = content.data(using: .utf8) else {
      return .failure("Unable to encode content as UTF-8.")
    }

    // C1, C2, I2, M6: 透過 SafePathResolver 驗證受保護路徑、逐層解析不存在路徑之 Symlink，並以 O_NOFOLLOW 安全寫入
    do {
      try context.pathResolver.writeRegularFileSafely(
        path: path,
        data: data,
        append: append
      )
    } catch let err as SecurityError {
      throw err
    } catch {
      // 寫入失敗時（如父目錄拼錯），提供模糊比對建議
      let matcher = FuzzyPathMatcher(workspaceURL: context.workspaceURL)
      let suggestions = matcher.findSuggestions(for: path)
      if !suggestions.isEmpty {
        let suggestionMsg = matcher.formatSuggestions(suggestions, for: path)
        return .failure("Write failed: \(error.localizedDescription)\n\n\(suggestionMsg)")
      }
      return .failure("Write failed: \(error.localizedDescription)")
    }

    if append {
      return .success("Appended to '\(path)' successfully.")
    } else {
      return .success("Wrote to '\(path)' successfully.")
    }
  }
}

public typealias WriteFileTool = WriteTool
