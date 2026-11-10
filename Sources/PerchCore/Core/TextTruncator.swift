import Foundation

/// 統一文字截斷工具，供所有輸出至終端機輸出框的程式碼共用。
/// 確保截斷行數、位元組上限與提示訊息格式一致，避免各處重複實作。
public struct TextTruncator: Sendable {
  /// 螢幕顯示用預設最大行數（附加檔案、工具輸出、模型訊息等）
  public static let displayMaxLines = 10
  /// 工具輸出預設最大行數（比照 ToolResult.defaultMaxOutputLines）
  public static let toolMaxLines = ToolResult.defaultMaxOutputLines
  /// 工具輸出預設最大位元組數（比照 ToolResult.defaultMaxOutputBytes）
  public static let toolMaxBytes = ToolResult.defaultMaxOutputBytes

  /// 截斷文字至不超過 `maxLines` 行，超過時在末尾附上提示訊息。
  /// 若文字已包含截斷提示（避免重複截斷），則不再處理。
  public static func truncateForDisplay(
    _ text: String,
    maxLines: Int = displayMaxLines
  ) -> String {
    guard maxLines > 0 else {
      // 若全部截斷（maxLines <= 0），不顯示任何內容亦不顯示截斷提示文字
      return ""
    }

    let allLines = text.components(separatedBy: "\n")
    guard allLines.count > maxLines else { return text }

    let isAlreadyTruncated = allLines.contains {
      $0.contains("... [") && $0.contains("lines truncated]")
    }
    guard !isAlreadyTruncated else { return text }

    let firstLines = allLines.prefix(maxLines).joined(separator: "\n")
    guard !firstLines.isEmpty else { return "" }
    let remaining = allLines.count - maxLines
    let reset =
      firstLines.contains("\u{001B}[") && !firstLines.hasSuffix("\u{001B}[0m")
        && !firstLines.hasSuffix("\u{001B}[m")
      ? "\u{001B}[0m"
      : ""
    return firstLines + reset + "\n  ... [\(remaining) lines truncated]"
  }

  /// 同時依行數與位元組數截斷工具輸出（比照 `ToolResult.truncated` 行為）。
  public static func truncateToolOutput(
    _ text: String,
    maxLines: Int = toolMaxLines,
    maxBytes: Int = toolMaxBytes
  ) -> String {
    let allLines = text.components(separatedBy: "\n")
    let totalLines = allLines.count
    let totalBytes = text.utf8.count

    guard totalLines > maxLines || totalBytes > maxBytes else { return text }

    var chosenLines: [String] = []
    var currentBytes = 0
    let lineCap = min(totalLines, maxLines)

    for i in 0..<lineCap {
      let line = allLines[i]
      let lineBytes = line.utf8.count + 1  // +1 for newline
      if currentBytes + lineBytes > maxBytes && !chosenLines.isEmpty {
        break
      }
      chosenLines.append(line)
      currentBytes += lineBytes
    }

    let notice =
      "\n\n... [輸出已自動裁減：目前僅顯示前 \(chosenLines.count) 行（共 \(totalLines) 行，\(currentBytes) / \(totalBytes) bytes）。如需檢視其餘內容，請指定行號範圍 (start_line/end_line) 或縮小查詢範圍] ..."

    return chosenLines.joined(separator: "\n") + notice
  }
}
