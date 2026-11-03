import Foundation

public struct ListDirTool: AgentTool {
  public let name = "list_dir"
  public let description = "列出目錄結構與檔案清單"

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
      let safeName = TerminalOutputSanitizer.sanitize(item.lastPathComponent)
      lines.append("\(prefix) \(safeName)")
    }

    return .success(lines.joined(separator: "\n"))
  }
}
