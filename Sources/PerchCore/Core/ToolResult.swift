import Foundation

public struct ToolResult: Sendable, Equatable {
  public let success: Bool
  public let output: String

  public static let defaultMaxOutputLines = 300
  public static let defaultMaxOutputBytes = 16_384  // 16 KB

  public init(success: Bool, output: String) {
    self.success = success
    self.output = output
  }

  public static func success(_ output: String) -> ToolResult {
    ToolResult(success: true, output: output)
  }

  public static func failure(_ output: String) -> ToolResult {
    ToolResult(success: false, output: output)
  }

  /// 若輸出內容超過行數或位元組上限，自動進行智慧裁減，並附帶提示訊息
  public func truncated(
    maxLines: Int = ToolResult.defaultMaxOutputLines,
    maxBytes: Int = ToolResult.defaultMaxOutputBytes
  ) -> ToolResult {
    let allLines = output.components(separatedBy: "\n")
    let totalLines = allLines.count
    let totalBytes = output.utf8.count

    if totalLines <= maxLines && totalBytes <= maxBytes {
      return self
    }

    var chosenLines: [String] = []
    var currentBytes = 0
    let lineCap = min(totalLines, maxLines)

    for i in 0..<lineCap {
      let line = allLines[i]
      let lineBytes = line.utf8.count + 1
      if currentBytes + lineBytes > maxBytes && !chosenLines.isEmpty {
        break
      }
      chosenLines.append(line)
      currentBytes += lineBytes
    }

    let notice =
      "\n\n... [輸出已自動裁減：目前僅顯示前 \(chosenLines.count) 行（共 \(totalLines) 行，\(currentBytes) / \(totalBytes) bytes）。如需檢視其餘內容，請指定行號範圍 (start_line/end_line) 或縮小查詢範圍] ..."

    return ToolResult(
      success: success,
      output: chosenLines.joined(separator: "\n") + notice
    )
  }
}
