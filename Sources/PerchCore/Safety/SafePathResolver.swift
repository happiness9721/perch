import Foundation

public struct SafePathResolver: Sendable {
  public let workspaceURL: URL

  public init(workspaceURL: URL) {
    self.workspaceURL = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
  }

  /// 安全解析路徑，嚴格防範目錄穿越、Symlink 逃逸與外部存取
  /// - Parameter path: 相對路徑或絕對路徑字串
  /// - Returns: 通過安全驗證的標準化檔案 URL
  public func resolve(path: String) throws -> URL {
    let candidateURL: URL
    if path.hasPrefix("/") {
      candidateURL = URL(fileURLWithPath: path)
    } else {
      candidateURL = workspaceURL.appendingPathComponent(path)
    }

    let standardizedURL = candidateURL.standardizedFileURL
    let resolvedURL = standardizedURL.resolvingSymlinksInPath()

    let normalizedWorkspacePath = workspaceURL.path
    let isInside =
      resolvedURL.path == normalizedWorkspacePath
      || resolvedURL.path.hasPrefix(normalizedWorkspacePath + "/")

    if !isInside {
      let rawPath = standardizedURL.path
      let rawInside =
        rawPath == normalizedWorkspacePath
        || rawPath.hasPrefix(normalizedWorkspacePath + "/")

      if rawInside {
        throw SecurityError.symlinkEscape(path: path, destination: resolvedURL.path)
      } else if path.contains("..") {
        throw SecurityError.pathTraversal(path: path)
      } else {
        throw SecurityError.outsideWorkspace(path: path)
      }
    }

    // 敏感目錄硬性防護
    let sensitiveNames: Set<String> = [".ssh", ".kube", ".aws", ".gnupg"]
    for component in resolvedURL.pathComponents {
      if sensitiveNames.contains(component) {
        throw SecurityError.outsideWorkspace(path: path)
      }
    }

    return resolvedURL
  }
}
