import Foundation

public struct ListDirTool: AgentTool {
  public let name = "list_dir"
  public let description = "列出目錄結構與檔案清單"

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "path": [
          "type": "string",
          "description": "要檢視的目錄相對路徑（預設為工作目錄根目錄 '.'）",
        ]
      ],
    ]
  }

  public init() {}

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    let rawPath = (arguments["path"] as? String) ?? "."
    let dirURL = try context.pathResolver.resolve(path: rawPath)

    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dirURL.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      return .failure("Directory not found: '\(rawPath)'")
    }

    let contents = try FileManager.default.contentsOfDirectory(
      at: dirURL,
      includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
      options: [.skipsHiddenFiles]
    )

    if contents.isEmpty {
      return .success("(empty directory)")
    }

    var lines: [String] = []
    for item in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let isSubDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
      let prefix = isSubDir ? "[DIR] " : "[FILE]"
      lines.append("\(prefix) \(item.lastPathComponent)")
    }

    return .success(lines.joined(separator: "\n"))
  }
}
