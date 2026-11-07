import Foundation
import PerchCore

/// Session 選擇互動畫面使用者動作回傳值
public enum SessionSelectScreenAction: Equatable, Sendable {
  case continueRunning
  case resumeSession(id: String)
  case dismiss
}

/// 負責在 REPL 中以 TUI 互動選單展示目前 Workspace 的歷史 Session 清單。
/// 支援：
/// - 上下鍵（↑ / ↓）：選取要恢復的 Session（支援循環導航）
/// - Enter：確認載入選取的 Session
/// - d / Backspace：要求確認刪除 (y/N)
/// - Esc / Ctrl+C：取消離開選單
public final class SessionSelectScreenController: @unchecked Sendable {
  public let workspacePath: String
  public var sessions: [SessionRecord]
  public var selectedIndex: Int
  public var isConfirmingDelete: Bool
  public let language: String?
  public let database: SessionDatabase

  private let dateFormatter: DateFormatter = {
    let df = DateFormatter()
    df.dateFormat = "MM/dd HH:mm"
    return df
  }()

  public init(
    workspacePath: String,
    database: SessionDatabase = .shared,
    language: String? = nil
  ) {
    self.workspacePath = workspacePath
    self.database = database
    self.language = language
    self.sessions = database.listSessions(workspacePath: workspacePath)
    self.selectedIndex = 0
    self.isConfirmingDelete = false
  }

  /// 處理按鍵輸入
  public func handleKey(_ key: TerminalKey) -> SessionSelectScreenAction {
    if isConfirmingDelete {
      switch key {
      case .char("y"), .char("Y"):
        guard selectedIndex < sessions.count else {
          isConfirmingDelete = false
          return .continueRunning
        }
        let targetId = sessions[selectedIndex].id
        try? database.deleteSession(id: targetId)
        sessions.remove(at: selectedIndex)
        if selectedIndex >= sessions.count, !sessions.isEmpty {
          selectedIndex = sessions.count - 1
        }
        isConfirmingDelete = false
        if sessions.isEmpty {
          return .dismiss
        }
        return .continueRunning

      case .char("n"), .char("N"), .escape:
        isConfirmingDelete = false
        return .continueRunning

      case .ctrlC, .ctrlD:
        isConfirmingDelete = false
        return .dismiss

      default:
        return .continueRunning
      }
    }

    switch key {
    case .up:
      if !sessions.isEmpty {
        selectedIndex = (selectedIndex - 1 + sessions.count) % sessions.count
      }
      return .continueRunning

    case .down:
      if !sessions.isEmpty {
        selectedIndex = (selectedIndex + 1) % sessions.count
      }
      return .continueRunning

    case .enter:
      guard selectedIndex < sessions.count else { return .dismiss }
      return .resumeSession(id: sessions[selectedIndex].id)

    case .char("d"), .char("D"), .backspace:
      if !sessions.isEmpty {
        isConfirmingDelete = true
      }
      return .continueRunning

    case .escape, .ctrlC, .ctrlD:
      return .dismiss

    default:
      return .continueRunning
    }
  }

  /// 渲染整個 TUI 選單畫面為包含 ANSI 樣式的文字字串
  public func render(cols: Int = 80) -> String {
    let isEn = language?.lowercased().hasPrefix("en") == true
    var lines: [String] = []

    let title =
      isEn
      ? "─── Resume Session (Workspace) ───"
      : "─── 恢復對話 Session (當前工作區) ───"
    lines.append(title.bold.cyan)

    if sessions.isEmpty {
      let emptyNotice =
        isEn
        ? "  (No saved sessions found in this workspace)"
        : "  (此工作區尚無已存檔的 Session)"
      lines.append(emptyNotice.dim)
      lines.append("")
      let escHelp = isEn ? "  [Esc] Back to prompt" : "  [Esc] 返回輸入框"
      lines.append(escHelp.dim)
      return lines.joined(separator: "\n")
    }

    let guide =
      isEn
      ? "  [↑/↓] Select  [Enter] Resume  [d/Bksp] Delete  [Esc] Cancel"
      : "  [↑/↓] 選擇  [Enter] 恢復對話  [d/Bksp] 刪除  [Esc] 取消"
    lines.append(guide.dim)
    lines.append("")

    for (idx, sess) in sessions.enumerated() {
      let isSelected = (idx == selectedIndex)
      let prefix = isSelected ? "❯ ".cyan.bold : "  "
      let dateStr = dateFormatter.string(from: sess.updatedAt)

      let tokenStr = "\(sess.cumulativeUsage.totalTokens) tokens"
      let metaStr = "(\(sess.messageCount) msgs, \(tokenStr))".dim
      let sessIdShort = String(sess.id.prefix(8)).dim

      // 截斷過長的標題避免折行排版錯亂
      let availableTitleWidth = max(20, cols - 35)
      let displayTitle =
        sess.title.count > availableTitleWidth
        ? String(sess.title.prefix(availableTitleWidth - 3)) + "..."
        : sess.title

      let lineText: String
      if isSelected {
        lineText = "\(prefix)\(dateStr) \(displayTitle.bold) [\(sessIdShort)] \(metaStr)"
      } else {
        lineText = "\(prefix)\(dateStr) \(displayTitle) [\(sessIdShort)] \(metaStr)"
      }
      lines.append(lineText)

      if isSelected && isConfirmingDelete {
        let confirmText =
          isEn
          ? "    ⚠ Delete this session? [y/N]: "
          : "    ⚠ 確定刪除此 Session？[y/N]: "
        lines.append(confirmText.bold.yellow)
      }
    }

    return lines.joined(separator: "\n")
  }
}
