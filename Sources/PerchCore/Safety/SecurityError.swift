import Foundation

public enum SecurityError: Error, Equatable, Sendable {
  case outsideWorkspace(path: String)
  case pathTraversal(path: String)
  case symlinkEscape(path: String, destination: String)
  case dangerousWorkspaceRoot(path: String)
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
    }
  }
}
