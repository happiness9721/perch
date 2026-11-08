import Foundation

public struct ToolContext: Sendable {
  public typealias QuestionHandler = @Sendable (String, [String], Bool) async throws -> String

  public let workspaceURL: URL
  public let pathResolver: SafePathResolver
  public let sandboxProvider: any SandboxProvider
  public let allowUnsandboxedExecution: Bool
  public let useSandboxedBash: Bool
  public let debugLogger: DebugLogger?
  public let skillRegistry: SkillRegistry?
  public let questionHandler: QuestionHandler?

  public init(
    workspaceURL: URL,
    sandboxProvider: (any SandboxProvider)? = nil,
    allowUnsandboxedExecution: Bool = false,
    useSandboxedBash: Bool = true,
    debugLogger: DebugLogger? = nil,
    skillRegistry: SkillRegistry? = nil,
    questionHandler: QuestionHandler? = nil
  ) throws {
    let standardized = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
    let path = standardized.path

    let homePath = FileManager.default.homeDirectoryForCurrentUser
      .standardizedFileURL.resolvingSymlinksInPath().path

    // 危險根目錄防護：
    // 1. 禁止將系統根目錄、$HOME 或 $HOME 之任何祖先目錄 (例如 /Users, /home, /System/Volumes/Data) 設為 Workspace
    if path == "/" || path == homePath || homePath.hasPrefix(path + "/") {
      throw SecurityError.dangerousWorkspaceRoot(path: path)
    }

    // 2. 禁止將系統關鍵頂層目錄或其子樹 (但保留系統合法專屬臨時目錄如 FileManager.default.temporaryDirectory 之獨立子資料夾) 設為 Workspace
    let exactForbiddenPaths: Set<String> = [
      "/bin",
      "/sbin",
      "/usr",
      "/etc",
      "/private/etc",
      "/var",
      "/private/var",
      "/private",
      "/System",
      "/Library",
      "/Applications",
      "/Volumes",
      "/Network",
      "/opt",
      "/dev",
      "/proc",
      "/sys",
      "/run",
      "/root",
      "/Users",
      "/home",
      "/tmp",
      "/private/tmp",
      "/var/tmp",
      "/private/var/tmp",
      "/var/folders",
      "/private/var/folders",
    ]

    if exactForbiddenPaths.contains(path) {
      throw SecurityError.dangerousWorkspaceRoot(path: path)
    }

    // 3. 禁止位於系統核心區或外接磁碟區 (/System, /etc, /usr, /bin, /sbin, /Library, /Applications, /Volumes, /opt) 之下
    let forbiddenSystemSubtrees: [String] = [
      "/bin/",
      "/sbin/",
      "/usr/",
      "/etc/",
      "/private/etc/",
      "/System/",
      "/Library/",
      "/Applications/",
      "/Volumes/",
      "/opt/",
      "/dev/",
      "/proc/",
      "/sys/",
    ]
    for prefix in forbiddenSystemSubtrees {
      if path.hasPrefix(prefix) {
        throw SecurityError.dangerousWorkspaceRoot(path: path)
      }
    }

    // 4. 禁止將 $HOME 下的高敏感設定或憑證子樹設為 Workspace (例如 ~/.ssh, ~/.aws, ~/.gnupg, ~/.kube, ~/.config, ~/Library)
    let sensitiveHomeSubtrees: [String] = [
      homePath + "/.ssh",
      homePath + "/.aws",
      homePath + "/.gnupg",
      homePath + "/.kube",
      homePath + "/.config",
      homePath + "/.docker",
      homePath + "/.perch",
      homePath + "/.agents",
      homePath + "/Library",
    ]
    for sensitive in sensitiveHomeSubtrees {
      if path == sensitive || path.hasPrefix(sensitive + "/") {
        throw SecurityError.dangerousWorkspaceRoot(path: path)
      }
    }

    let resolvedSandboxProvider =
      sandboxProvider
      ?? (useSandboxedBash
        ? SandboxProviderFactory.createDefault() : PassthroughSandboxProvider())

    self.workspaceURL = standardized
    self.pathResolver = SafePathResolver(workspaceURL: standardized)
    self.sandboxProvider = resolvedSandboxProvider
    self.allowUnsandboxedExecution = allowUnsandboxedExecution
    self.useSandboxedBash = useSandboxedBash
    self.debugLogger = debugLogger
    self.skillRegistry = skillRegistry
    self.questionHandler = questionHandler
  }

  public init(
    workspaceURL: URL,
    pathResolver: SafePathResolver,
    sandboxProvider: any SandboxProvider,
    allowUnsandboxedExecution: Bool,
    useSandboxedBash: Bool = true,
    debugLogger: DebugLogger? = nil,
    skillRegistry: SkillRegistry? = nil,
    questionHandler: QuestionHandler? = nil
  ) {
    self.workspaceURL = workspaceURL
    self.pathResolver = pathResolver
    self.sandboxProvider = sandboxProvider
    self.allowUnsandboxedExecution = allowUnsandboxedExecution
    self.useSandboxedBash = useSandboxedBash
    self.debugLogger = debugLogger
    self.skillRegistry = skillRegistry
    self.questionHandler = questionHandler
  }
}
