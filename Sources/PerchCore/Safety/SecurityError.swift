import Foundation

public enum SecurityError: Error, Equatable, Sendable {
  case outsideWorkspace(path: String)
  case pathTraversal(path: String)
  case symlinkEscape(path: String, destination: String)
  case dangerousWorkspaceRoot(path: String)
  case protectedWorkspacePath(path: String)
  case sensitiveFileBlocked(path: String)
  case hardlinkBlocked(path: String, linkCount: Int)
  case irregularFileBlocked(path: String)
  case fileTooLarge(path: String, sizeBytes: Int, limitBytes: Int)
  case sandboxUnavailable(reason: String)
}

extension SecurityError: CustomStringConvertible {
  public var description: String {
    switch self {
    case .outsideWorkspace(let path):
      return "Access denied: Path '\(path)' is outside the workspace."
    case .pathTraversal(let path):
      return "Access denied: Path traversal detected in '\(path)'."
    case .symlinkEscape(let path, let destination):
      return "Access denied: Symlink '\(path)' points outside the workspace to '\(destination)'."
    case .dangerousWorkspaceRoot(let path):
      return
        "Access denied: Refusing to use dangerous system or home directory as workspace: '\(path)'."
    case .protectedWorkspacePath(let path):
      return
        "Access denied: Path '\(path)' is a protected execution or configuration target inside the workspace."
    case .sensitiveFileBlocked(let path):
      return "Access denied: Reading sensitive secret or credential file '\(path)' is prohibited."
    case .hardlinkBlocked(let path, let linkCount):
      return
        "Access denied: File '\(path)' has multiple hard links (nlink=\(linkCount)) and may alias an external file."
    case .irregularFileBlocked(let path):
      return
        "Access denied: Path '\(path)' is not a regular file (e.g. FIFO, socket, or device node)."
    case .fileTooLarge(let path, let sizeBytes, let limitBytes):
      return
        "Access denied: File '\(path)' (\(sizeBytes) bytes) exceeds the maximum allowed size (\(limitBytes) bytes)."
    case .sandboxUnavailable(let reason):
      return "Access denied: OS sandbox is required for command execution (\(reason))."
    }
  }
}
