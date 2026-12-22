import Foundation
import PerchCore

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  @preconcurrency import Glibc
#endif

public struct PromptRenderState: Sendable {
  public var previousHeight: Int = 0
  public var previousTopHeight: Int = 0
  public var previousBottomMenuHeight: Int = 0
  public var previousCursorLine: Int = 0
  /// 首次渲染（`previousHeight == 0`）時的基準高度（一般為 4，若附帶執行狀態列則為 5）。
  public var baselineHeight: Int = 4
  /// 記錄輸出視窗（輸入框上方）最近印出的原始文字區塊，供終端機視窗尺寸變更 (SIGWINCH) 時重新依新欄寬排版。
  public var rawOutputs: [String] = []
  /// 記錄輸出視窗（輸入框上方）最近印出的每一行內容（每個元素代表單一終端機列），
  /// 當子選單、展開面板或多行輸入縮減 (`shrink > 0`) 時，用於還原被暫時覆蓋的輸出文字。
  public var aboveLines: [String] = []
  /// 啟動、`/clear` 或 `/new` 後，最後一列實際輸出文字與底部基準提示框頂端 (`rows - 3`) 之間尚未被填滿的空白列數。
  /// 當有新輸出印出時，會優先從最後一列輸出下方開始往下填滿此空白區，直到填滿後才開始捲動畫面。
  public var remainingBottomPadding: Int = 0
  /// 標記 `buildClearPromptSequence` 是否已將終端機游標上移至 `remainingBottomPadding` 空白區頂端（緊鄰最後一列輸出下方）。
  public var isCursorAboveBottomPadding: Bool = false

  public var previousMenuHeight: Int {
    get { previousTopHeight }
    set { previousTopHeight = newValue }
  }

  public init(
    previousHeight: Int = 0,
    previousTopHeight: Int = 0,
    previousBottomMenuHeight: Int = 0,
    previousCursorLine: Int = 0,
    baselineHeight: Int = 4,
    rawOutputs: [String] = [],
    aboveLines: [String] = [],
    remainingBottomPadding: Int = 0,
    isCursorAboveBottomPadding: Bool = false
  ) {
    self.previousHeight = previousHeight
    self.previousTopHeight = previousTopHeight
    self.previousBottomMenuHeight = previousBottomMenuHeight
    self.previousCursorLine = previousCursorLine
    self.baselineHeight = baselineHeight
    self.rawOutputs = rawOutputs
    self.aboveLines = aboveLines
    self.remainingBottomPadding = remainingBottomPadding
    self.isCursorAboveBottomPadding = isCursorAboveBottomPadding
  }

  public init(previousHeight: Int, previousMenuHeight: Int, previousCursorLine: Int) {
    self.previousHeight = previousHeight
    self.previousTopHeight = previousMenuHeight
    self.previousBottomMenuHeight = 0
    self.previousCursorLine = previousCursorLine
    self.baselineHeight = 4
    self.rawOutputs = []
    self.aboveLines = []
    self.remainingBottomPadding = 0
    self.isCursorAboveBottomPadding = false
  }

  /// 將印在輸入框上方的輸出文字拆分為單一終端機列並寫入 `aboveLines` 緩衝區；
  /// 若下方仍有尚未填滿的 `remainingBottomPadding` 空白列，同步扣減對應列數。
  @discardableResult
  public mutating func recordOutput(
    _ text: String,
    cols: Int = 80,
    maxStoredLines: Int = 10_000,
    maxStoredRawOutputs: Int = 2_000
  ) -> Int {
    rawOutputs.append(text)
    if rawOutputs.count > maxStoredRawOutputs {
      rawOutputs.removeFirst(rawOutputs.count - maxStoredRawOutputs)
    }

    let safeCols = max(10, cols)
    let rawLines = text.components(separatedBy: "\n")
    var addedRows = 0
    for rawLine in rawLines {
      let wrapped = Self.splitIntoTerminalRows(rawLine, maxCols: safeCols)
      aboveLines.append(contentsOf: wrapped)
      addedRows += wrapped.count
    }
    if remainingBottomPadding > 0 {
      remainingBottomPadding = max(0, remainingBottomPadding - addedRows)
    }
    if aboveLines.count > maxStoredLines {
      aboveLines.removeFirst(aboveLines.count - maxStoredLines)
    }
    return addedRows
  }

  /// 當終端機視窗寬度改變時，根據儲存的原始輸出文字依最新欄寬重新拆解每一列
  public mutating func recomputeAboveLines(cols: Int, maxStoredLines: Int = 10_000) {
    guard !rawOutputs.isEmpty else { return }
    let safeCols = max(10, cols)
    var newAbove: [String] = []
    for raw in rawOutputs {
      let rawLines = raw.components(separatedBy: "\n")
      for rawLine in rawLines {
        let wrapped = Self.splitIntoTerminalRows(rawLine, maxCols: safeCols)
        newAbove.append(contentsOf: wrapped)
      }
    }
    if newAbove.count > maxStoredLines {
      newAbove.removeFirst(newAbove.count - maxStoredLines)
    }
    self.aboveLines = newAbove
  }

  /// 包含實際輸出列與下方尚未填滿的 `remainingBottomPadding` 空白列之完整輸出視窗緩衝區。
  private var virtualOutputLines: [String] {
    guard remainingBottomPadding > 0 else { return aboveLines }
    return aboveLines + Array(repeating: "", count: remainingBottomPadding)
  }

  /// 查詢指定終端機列 (`1 ... totalRows`) 在輸入框展開前原本顯示的輸出視窗文字。
  public func restoredOutputLine(atRow row: Int, totalRows: Int) -> String? {
    let outputBottomRow = totalRows - max(4, baselineHeight)
    guard row >= 1, row <= outputBottomRow else { return nil }
    let lines = virtualOutputLines
    let distanceFromBottom = outputBottomRow - row
    let index = lines.count - 1 - distanceFromBottom
    guard index >= 0, index < lines.count else { return nil }
    let line = lines[index]
    return line.isEmpty ? nil : line
  }

  /// 計算當提示框高度為 `promptHeight` 時，上方輸出視窗 (`Rows 1 ... visibleOutputRows`) 應顯示的每一列內容。
  /// - 若 `virtualOutputLines` 尾端有空白補齊列（例如剛啟動時的底部墊高空行），優先消耗空白列，使上方標題與輸出保持不動；
  /// - 若輸出文字已靠近提示框頂端，展開提示框時會將最後幾列輸出往上推移，使最新一列輸出始終緊貼提示框上緣而不被遮蓋；
  ///   當提示框縮回時，上方輸出視窗自動往下拉回原位。
  public func visibleOutputWindowLines(
    forPromptHeight promptHeight: Int,
    totalRows: Int,
    scrollOffsetFromBottom: Int = 0
  ) -> [String] {
    let effectivePromptHeight = min(totalRows, promptHeight)
    let visibleOutputRows = max(0, totalRows - effectivePromptHeight)
    guard visibleOutputRows > 0 else { return [] }

    let baseHeight = max(4, min(totalRows, baselineHeight))
    let extra = max(0, effectivePromptHeight - baseHeight)
    let lines = virtualOutputLines

    var trailingBlankPadding = 0
    for line in lines.reversed() {
      if line.isEmpty {
        trailingBlankPadding += 1
      } else {
        break
      }
    }

    let absorbed = min(extra, trailingBlankPadding)
    let maxOffset = max(0, lines.count - absorbed - visibleOutputRows)
    let effectiveOffset = min(max(0, scrollOffsetFromBottom), maxOffset)
    let endIndex = max(0, lines.count - absorbed - effectiveOffset)
    let startIndex = max(0, endIndex - visibleOutputRows)
    let slice = Array(lines[startIndex..<endIndex])
    if slice.count < visibleOutputRows {
      return Array(repeating: "", count: visibleOutputRows - slice.count) + slice
    }
    return slice
  }

  /// 將單行字串（可能包含 ANSI 跳脫序列）依終端機寬度拆分為不超過 `maxCols` 的列，避免還原時自動換行。
  static func splitIntoTerminalRows(_ line: String, maxCols: Int) -> [String] {
    guard !line.isEmpty else { return [""] }
    guard line.visibleDisplayWidth > maxCols else { return [line] }

    var rows: [String] = []
    var currentChunk = ""
    var currentWidth = 0
    var activeANSI = ""
    var idx = line.startIndex

    while idx < line.endIndex {
      let ch = line[idx]
      if ch == "\u{001B}" {
        let start = idx
        idx = line.index(after: idx)
        if idx < line.endIndex && line[idx] == "[" {
          idx = line.index(after: idx)
          while idx < line.endIndex {
            let scalar = line[idx].unicodeScalars.first?.value ?? 0
            idx = line.index(after: idx)
            if scalar >= 0x40 && scalar <= 0x7E {
              break
            }
          }
        }
        let seq = String(line[start..<idx])
        currentChunk += seq
        if seq == "\u{001B}[0m" || seq == "\u{001B}[m" {
          activeANSI = ""
        } else {
          activeANSI += seq
        }
        continue
      }

      let w = ch.displayWidth
      if currentWidth + w > maxCols && currentWidth > 0 {
        rows.append(currentChunk + (activeANSI.isEmpty ? "" : "\u{001B}[0m"))
        currentChunk = activeANSI
        currentWidth = 0
      }
      currentChunk.append(ch)
      currentWidth += w
      idx = line.index(after: idx)
    }

    if !currentChunk.isEmpty || rows.isEmpty {
      rows.append(currentChunk)
    }
    return rows
  }
}

public enum PerchTheme {
  public static let prompt: String = "> ".blue.bold

  public static let nestLogo: [String] = [
    " ╭─────╮ ".bgSwiftOrange,
    " │ (o> │ ".bgSwiftOrange,
    " │ ═╦═ │ ".bgSwiftOrange,
    " ╰──╨──╯ ".bgSwiftOrange,
  ]

  public static func headerLines(workspacePath: String, sandboxName: String) -> [String] {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let displayPath =
      workspacePath.hasPrefix(home)
      ? "~" + workspacePath.dropFirst(home.count)
      : workspacePath

    return [
      nestLogo[0] + "  " + "perch".bold.blue + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
        + "[\(sandboxName)]".gray,
      nestLogo[1] + "  " + "Minimalist Sandboxed AI Coding Agent Harness".dim,
      nestLogo[2] + "  " + "Type ".dim + "/".blue + " for commands, ".dim + "Tab".blue
        + " to complete, ".dim + "exit".gray + " to quit.".dim,
      nestLogo[3] + "  " + "Workspace locked in sandbox • Zero-trust boundary".dim,
      "",
    ]
  }

  public static func printHeader(workspacePath: String, sandboxName: String) {
    for line in headerLines(workspacePath: workspacePath, sandboxName: sandboxName) {
      print(line)
    }
  }

  public static let maxVisibleCommandItems: Int = 5
  public static let maxCommandMenuHeight: Int = maxVisibleCommandItems + 1

  public static func renderCommandMenu(
    menu: CommandMenuState,
    maxCols: Int
  ) -> [String] {
    guard menu.isVisible, !menu.filteredCommands.isEmpty else { return [] }

    let maxVisibleItems = maxVisibleCommandItems
    let totalItems = menu.filteredCommands.count
    let selectedIndex = menu.selectedIndex

    // Calculate the window of items to show so selected item is always visible
    let startIndex: Int
    if totalItems <= maxVisibleItems {
      startIndex = 0
    } else if selectedIndex < maxVisibleItems / 2 {
      // Near the top: show first items
      startIndex = 0
    } else if selectedIndex >= totalItems - maxVisibleItems / 2 {
      // Near the bottom: show last items
      startIndex = totalItems - maxVisibleItems
    } else {
      // In the middle: center the selected item
      startIndex = selectedIndex - maxVisibleItems / 2
    }

    let endIndex = min(startIndex + maxVisibleItems, totalItems)
    let visibleItems = Array(menu.filteredCommands[startIndex..<endIndex])

    var result: [String] = []
    let title = "  Commands (Tab to complete, ↑↓ to navigate)".dim
    result.append(title)

    for (relativeIndex, item) in visibleItems.enumerated() {
      let absoluteIndex = startIndex + relativeIndex
      let isSelected = absoluteIndex == menu.selectedIndex
      let pointer = isSelected ? "❯".blue.bold : " "

      // 檔案選單（@ 觸發）的檔名較長，採用 60 字元寬度對齊；
      // 指令選單（/ 觸發）維持 20 字元寬度。
      let namePadding: Int
      switch menu.activeTrigger {
      case .file:
        namePadding = 60
      case .command, .none:
        namePadding = 20
      }
      let paddedName = item.name.padding(toLength: namePadding, withPad: " ", startingAt: 0)
      let nameStyled = isSelected ? paddedName.bold.blue : paddedName.bold

      // 計算可用於描述的剩餘寬度：扣除前綴、指標、名稱欄位與分隔空格
      let prefixLen = 5  // "   ❯ " 的固定長度（不計 ANSI 轉義）
      let paddedLen = paddedName.visibleDisplayWidth
      let descMaxLen = max(0, maxCols - prefixLen - paddedLen - 1)
      let desc = String(item.description.prefix(descMaxLen)).dim
      let row = desc.isEmpty ? "   \(pointer) \(nameStyled)" : "   \(pointer) \(nameStyled) \(desc)"
      result.append(row)
    }

    return result
  }

  // MARK: - Media Attachments Formatter (Antigravity-CLI Style)

  public static func formatFileSize(_ bytes: Int) -> String {
    if bytes < 1024 {
      return "\(bytes) B"
    } else if bytes < 1024 * 1024 {
      let kb = Double(bytes) / 1024.0
      return "\(Int(round(kb))) KB"
    } else {
      let mb = Double(bytes) / (1024.0 * 1024.0)
      return String(format: "%.1f MB", mb)
    }
  }

  public static func renderMediaAttachmentLines(
    attachments: [Attachment],
    isExpanded: Bool,
    includeHints: Bool = true
  ) -> [String] {
    guard !attachments.isEmpty else { return [] }

    let count = attachments.count
    let arrow = isExpanded ? "▾" : "▸"
    let clip = "📎"
    let hint =
      includeHints
      ? (isExpanded ? "   (ctrl+o to collapse)".dim : "   (ctrl+o to expand)".dim)
      : ""

    var lines: [String] = []

    if count == 1, let first = attachments.first {
      let sizeStr = formatFileSize(first.data.count)
      let desc = "1 media attached (file, \(sizeStr), \(first.mimeType))"
      lines.append("  \(arrow) \(clip) \(desc)\(hint)")
    } else {
      let desc = "\(count) media attached"
      lines.append("  \(arrow) \(clip) \(desc)\(hint)")
    }

    if isExpanded {
      for att in attachments {
        let sizeStr = formatFileSize(att.data.count)
        lines.append("    • \(att.relativePath) (\(sizeStr), \(att.mimeType))".dim)
      }
    }

    return lines
  }

  // MARK: - Scrolling Terminal Prompt Renderer (Antigravity-CLI Style)

  public static func renderPrompt(
    inputLines: [String],
    cursorLine: Int,
    cursorCol: Int,
    modelName: String,
    reasoningTier: String,
    isTracing: Bool,
    contextUsedTokens: Int = 0,
    contextWindow: Int = 128_000,
    commandMenu: CommandMenuState?,
    executionStatus: String? = nil,
    expandedPanel: [String]? = nil,
    mediaLines: [String]? = nil,
    hasLastToolOutput: Bool = false,
    isLastOutputExpanded: Bool = false,
    isHistoryFocused: Bool = false,
    state: inout PromptRenderState
  ) {
    guard TerminalWindow.isTTY else { return }

    let (rows, cols) = TerminalWindow.size()
    let sequence = buildPromptRenderSequence(
      rows: rows,
      cols: cols,
      inputLines: inputLines,
      cursorLine: cursorLine,
      cursorCol: cursorCol,
      modelName: modelName,
      reasoningTier: reasoningTier,
      isTracing: isTracing,
      contextUsedTokens: contextUsedTokens,
      contextWindow: contextWindow,
      commandMenu: commandMenu,
      executionStatus: executionStatus,
      expandedPanel: expandedPanel,
      mediaLines: mediaLines,
      hasLastToolOutput: hasLastToolOutput,
      isLastOutputExpanded: isLastOutputExpanded,
      isHistoryFocused: isHistoryFocused,
      state: &state
    )
    print(sequence, terminator: "")
  }

  /// 產生完整提示框與子選單的 ANSI 控制序列，並更新 `PromptRenderState`。
  /// - 無子選單時，狀態列永遠位於終端機最底列 (`rows`)，其上依序為下分隔線 (`rows - 1`) 與輸入框 (`rows - 2`)。
  /// - 開啟子選單、展開面板或新增多行時，提示框自底部錨點向上展開 (`linesUp` 包含 `growth`)，不觸發終端機捲動；
  ///   關閉或縮減時，自動還原上方輸出視窗被暫時覆蓋的列並將輸入框移回最底部，零位移且不注入多餘換行。
  public static func buildPromptRenderSequence(
    rows: Int,
    cols: Int,
    inputLines: [String],
    cursorLine: Int,
    cursorCol: Int,
    modelName: String,
    reasoningTier: String,
    isTracing: Bool = false,
    contextUsedTokens: Int = 0,
    contextWindow: Int = 128_000,
    commandMenu: CommandMenuState? = nil,
    executionStatus: String? = nil,
    expandedPanel: [String]? = nil,
    mediaLines: [String]? = nil,
    hasLastToolOutput: Bool = false,
    isLastOutputExpanded: Bool = false,
    isHistoryFocused: Bool = false,
    state: inout PromptRenderState
  ) -> String {
    // 1. Format Top Lines (Media Attachments, Expanded Panel or Running Status; Command Menu is below Lower Separator)
    var topLines: [String] = []
    if let media = mediaLines, !media.isEmpty {
      topLines.append(contentsOf: media)
    }
    if let panel = expandedPanel, !panel.isEmpty {
      topLines.append(contentsOf: panel)
    } else if let status = executionStatus {
      topLines.append(" " + status)
    }
    let topHeight = topLines.count

    // Format Submenu Lines (Below the Lower Separator, borderless)
    let rawMenuLines = commandMenu.map { renderCommandMenu(menu: $0, maxCols: cols) } ?? []
    let maxMenuLines = max(0, rows - 7)
    let submenuLines = Array(rawMenuLines.prefix(maxMenuLines))
    let bottomMenuHeight = submenuLines.count

    // 固定底部：根據終端機高度，確保輸入框與狀態列永遠錨定於畫面最下方
    let inputBlockHeight = inputLines.count + 2  // 輸入框 + 上下分隔線
    let statusBarHeight = 1  // 底部狀態列
    let fixedBottomHeight = inputBlockHeight + statusBarHeight + bottomMenuHeight
    let maxTopHeight = max(0, rows - fixedBottomHeight - 1)

    // 若上方資訊超過可用空間，只保留最後幾行（最新內容），避免把輸入框往中間擠
    if topHeight > maxTopHeight {
      let drop = topHeight - maxTopHeight
      topLines = Array(topLines.dropFirst(drop))
    }

    let currentHeight = topLines.count + inputLines.count + bottomMenuHeight + 3

    var out = ""

    // 2. If previously rendered, move cursor to new top of prompt area anchored at bottom
    if state.previousHeight > 0 {
      let effectivePrevHeight = min(rows, state.previousHeight)
      let effectiveCurHeight = min(rows, currentHeight)
      let linesToOldTop = state.previousTopHeight + 1 + state.previousCursorLine
      let delta = effectiveCurHeight - effectivePrevHeight

      let prevWindow = state.visibleOutputWindowLines(
        forPromptHeight: effectivePrevHeight,
        totalRows: rows
      )
      let curWindow = state.visibleOutputWindowLines(
        forPromptHeight: effectiveCurHeight,
        totalRows: rows
      )
      let commonCount = min(prevWindow.count, curWindow.count)
      let windowShifted =
        delta != 0 && prevWindow.prefix(commonCount) != curWindow.prefix(commonCount)

      if windowShifted {
        // 輸出視窗文字因提示框展開而往上推移，或因提示框縮回而往下拉回原位：
        // 從舊游標列移動至畫面第 1 列第 1 欄，重繪上方輸出視窗 (Rows 1 ... curWindow.count)，
        // 重繪後游標自然停在提示框新頂端 (Row curWindow.count + 1, Col 1)，且不觸發終端機 scrollback。
        let oldTopRow = max(1, rows - effectivePrevHeight + 1)
        let oldCursorRow = oldTopRow + linesToOldTop
        let linesUpToRow1 = max(0, oldCursorRow - 1)
        if linesUpToRow1 > 0 {
          out += "\u{001B}[\(linesUpToRow1)A"
        }
        out += "\u{001B}[1G"
        for oLine in curWindow {
          out += "\u{001B}[2K" + oLine + (oLine.isEmpty ? "" : "\u{001B}[0m") + "\n"
        }
      } else if delta >= 0 {
        // 高度不變，或上方尚有足夠空白墊高列可吸收生長：直接向上移動 linesToOldTop + growth 列至新頂部
        let linesUp = linesToOldTop + delta
        if linesUp > 0 {
          out += "\u{001B}[\(linesUp)A"
        }
        out += "\u{001B}[1G"
      } else {
        // 高度縮減且輸出視窗未發生上下推移（上方為空白墊高列）：清空釋出的 shrink 列並下移至新頂部
        if linesToOldTop > 0 {
          out += "\u{001B}[\(linesToOldTop)A"
        }
        out += "\u{001B}[1G"

        let shrink = -delta
        let oldTopRow = max(1, rows - effectivePrevHeight + 1)
        for i in 0..<shrink {
          let row = oldTopRow + i
          if let restored = state.restoredOutputLine(atRow: row, totalRows: rows) {
            out += "\u{001B}[2K" + restored + "\u{001B}[0m\u{001B}[1B\u{001B}[1G"
          } else {
            out += "\u{001B}[2K\u{001B}[1B"
          }
        }
      }
    } else {
      let effectiveCurHeight = min(rows, currentHeight)
      let extraHeight = max(0, effectiveCurHeight - 4)
      let absorbedExtra = min(state.remainingBottomPadding, extraHeight)
      let unabsorbedExtra = extraHeight - absorbedExtra
      state.baselineHeight = 4 + unabsorbedExtra
      if state.isCursorAboveBottomPadding {
        let padDown = max(0, state.remainingBottomPadding - absorbedExtra)
        if padDown > 0 {
          out += String(repeating: "\n", count: padDown)
        }
        state.isCursorAboveBottomPadding = false
      }
    }

    // 3. Print Top Lines (Expanded Panel or Running Status)
    for mLine in topLines {
      out += "\u{001B}[2K" + mLine + "\n"
    }

    // 4. Upper Separator
    let hr = String(repeating: "─", count: max(10, cols)).gray
    out += "\u{001B}[2K" + hr + "\n"

    // 5. Input Lines (remains clean inside the input box)
    for (idx, inLine) in inputLines.enumerated() {
      let isFirst = idx == 0
      let prefix = isFirst ? prompt : "  "
      out += "\u{001B}[2K" + prefix + inLine + "\n"
    }

    // 6. Lower Separator
    out += "\u{001B}[2K" + hr + "\n"

    // 7. Submenu Lines (Commands menu below the lower separator without borders)
    for sLine in submenuLines {
      out += "\u{001B}[2K" + sLine + "\n"
    }

    // 8. Status Bar (with Context Usage & Percentage)
    let ctxPct =
      contextWindow > 0 ? (Double(contextUsedTokens) / Double(contextWindow) * 100.0) : 0.0
    let pctStr = String(format: "%.1f", ctxPct)
    let ctxStatus =
      "ctx: ".dim + "\(contextUsedTokens.formatTokenCount)/\(contextWindow.formatTokenCount)".blue
      + " (\(pctStr)%)".yellow
    let tracingStatus = isTracing ? "  •  tracing: ".dim + "ON".bold.magenta : ""
    let ctrlOStatus =
      hasLastToolOutput
      ? (isLastOutputExpanded ? "  •  Ctrl+O: Collapse".blue : "  •  Ctrl+O: Output".dim)
      : ""

    let leftStatus: String
    let plainLeft: String
    if isHistoryFocused {
      plainLeft =
        " [History] ↑↓/jk: scroll • ^U/^D: ½pg • g/G: top/bot • Tab/Esc: input"
      leftStatus = plainLeft.yellow.bold
    } else if executionStatus != nil {
      plainLeft = " [Running] Pre-type your next prompt"
      leftStatus = plainLeft.dim.yellow
    } else {
      plainLeft = " /model to switch  •  /skills for skills  •  /help for guide"
      leftStatus = plainLeft.dim
    }
    let rightStatus =
      ctxStatus + "  •  " + "model: ".dim + modelName.bold.blue + "  •  " + "reasoning: ".dim
      + reasoningTier.bold.yellow
      + tracingStatus + ctrlOStatus + " "

    let plainTracing = isTracing ? "  •  tracing: ON" : ""
    let plainCtrlO =
      hasLastToolOutput
      ? (isLastOutputExpanded ? "  •  Ctrl+O: Collapse" : "  •  Ctrl+O: Output") : ""
    let plainCtx =
      "ctx: \(contextUsedTokens.formatTokenCount)/\(contextWindow.formatTokenCount) (\(pctStr)%)"
    let plainRight =
      "\(plainCtx)  •  model: \(modelName)  •  reasoning: \(reasoningTier)\(plainTracing)\(plainCtrlO) "
    let leftW = plainLeft.visibleDisplayWidth
    let rightW = plainRight.visibleDisplayWidth
    let statusBar: String
    if isHistoryFocused && leftW + 1 + rightW > cols {
      let leftBudget = max(0, cols - 1 - rightW)
      if leftBudget >= 15 {
        let truncatedLeft =
          (PromptRenderState.splitIntoTerminalRows(leftStatus, maxCols: leftBudget).first ?? "")
          + "\u{001B}[0m"
        let pad = max(1, cols - truncatedLeft.visibleDisplayWidth - rightW)
        statusBar = truncatedLeft + String(repeating: " ", count: pad) + rightStatus
      } else {
        statusBar =
          (PromptRenderState.splitIntoTerminalRows(
            leftStatus + " " + rightStatus, maxCols: max(10, cols)
          )
          .first ?? leftStatus) + "\u{001B}[0m"
      }
    } else {
      let spaceCount = max(1, cols - leftW - rightW)
      statusBar =
        leftStatus + "".padding(toLength: spaceCount, withPad: " ", startingAt: 0) + rightStatus
    }
    out += "\u{001B}[2K" + statusBar

    // 10. Move cursor back up to active input line
    let linesFromBottom = 2 + bottomMenuHeight + (inputLines.count - 1 - cursorLine)
    if linesFromBottom > 0 {
      out += "\u{001B}[\(linesFromBottom)A"
    }

    // 11. Position cursor at active column (hide cursor when browsing history)
    out += isHistoryFocused ? "\u{001B}[?25l" : "\u{001B}[?25h"
    let activeLine =
      (cursorLine < inputLines.count) ? inputLines[cursorLine] : ""
    let prefixWidth = activeLine.displayPrefixWidth(upTo: cursorCol)
    let cursorColumn = 1 + 2 + prefixWidth
    out += "\u{001B}[\(cursorColumn)G"

    // 12. Update state (使用截斷後的 topLines.count，與實際渲染行數一致)
    state.previousHeight = currentHeight
    state.previousTopHeight = topLines.count
    state.previousBottomMenuHeight = bottomMenuHeight
    state.previousCursorLine = cursorLine

    return out
  }

  /// Flicker-free execution spinner update: updates ONLY the status line without touching separators
  public static func updateSpinnerOnly(
    status: String,
    cursorLine: Int,
    cursorColumn: Int = 1,
    state: inout PromptRenderState
  ) {
    guard TerminalWindow.isTTY, state.previousHeight > 0, state.previousTopHeight == 1 else {
      return
    }
    let linesUp = 1 + 1 + cursorLine
    let (_, cols) = TerminalWindow.size()
    let maxStatusLen = max(10, cols - 3)
    let safeStatus =
      (status.count > maxStatusLen) ? String(status.prefix(maxStatusLen)) : status

    TerminalWindow.moveCursorUp(linesUp)
    TerminalWindow.moveCursorToColumn(1)
    print("\u{001B}[2K " + safeStatus, terminator: "")
    TerminalWindow.moveCursorDown(linesUp)
    TerminalWindow.moveCursorToColumn(cursorColumn)
  }

  /// 產生清除目前提示框並將游標歸位至基準提示框頂端（`rows - baselineHeight + 1`）的 ANSI 控制序列。
  /// 若清除前提示框因開啟子選單、展開面板或多行輸入而高於基準高度，會先將上方被往上推移的輸出視窗拉回基準位置，
  /// 確保後續 `printAbovePrompt` 與 `renderPrompt` 永遠將輸入框錨定於最底部。
  public static func buildClearPromptSequence(
    rows: Int,
    state: inout PromptRenderState
  ) -> String {
    guard state.previousHeight > 0 else { return "" }
    var out = "\u{001B}[?25h"
    let linesToOldTop = state.previousTopHeight + 1 + state.previousCursorLine
    let effectivePrevHeight = min(rows, state.previousHeight)
    let baseHeight = max(4, min(rows, state.baselineHeight))
    let extraTopRows = max(0, effectivePrevHeight - baseHeight)

    if extraTopRows > 0 {
      let prevWindow = state.visibleOutputWindowLines(
        forPromptHeight: effectivePrevHeight,
        totalRows: rows
      )
      let baseWindow = state.visibleOutputWindowLines(
        forPromptHeight: baseHeight,
        totalRows: rows
      )
      let commonCount = min(prevWindow.count, baseWindow.count)
      let windowShifted = prevWindow.prefix(commonCount) != baseWindow.prefix(commonCount)

      if windowShifted {
        let oldTopRow = max(1, rows - effectivePrevHeight + 1)
        let oldCursorRow = oldTopRow + linesToOldTop
        let linesUpToRow1 = max(0, oldCursorRow - 1)
        if linesUpToRow1 > 0 {
          out += "\u{001B}[\(linesUpToRow1)A"
        }
        out += "\u{001B}[1G"
        for oLine in baseWindow {
          out += "\u{001B}[2K" + oLine + (oLine.isEmpty ? "" : "\u{001B}[0m") + "\n"
        }
      } else {
        if linesToOldTop > 0 {
          out += "\u{001B}[\(linesToOldTop)A"
        }
        out += "\u{001B}[1G"
        let oldTopRow = max(1, rows - effectivePrevHeight + 1)
        for i in 0..<extraTopRows {
          let row = oldTopRow + i
          if let restored = state.restoredOutputLine(atRow: row, totalRows: rows) {
            out += "\u{001B}[2K" + restored + "\u{001B}[0m\u{001B}[1B\u{001B}[1G"
          } else {
            out += "\u{001B}[2K\u{001B}[1B"
          }
        }
      }
    } else {
      if linesToOldTop > 0 {
        out += "\u{001B}[\(linesToOldTop)A"
      }
      out += "\u{001B}[1G"
    }

    out += "\u{001B}[J"
    let padUp = min(max(0, rows - baseHeight), max(0, state.remainingBottomPadding))
    if padUp > 0 {
      out += "\u{001B}[\(padUp)A\u{001B}[1G"
      state.isCursorAboveBottomPadding = true
    } else {
      state.isCursorAboveBottomPadding = false
    }
    state.previousHeight = 0
    state.previousTopHeight = 0
    state.previousBottomMenuHeight = 0
    state.previousCursorLine = 0
    state.baselineHeight = 4
    return out
  }

  public static func clearPrompt(rows: Int? = nil, state: inout PromptRenderState) {
    guard TerminalWindow.isTTY, state.previousHeight > 0 else { return }
    let effectiveRows = rows ?? TerminalWindow.size().rows
    let sequence = buildClearPromptSequence(rows: effectiveRows, state: &state)
    print(sequence, terminator: "")
  }

  // MARK: - Tracing Box Formatter

  public static func formatTraceBox(title: String, content: String, maxCols: Int = 80) -> String {
    let header =
      "┌── [\(title)] ".bold.magenta
      + String(repeating: "─", count: max(0, maxCols - title.count - 8)).magenta
    let lines = content.components(separatedBy: "\n")
    var formatted: [String] = [header]
    for line in lines {
      formatted.append("│ ".magenta + line)
    }
    let footer =
      "└".magenta + "".padding(toLength: max(0, maxCols - 2), withPad: "─", startingAt: 0).magenta
    formatted.append(footer)
    return formatted.joined(separator: "\n")
  }

  public static func tokenSummaryString(_ usage: TokenUsage, maxCols: Int = 80) -> String {
    let label = "⚡ tokens: "
    let summary = usage.summaryString
    let plain = label + summary
    let width = plain.visibleDisplayWidth
    let padding = max(0, maxCols - width)
    return "".padding(toLength: padding, withPad: " ", startingAt: 0) + label.yellow.bold
      + summary.dim
  }

  /// 將 token 使用量格式化為靠右對齊單一行（已消除 completed in 訊息以減少雜訊）
  public static func tokenAndCompletionString(
    _ usage: TokenUsage,
    completionMs: Int? = nil,
    maxCols: Int = 80
  ) -> String {
    tokenSummaryString(usage, maxCols: maxCols)
  }

  // MARK: - Legacy Fullscreen (retained for backward compatibility)

  public static func renderFullScreen(
    workspacePath: String,
    sandboxName: String,
    modelName: String,
    reasoningTier: String,
    history: [String],
    inputLines: [String] = [""],
    cursorLine: Int = 0,
    cursorCol: Int = 0,
    commandMenu: CommandMenuState? = nil
  ) {
    guard TerminalWindow.isTTY else {
      return
    }

    let (rows, cols) = TerminalWindow.size()
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let displayPath =
      workspacePath.hasPrefix(home)
      ? "~" + workspacePath.dropFirst(home.count)
      : workspacePath

    TerminalWindow.clearAndHome()

    let line1 =
      nestLogo[0] + "  " + "perch".bold.blue + " " + "0.1.0".gray + "  " + displayPath.dim + "  "
      + "[\(sandboxName)]".gray
    let line2 = nestLogo[1] + "  " + "Minimalist Sandboxed AI Coding Agent Harness".dim
    let line3 =
      nestLogo[2] + "  " + "Type ".dim + "/".blue + " for commands, ".dim + "Tab".blue
      + " to complete, ".dim + "exit".gray + " to quit.".dim
    let line4 = nestLogo[3] + "  " + "Workspace locked in sandbox • Zero-trust boundary".dim

    print(line1)
    print(line2)
    print(line3)
    print(line4)

    let hr = String(repeating: "─", count: max(10, cols)).gray
    print(hr)

    let menuLines = commandMenu.map { renderCommandMenu(menu: $0, maxCols: cols) } ?? []
    let menuHeight = menuLines.count
    let inputHeight = max(1, min(inputLines.count, 8))

    let contentHeight = max(1, rows - 8 - menuHeight - inputHeight)
    let visibleLines: [String]
    if history.count > contentHeight {
      visibleLines = Array(history.suffix(contentHeight))
    } else {
      visibleLines = history
    }

    for line in visibleLines {
      print(line)
    }

    let padding = contentHeight - visibleLines.count
    if padding > 0 {
      for _ in 0..<padding {
        print()
      }
    }

    print(hr)

    let displayInputLines = Array(inputLines.suffix(inputHeight))
    for (idx, inLine) in displayInputLines.enumerated() {
      let isFirst = idx == 0 && (inputLines.count <= inputHeight)
      let prefix = isFirst ? prompt : "  "
      print(prefix + inLine)
    }

    print(hr)

    for mLine in menuLines {
      print(mLine)
    }

    let leftStatus = " /model to switch  •  /help for guide".dim
    let rightStatus =
      "model: ".dim + modelName.bold.blue + "  •  " + "reasoning: ".dim + reasoningTier.bold.yellow
      + " "

    let plainLeft = " /model to switch  •  /help for guide"
    let plainRight = "model: \(modelName)  •  reasoning: \(reasoningTier) "
    let spaceCount = max(1, cols - plainLeft.count - plainRight.count)
    let statusBar =
      leftStatus + "".padding(toLength: spaceCount, withPad: " ", startingAt: 0) + rightStatus
    print(statusBar, terminator: "")

    let activeCursorLine = min(cursorLine, inputHeight - 1)
    let cursorRow = rows - 1 - menuHeight - (inputHeight - activeCursorLine)

    let activeLine = (cursorLine < inputLines.count) ? inputLines[cursorLine] : ""
    let prefixWidth = activeLine.displayPrefixWidth(upTo: cursorCol)
    let cursorColumn = 1 + 2 + prefixWidth
    TerminalWindow.moveCursor(row: cursorRow, col: cursorColumn)
  }

  public static func toolInvocationString(name: String, argumentSummary: String) -> String {
    let badge = "●".yellow + " " + name.bold
    let detail = argumentSummary.isEmpty ? "" : " " + argumentSummary.dim
    return badge + detail
  }

  public static func successString(elapsedMs: Int? = nil, customMessage: String? = nil) -> String {
    guard let msg = customMessage, !msg.isEmpty else {
      return ""
    }
    return "✔".green + " " + msg.dim
  }

  /// 讀取技能成功時輸出的黃色單行 log（前面帶有 emoji）
  public static func skillLoadedString(name: String) -> String {
    "  ✅ Skill loaded: \(name)".yellow
  }

  public static func errorString(_ message: String) -> String {
    return "✖".red.bold + " " + message.red
  }

  public static func printToolInvocation(name: String, argumentSummary: String) {
    print(toolInvocationString(name: name, argumentSummary: argumentSummary))
  }

  public static func printSuccess(elapsedMs: Int? = nil, customMessage: String? = nil) {
    let s = successString(elapsedMs: elapsedMs, customMessage: customMessage)
    if !s.isEmpty {
      print(s)
    }
  }

  public static func printError(_ message: String) {
    print(errorString(message))
  }

  public static func formatListOutput(_ rawOutput: String) -> String {
    let lines = rawOutput.components(separatedBy: "\n").filter { !$0.isEmpty }
    guard !lines.isEmpty else { return "  (empty)".dim }

    var formatted: [String] = []
    for (index, line) in lines.enumerated() {
      let isLast = index == lines.count - 1
      let branch = isLast ? "└── " : "├── "

      if line.hasPrefix("[DIR]") {
        let name = line.replacingOccurrences(of: "[DIR]", with: "").trimmingCharacters(
          in: .whitespaces)
        formatted.append("  " + branch.gray + "\(name)/".bold.blue)
      } else if line.hasPrefix("[FILE]") {
        let name = line.replacingOccurrences(of: "[FILE]", with: "").trimmingCharacters(
          in: .whitespaces)
        formatted.append("  " + branch.gray + "\(name)")
      } else {
        formatted.append("  " + branch.gray + line)
      }
    }
    return formatted.joined(separator: "\n")
  }

  /// 將 edit 工具輸出的 diff 內容做色彩處理：
  /// - 刪除行（`-` 開頭）整行上紅色
  /// - 新增行（`+` 開頭）整行上綠色
  /// - 其餘上下文行保持原樣
  public static func formatEditOutput(_ output: String) -> String {
    let allLines = output.components(separatedBy: "\n")

    var formatted: [String] = []
    for line in allLines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("-") || trimmed.hasPrefix("-") {
        // 刪除行（- 開頭）：整行上紅色
        formatted.append(line.red)
      } else if line.hasPrefix("+") || trimmed.hasPrefix("+") {
        // 新增行（+ 開頭）：整行上綠色
        formatted.append(line.green)
      } else {
        formatted.append(line)
      }
    }

    return formatted.joined(separator: "\n")
  }

  /// 將徽章疊加在指定輸出列的右上角，保留左側既有文字（含 ANSI 色彩）並確保總顯示寬度不超過 `cols`。
  public static func overlayTopRightBadge(
    on line: String,
    styledBadge: String,
    badgeDisplayWidth: Int,
    cols: Int
  ) -> String {
    guard cols > 0 else { return "" }
    guard badgeDisplayWidth < cols else {
      return PromptRenderState.splitIntoTerminalRows(styledBadge, maxCols: cols).first ?? ""
    }
    let leftBudget = cols - badgeDisplayWidth
    let truncatedLeft: String
    if line.isEmpty {
      truncatedLeft = ""
    } else {
      truncatedLeft = PromptRenderState.splitIntoTerminalRows(line, maxCols: leftBudget).first ?? ""
    }
    let leftWidth = truncatedLeft.visibleDisplayWidth
    let padSpaces = max(0, leftBudget - leftWidth)
    let resetPrefix = truncatedLeft.contains("\u{001B}[") ? "\u{001B}[0m" : ""
    return truncatedLeft + resetPrefix + String(repeating: " ", count: padSpaces) + styledBadge
  }
}

extension Int {
  public var formatTokenCount: String {
    if self >= 1_000_000 {
      let m = Double(self) / 1_000_000.0
      return m.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(m))M" : String(format: "%.1fM", m)
    } else if self >= 1_000 {
      let k = Double(self) / 1_000.0
      return k.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(k))k" : String(format: "%.1fk", k)
    }
    return "\(self)"
  }
}
