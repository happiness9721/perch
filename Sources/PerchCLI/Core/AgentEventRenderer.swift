import Foundation
import PerchCore

/// 共用的 AgentEvent 顯示渲染器，封裝非互動 (`run`) 與互動 (`interactive`) 模式間
/// 重複的事件顯示邏輯，避免 DRY 違反。
///
/// 輸出目標透過 `output` 閉包抽象化：
/// - 非互動模式：傳入 `{ print($0) }`
/// - 互動模式：傳入 `{ session.printAbovePrompt($0) }`
///
/// 各模式特有的狀態管理（spinner、session 計數器、traceLogger 等）應由呼叫端
/// 在 render 前後自行處理，此處僅負責格式化與輸出內容。
public struct AgentEventRenderer: Sendable {
  /// 輸出閉包：將格式化後的字串輸出到對應終端
  public let output: @Sendable (String) -> Void

  /// 是否顯示 token 使用量
  public let isTokensEnabled: Bool

  /// 顯示輸出時的最大行數
  public let maxOutputLines: Int

  /// 任務完成時是否播放聲音
  public let playCompletionSound: Bool

  public init(
    output: @escaping @Sendable (String) -> Void = { print($0) },
    isTokensEnabled: Bool = false,
    maxOutputLines: Int = TextTruncator.displayMaxLines,
    playCompletionSound: Bool = false
  ) {
    self.output = output
    self.isTokensEnabled = isTokensEnabled
    self.maxOutputLines = maxOutputLines
    self.playCompletionSound = playCompletionSound
  }

  /// 渲染單一 AgentEvent，輸出對應的終端訊息。
  public func render(_ event: AgentEvent) {
    switch event {
    case .modelThinkingStarted, .modelThinkingFinished, .assistantMessagePendingTokens:
      break

    case .usageRecorded(let usage):
      guard isTokensEnabled else { break }
      let cols = TerminalWindow.size().cols
      output(PerchTheme.tokenSummaryString(usage, maxCols: cols))

    case .toolCallStarted(let name, let summary):
      output(PerchTheme.toolInvocationString(name: name, argumentSummary: summary))

    case .toolCallFinished(
      let name, let success, let toolOutput, _, let isFullRead, let skillName):
      if let skillName, success {
        output(PerchTheme.skillLoadedString(name: skillName))
      } else if (name == "read" || name == "view_file") && isFullRead && success {
        // 完整讀取成功時不顯示冗餘訊息，精簡化版面
      } else {
        let displayOutput = name == "edit" ? PerchTheme.formatEditOutput(toolOutput) : toolOutput
        let displayedOutput = TextTruncator.truncateForDisplay(
          displayOutput, maxLines: maxOutputLines)
        if !displayedOutput.isEmpty {
          output(displayedOutput)
        }
      }

      if !success {
        output(PerchTheme.errorString("Blocked or failed"))
      }

    case .assistantMessage(let message):
      let rendered = MarkdownRenderer.render(message)
      output("\n" + rendered + "\n")

    case .modelRetry(let attempt, let maxRetries, let reason):
      output("  [Perch] \(reason), retrying (\(attempt)/\(maxRetries))...".yellow)

    case .taskCompleted:
      if playCompletionSound {
        SoundPlayer.play()
      }
    }
  }
}
