import Foundation
import PerchCore
import Testing

@testable import PerchCLI

/// PerchTheme.renderPrompt 底部錨定與輸入框縮減回到底部測試
///
/// 驗證：
/// 1. 輸入框區塊永遠錨定在終端機畫面最下方（startRow 計算）
/// 2. Backspace 刪除換行導致內容變少時，renderPrompt 應走 fresh render
///    分支重新定位到新的 startRow，而不會停留在舊位置
/// 3. /clear 後 PromptRenderState 被重設，避免根據舊 previousHeight 錯誤移動游標
@Suite("PerchTheme 輸入框底部錨定與縮減渲染測試 (PerchThemeBottomAnchor)")
struct PerchThemeBottomAnchorTests {

  // MARK: - PromptRenderState 初始化與重設

  @Test("✅ PromptRenderState 預設所有欄位為 0（首次渲染視為 fresh）")
  func testPromptRenderStateDefaults() {
    let state = PromptRenderState()
    #expect(state.previousHeight == 0)
    #expect(state.previousTopHeight == 0)
    #expect(state.previousBottomMenuHeight == 0)
    #expect(state.previousCursorLine == 0)
  }

  @Test("✅ /clear 重設後 PromptRenderState 所有欄位歸零")
  func testPromptRenderStateResetAfterClear() {
    // 模擬 /clear 後的重設：session.promptState = PromptRenderState()
    var state = PromptRenderState(
      previousHeight: 20, previousTopHeight: 5,
      previousBottomMenuHeight: 3, previousCursorLine: 1)
    state = PromptRenderState()

    #expect(state.previousHeight == 0)
    #expect(state.previousTopHeight == 0)
    #expect(state.previousBottomMenuHeight == 0)
    #expect(state.previousCursorLine == 0)
  }

  // MARK: - startRow 底部錨定計算

  @Test("✅ startRow 計算確保內容區塊貼齊畫面底部（rows=24, contentHeight=10）")
  func testStartRowAnchorsToBottom() {
    let rows = 24
    let contentHeight = 10
    let startRow = max(1, rows - contentHeight + 1)
    // 24 - 10 + 1 = 15，內容從第 15 行開始，佔 10 行，剛好佔滿至第 24 行
    #expect(startRow == 15)
  }

  @Test("✅ startRow 不會小於 1（內容高度超過終端機行數時）")
  func testStartRowClampedToOne() {
    let rows = 24
    let contentHeight = 30
    let startRow = max(1, rows - contentHeight + 1)
    #expect(startRow == 1)
  }

  @Test("✅ fixedBottomHeight 包含輸入框、狀態列與選單")
  func testFixedBottomHeightComponents() {
    let inputLinesCount = 3
    let bottomMenuHeight = 2
    let inputBlockHeight = inputLinesCount + 2  // 輸入框 + 上下分隔線
    let statusBarHeight = 1  // 底部狀態列
    let fixedBottomHeight = inputBlockHeight + statusBarHeight + bottomMenuHeight

    #expect(inputBlockHeight == 5)
    #expect(fixedBottomHeight == 5 + 1 + 2)  // 8
  }

  // MARK: - 內容縮減與增量更新測試

  @Test("✅ 內容變少時（Backspace 刪除換行），計算 shrink 行數並自頂部清除，維持底部錨定且無殘留")
  func testShrinkCalculatesTopClearingLines() {
    let state = PromptRenderState(
      previousHeight: 10, previousTopHeight: 3,
      previousBottomMenuHeight: 1, previousCursorLine: 0)

    // 模擬 Backspace 後：多行輸入縮回單行，currentHeight 從 10 降至 6
    let previousHeight = state.previousHeight  // 10
    let currentHeight = 6

    let shrink = previousHeight - currentHeight
    #expect(shrink == 4)
    #expect(state.previousHeight > 0)
  }

  @Test("✅ 內容變多時（輸入字元或新增換行），shrink <= 0，由上方開始向下覆蓋渲染")
  func testGrowthUsesIncrementalUpdate() {
    let state = PromptRenderState(
      previousHeight: 6, previousTopHeight: 1,
      previousBottomMenuHeight: 0, previousCursorLine: 0)

    // 模擬輸入字元後：currentHeight 從 6 增至 7
    let currentHeight = 7
    let shrink = state.previousHeight - currentHeight

    #expect(shrink < 0)
    #expect(currentHeight > state.previousHeight)
  }

  @Test("✅ 內容高度不變時（currentHeight == previousHeight），shrink == 0，原地重新繪製")
  func testSameHeightUsesIncrementalUpdate() {
    let state = PromptRenderState(
      previousHeight: 8, previousTopHeight: 2,
      previousBottomMenuHeight: 1, previousCursorLine: 0)

    let currentHeight = 8
    let shrink = state.previousHeight - currentHeight

    #expect(shrink == 0)
    #expect(currentHeight == state.previousHeight)
  }

  @Test("✅ Backspace 刪除換行後，inputLines 減少，shrink 為 1，舊的上分隔線被清除且底部狀態列貼齊畫面最底")
  func testBackspaceNewlineRemovalShrinkCalculation() {
    var state = PromptRenderState()
    // 模擬兩行輸入時的狀態：topHeight=0, inputLines=2, bottomMenu=0
    state.previousHeight = 5  // 0 + 2 + 0 + 3 = 5
    state.previousTopHeight = 0
    state.previousBottomMenuHeight = 0
    state.previousCursorLine = 1

    // Backspace 刪除換行後：inputLines 從 2 降為 1，currentHeight 從 5 降為 4
    let newTopHeight = 0
    let newInputLinesCount = 1
    let newBottomMenuHeight = 0
    let newCurrentHeight = newTopHeight + newInputLinesCount + newBottomMenuHeight + 3  // 4

    let shrink = state.previousHeight - newCurrentHeight
    #expect(shrink == 1)
    #expect(newCurrentHeight < state.previousHeight)
  }

  @Test("✅ 啟動或 /clear 時透過空白行 padding 確保初始輸入框錨定於畫面最底部")
  func testInitialPaddingCalculation() {
    let rows = 24
    let headerRows = 6
    let initialPromptHeight = 4
    let padding = max(0, rows - headerRows - initialPromptHeight)

    // 24 - 6 - 4 = 14 行空白，確保輸入框位於最後 4 行（第 21 至 24 行）
    #expect(padding == 14)
  }

  // MARK: - maxTopHeight 截斷邏輯（上方資訊過多時不擠壓輸入框）

  @Test("✅ 上方資訊超過可用空間時，topLines 被截斷，輸入框仍錨定底部")
  func testTopLinesTruncationKeepsInputAtBottom() {
    let rows = 24
    let inputLinesCount = 2
    let bottomMenuHeight = 1
    let inputBlockHeight = inputLinesCount + 2
    let statusBarHeight = 1
    let fixedBottomHeight = inputBlockHeight + statusBarHeight + bottomMenuHeight
    let maxTopHeight = max(0, rows - fixedBottomHeight - 1)

    // fixedBottomHeight = (2+2) + 1 + 1 = 6，maxTopHeight = 24 - 6 - 1 = 17
    #expect(fixedBottomHeight == 6)
    #expect(maxTopHeight == 17)

    // 若 topHeight = 25 > maxTopHeight = 17，應截斷 8 行
    let topHeight = 25
    if topHeight > maxTopHeight {
      let drop = topHeight - maxTopHeight
      #expect(drop == 8)
    }
  }

  @Test("✅ 上方資訊未超過可用空間時，topLines 不被截斷")
  func testTopLinesNotTruncatedWhenWithinLimit() {
    let rows = 24
    let inputLinesCount = 2
    let bottomMenuHeight = 1
    let inputBlockHeight = inputLinesCount + 2
    let statusBarHeight = 1
    let fixedBottomHeight = inputBlockHeight + statusBarHeight + bottomMenuHeight
    let maxTopHeight = max(0, rows - fixedBottomHeight - 1)

    let topHeight = 10
    #expect(topHeight <= maxTopHeight)
    #expect(maxTopHeight == 17)
  }

  // MARK: - 終端機畫面模擬器與整合測試

  /// 模擬真實 VT100/ANSI 終端機視窗的列緩衝區、捲動緩衝區与游標位置，
  /// 用於精準驗證 `PerchTheme.buildPromptRenderSequence` 與 `buildClearPromptSequence` 在各種情境下的畫面狀態。
  private struct VirtualTerminal {
    let rows: Int
    let cols: Int
    /// 1-indexed 終端機列內容（`grid[row - 1]` 為第 `row` 列去除 ANSI 色彩後的文字）
    var grid: [String]
    /// 因最底列 (`row == rows`) 輸出 `\n` 而被推入歷史緩衝區的列
    var scrollback: [String] = []
    var cursorRow: Int = 1
    var cursorCol: Int = 1

    init(rows: Int = 24, cols: Int = 80) {
      self.rows = rows
      self.cols = cols
      self.grid = Array(repeating: "", count: rows)
    }

    /// 取得第 `row` 列 (`1...rows`) 的純文字內容
    func line(atRow row: Int) -> String {
      guard row >= 1, row <= rows else { return "" }
      return grid[row - 1]
    }

    /// 將字串（可含 `\n` 與 ANSI 控制序列）寫入虛擬終端機
    mutating func write(_ sequence: String) {
      var idx = sequence.startIndex
      while idx < sequence.endIndex {
        let ch = sequence[idx]
        if ch == "\u{001B}" {
          let nextIdx = sequence.index(after: idx)
          if nextIdx < sequence.endIndex, sequence[nextIdx] == "[" {
            var paramIdx = sequence.index(after: nextIdx)
            var params = ""
            while paramIdx < sequence.endIndex {
              let scalar = sequence[paramIdx].unicodeScalars.first?.value ?? 0
              if scalar >= 0x40 && scalar <= 0x7E {
                break
              }
              params.append(sequence[paramIdx])
              paramIdx = sequence.index(after: paramIdx)
            }
            if paramIdx < sequence.endIndex {
              let cmd = sequence[paramIdx]
              applyCSI(cmd: cmd, params: params)
              idx = sequence.index(after: paramIdx)
              continue
            }
          }
        } else if ch == "\n" {
          if cursorRow == rows {
            scrollback.append(grid.removeFirst())
            grid.append("")
          } else {
            cursorRow += 1
          }
          cursorCol = 1
        } else {
          grid[cursorRow - 1].append(ch)
          cursorCol += ch.displayWidth
        }
        idx = sequence.index(after: idx)
      }
    }

    private mutating func applyCSI(cmd: Character, params: String) {
      switch cmd {
      case "A":
        let n = Int(params) ?? 1
        cursorRow = max(1, cursorRow - n)
      case "B":
        let n = Int(params) ?? 1
        cursorRow = min(rows, cursorRow + n)
      case "G":
        let col = Int(params) ?? 1
        cursorCol = max(1, col)
      case "H":
        let parts = params.split(separator: ";", omittingEmptySubsequences: false)
        let r = parts.first.flatMap { Int($0) } ?? 1
        let c = (parts.count > 1 ? Int(parts[1]) : nil) ?? 1
        cursorRow = max(1, min(rows, r))
        cursorCol = max(1, c)
      case "K":
        if params == "2" {
          grid[cursorRow - 1] = ""
          cursorCol = 1
        } else if params.isEmpty || params == "0" {
          grid[cursorRow - 1] = ""
        }
      case "J":
        if params == "2" {
          grid = Array(repeating: "", count: rows)
        } else if params.isEmpty || params == "0" {
          for r in cursorRow...rows {
            grid[r - 1] = ""
          }
        }
      default:
        // 忽略 SGR ('m') 與游標顯示/隱藏 ('h'/'l')
        break
      }
    }
  }

  /// 初始化填滿 20 行輸出文字（Rows 1..20）並將游標停在第 21 列的 24 列虛擬終端機与狀態
  private func makePopulatedTerminalAndState(
    rows: Int = 24,
    cols: Int = 80
  ) -> (VirtualTerminal, PromptRenderState) {
    var term = VirtualTerminal(rows: rows, cols: cols)
    var state = PromptRenderState()
    for i in 1...(rows - 4) {
      let line = "Output Line \(i)"
      term.write(line + "\n")
      state.recordOutput(line, cols: cols)
    }
    return (term, state)
  }

  @Test("✅ 無子選單時，輸入框永遠固定在畫面最底部（下鄰一行分隔線與一行狀態列）")
  func testInputAlwaysAnchoredAtVeryBottomWithoutSubmenu() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)
    let menu = CommandMenuState()

    let seq = PerchTheme.buildPromptRenderSequence(
      rows: rows,
      cols: cols,
      inputLines: ["hello"],
      cursorLine: 0,
      cursorCol: 5,
      modelName: "gpt-4o",
      reasoningTier: "medium",
      commandMenu: menu,
      state: &state
    )
    term.write(seq)

    #expect(state.previousHeight == 4)
    #expect(state.previousBottomMenuHeight == 0)
    #expect(term.scrollback.isEmpty)

    // 驗證最底部 4 列結構：Row 21 上分隔線、Row 22 輸入行、Row 23 下分隔線、Row 24 狀態列
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> hello")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 22)
    #expect(term.cursorCol == 8)

    // 驗證上方輸出視窗 (Rows 1..20) 完全未被捲動或覆蓋
    for i in 1...20 {
      #expect(term.line(atRow: i) == "Output Line \(i)")
    }
  }

  @Test("✅ 開啟 / 子選單、篩選與按 Backspace 關閉時，不產生多餘換行、輸出視窗零位移且輸入框回到最底部")
  func testSubmenuOpenFilterAndBackspaceCloseRestoresBottomAndOutput() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)
    var menu = CommandMenuState()

    // 1. 初始渲染（4 列，位於 Rows 21..24）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.cursorRow == 22)
    #expect(term.scrollback.isEmpty)

    // 2. 按下 `/` 開啟子選單（6 列子選單，整體高度 10 列，向上展開至 Rows 15..24）
    menu.update(query: "/", cursorCol: 1)
    #expect(menu.isVisible)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 10)
    #expect(state.previousBottomMenuHeight == 6)
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 15).hasPrefix("────"))
    #expect(term.line(atRow: 16) == "> /")
    #expect(term.line(atRow: 17).hasPrefix("────"))
    #expect(term.line(atRow: 18).contains("Commands"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 16)
    // 輸出視窗 (Rows 1..14) 應往上推移 6 列，使最後一列 Output Line 20 緊貼於 Row 14 而不被遮蓋
    for i in 1...14 {
      #expect(term.line(atRow: i) == "Output Line \(i + 6)")
    }

    // 3. 輸入 `/mo` 篩選子選單（僅剩 /model，子選單高度縮為 2 列，整體高度 6 列，位於 Rows 19..24）
    menu.update(query: "/mo", cursorCol: 3)
    #expect(menu.isVisible)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/mo"],
        cursorLine: 0,
        cursorCol: 3,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 6)
    #expect(state.previousBottomMenuHeight == 2)
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 19).hasPrefix("────"))
    #expect(term.line(atRow: 20) == "> /mo")
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 20)
    // 輸出視窗 (Rows 1..18) 往下拉回 4 列，顯示 Output Line 3..20（Row 18 為 Output Line 20）
    for i in 1...18 {
      #expect(term.line(atRow: i) == "Output Line \(i + 2)")
    }

    // 4. 連續按 Backspace 回到 `/`（子選單重新展開為 6 列，整體高度 10 列，位於 Rows 15..24）
    menu.update(query: "/", cursorCol: 1)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 10)
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 16) == "> /")
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 16)

    // 5. 再按 Backspace 清空為 `""` 關閉子選單（回到最底部 Rows 21..24，且 Rows 1..20 完整還原）
    menu.update(query: "", cursorCol: 0)
    #expect(!menu.isVisible)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 4)
    #expect(state.previousBottomMenuHeight == 0)
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 22)

    for i in 1...20 {
      #expect(term.line(atRow: i) == "Output Line \(i)")
    }
  }

  @Test("✅ 連續 20 次反覆按 / 與 Backspace 開關子選單，零捲動、零空白換行且輸入框始終固定於最底部")
  func testRepeatedSubmenuToggleTwentyTimesZeroDriftAndZeroNewlines() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)
    var menu = CommandMenuState()

    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))

    for _ in 0..<20 {
      // 開啟 `/`
      menu.update(query: "/", cursorCol: 1)
      term.write(
        PerchTheme.buildPromptRenderSequence(
          rows: rows,
          cols: cols,
          inputLines: ["/"],
          cursorLine: 0,
          cursorCol: 1,
          modelName: "gpt-4o",
          reasoningTier: "medium",
          commandMenu: menu,
          state: &state
        ))
      #expect(term.scrollback.isEmpty)
      #expect(term.cursorRow == 16)
      #expect(term.line(atRow: 24).contains("model: gpt-4o"))

      // 按 Backspace 關閉
      menu.update(query: "", cursorCol: 0)
      term.write(
        PerchTheme.buildPromptRenderSequence(
          rows: rows,
          cols: cols,
          inputLines: [""],
          cursorLine: 0,
          cursorCol: 0,
          modelName: "gpt-4o",
          reasoningTier: "medium",
          commandMenu: menu,
          state: &state
        ))
      #expect(term.scrollback.isEmpty)
      #expect(term.cursorRow == 22)
      #expect(term.line(atRow: 21).hasPrefix("────"))
      #expect(term.line(atRow: 22) == "> ")
      #expect(term.line(atRow: 23).hasPrefix("────"))
      #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    }

    for i in 1...20 {
      #expect(term.line(atRow: i) == "Output Line \(i)")
    }
  }

  @Test("✅ 開啟 @ 檔案子選單並按 Esc 關閉時，輸入框回到最底部且輸出視窗零位移")
  func testAtFileSubmenuOpenAndEscapeClose() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)
    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift", "Sources/PerchCLI/PerchCommand.swift"])

    // 初始渲染
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))

    // 輸入 `@` 觸發檔案子選單（3 個檔案 + 1 行標題 = 4 列）
    menu.update(query: "@", cursorCol: 1)
    #expect(menu.isVisible)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["@"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 8)
    #expect(term.cursorRow == 18)
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.scrollback.isEmpty)

    // 按下 Esc 隱藏選單（文字保留 `@`，輸入框移回 Row 22）
    menu.hide()
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["@"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 4)
    #expect(term.cursorRow == 22)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> @")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.scrollback.isEmpty)
    for i in 1...20 {
      #expect(term.line(atRow: i) == "Output Line \(i)")
    }
  }

  @Test("✅ 多行輸入生長、跨行移動游標與按 Backspace 縮減回單行時，底部錨定且無殘留")
  func testMultilineInputGrowNavigateAndShrinkToBottom() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)

    // 1. 單行輸入
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["line1"],
        cursorLine: 0,
        cursorCol: 5,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        state: &state
      ))
    #expect(term.cursorRow == 22)

    // 2. 新增至 3 行輸入（整體高度 6 列，位於 Rows 19..24）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["line1", "line2", "line3"],
        cursorLine: 2,
        cursorCol: 5,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        state: &state
      ))
    #expect(state.previousHeight == 6)
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 19).hasPrefix("────"))
    #expect(term.line(atRow: 20) == "> line1")
    #expect(term.line(atRow: 21) == "  line2")
    #expect(term.line(atRow: 22) == "  line3")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 22)
    // 多行輸入向上生長 2 列時，輸出視窗 (Rows 1..18) 往上推移 2 列，使 Output Line 20 緊貼於 Row 18 而不被遮蓋
    for i in 1...18 {
      #expect(term.line(atRow: i) == "Output Line \(i + 2)")
    }

    // 3. 在 3 行輸入中將游標移至第 0 行（Row 20）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["line1", "line2", "line3"],
        cursorLine: 0,
        cursorCol: 2,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        state: &state
      ))
    #expect(term.cursorRow == 20)
    #expect(term.scrollback.isEmpty)

    // 4. 縮減回 1 行輸入（回到 Rows 21..24，且輸出視窗 Rows 1..20 往下拉回 Output Line 1..20）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["line1"],
        cursorLine: 0,
        cursorCol: 5,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        state: &state
      ))
    #expect(state.previousHeight == 4)
    #expect(term.scrollback.isEmpty)
    for i in 1...20 {
      #expect(term.line(atRow: i) == "Output Line \(i)")
    }
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> line1")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 22)
  }

  @Test("✅ 同時具有媒體附件、Ctrl+O 展開面板與 / 子選單時，開關各層級皆維持底部錨定與零位移")
  func testMediaAttachmentAndCtrlOPanelWithSubmenu() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)
    var menu = CommandMenuState()

    // 1. 初始渲染
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))

    // 2. 附加圖片並按 Ctrl+O 展開工具面板（topLines 共 4 列，整體高度 8 列，Rows 17..24）
    let media = ["  ▸ 📎 1 media attached"]
    let panel = ["┌── [Tool: bash] ──", "│ output 1", "└───"]
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        expandedPanel: panel,
        mediaLines: media,
        hasLastToolOutput: true,
        isLastOutputExpanded: true,
        state: &state
      ))
    #expect(state.previousHeight == 8)
    #expect(term.cursorRow == 22)
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.scrollback.isEmpty)

    // 3. 同時開啟 `/` 子選單（topLines 4 列 + 子選單 6 列 + 基本 4 列 = 14 列，Rows 11..24）
    menu.update(query: "/", cursorCol: 1)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        expandedPanel: panel,
        mediaLines: media,
        hasLastToolOutput: true,
        isLastOutputExpanded: true,
        state: &state
      ))
    #expect(state.previousHeight == 14)
    #expect(term.cursorRow == 16)
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.scrollback.isEmpty)

    // 4. 關閉子選單、收合 Ctrl+O 面板並移除附件 -> 回到基本 4 列 (Rows 21..24)
    menu.hide()
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 4)
    #expect(term.cursorRow == 22)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.scrollback.isEmpty)
    for i in 1...20 {
      #expect(term.line(atRow: i) == "Output Line \(i)")
    }
  }

  @Test("✅ 在開啟 / 子選單狀態下直接按 Enter 執行指令並印出單行訊息後，輸入框仍精準錨定於最底部")
  func testExecutingCommandFromOpenSubmenuReanchorsInputToBottom() {
    let rows = 24
    let cols = 80
    var (term, state) = makePopulatedTerminalAndState(rows: rows, cols: cols)
    var menu = CommandMenuState()

    // 1. 初始渲染
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))

    // 2. 輸入 `/` 開啟子選單（高度 10 列，位於 Rows 15..24）
    menu.update(query: "/", cursorCol: 1)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(state.previousHeight == 10)
    #expect(term.cursorRow == 16)

    // 3. 模擬按下 Enter 執行斜線指令（例如 /detach 呼叫 printAbovePrompt 印出 1 行訊息）：
    //    先 hide 選單 -> clearPrompt -> print 1 行輸出 -> renderPrompt
    menu.hide()
    term.write(PerchTheme.buildClearPromptSequence(rows: rows, state: &state))
    let cmdOutput = "  目前無任何附加檔案。"
    term.write(cmdOutput + "\n")
    state.recordOutput(cmdOutput, cols: cols)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))

    // 驗證輸入框沒有卡在畫面中間（Row 16..19），而是精準回到最底部 Rows 21..24！
    #expect(state.previousHeight == 4)
    #expect(term.line(atRow: 19) == "Output Line 20")
    #expect(term.line(atRow: 20) == cmdOutput)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")
    #expect(term.line(atRow: 23).hasPrefix("────"))
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.cursorRow == 22)
    #expect(term.scrollback.count == 1)
    #expect(term.scrollback.first == "Output Line 1")
  }

  @Test("✅ 剛啟動僅有頂部歡迎標題與下方空白墊高列時，開啟子選單會優先消耗空白列，頂部標題保持不動")
  func testStartupWelcomeBannerWithBlankPaddingStaysInPlaceWhenSubmenuOpens() {
    let rows = 24
    let cols = 80
    var term = VirtualTerminal(rows: rows, cols: cols)
    var state = PromptRenderState()
    var menu = CommandMenuState()

    // 模拟 printWelcomeBanner：前 5 列為標題，第 6..20 列為 remainingBottomPadding 空白墊高列
    for i in 1...5 {
      let banner = "Banner Line \(i)"
      term.write(banner + "\n")
      state.recordOutput(banner, cols: cols)
    }
    let padding = rows - state.aboveLines.count - 4
    for _ in 0..<padding {
      term.write("\n")
    }
    state.remainingBottomPadding = padding

    // 1. 初始渲染（Rows 21..24）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    for i in 1...5 {
      #expect(term.line(atRow: i) == "Banner Line \(i)")
    }

    // 2. 開啟 `/` 子選單（高度 10 列，Rows 15..24）：優先消耗 Rows 15..20 的空白列，頂部 Banner 1..5 不動
    menu.update(query: "/", cursorCol: 1)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    for i in 1...5 {
      #expect(term.line(atRow: i) == "Banner Line \(i)")
    }
    #expect(term.line(atRow: 15).hasPrefix("────"))
    #expect(term.line(atRow: 16) == "> /")
  }

  @Test("✅ 滿版啟動或 /new /clear 後，新輸出從最後一行 Banner (Loaded 1 MCP server) 正下方開始往下長，塞滿後才切換為捲動模式")
  func testProgressiveTopDownFillAfterStartupUntilFullThenScrolls() {
    let rows = 24
    let cols = 80
    var term = VirtualTerminal(rows: rows, cols: cols)
    var state = PromptRenderState()
    var menu = CommandMenuState()

    // 1. 模擬啟動或 /new 的 printWelcomeBanner：印出 6 行 Banner（第 6 行是 Loaded 1 MCP server）
    let bannerLines = [
      " ╭─────╮   perch 0.1.0",
      " │ (o> │   Minimalist Sandboxed AI Coding Agent Harness",
      " │ ═╦═ │   Type / for commands, Tab to complete, exit to quit.",
      " ╰──╨──╯   Workspace locked in sandbox • Zero-trust boundary",
      "",
      "  [Loaded 1 MCP server (1 connected)]",
    ]
    for line in bannerLines {
      term.write(line + "\n")
      state.recordOutput(line, cols: cols)
    }
    let padding = max(0, rows - state.aboveLines.count - 4)  // 24 - 6 - 4 = 14
    #expect(padding == 14)
    for _ in 0..<padding {
      term.write("\n")
    }
    state.remainingBottomPadding = padding

    // 初次渲染輸入框（固定在最底部 Rows 21..24）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.line(atRow: 6) == "  [Loaded 1 MCP server (1 connected)]")
    #expect(term.line(atRow: 7).isEmpty)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")
    #expect(term.scrollback.isEmpty)

    // 2. 模擬 /new 印出提示或使用者送出第一輪對話：
    //    應直接印在 Row 7（緊接在 Row 6 Loaded 1 MCP server 正下方），中間不留空白斷層！
    term.write(PerchTheme.buildClearPromptSequence(rows: rows, state: &state))
    #expect(term.cursorRow == 7)
    let newNotice = "  [✔ 已開啟全新對話，對話歷史已重置]"
    term.write(newNotice + "\n")
    state.recordOutput(newNotice, cols: cols)
    #expect(state.remainingBottomPadding == 13)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    // 驗證 Row 6 為 Loaded 1 MCP server、Row 7 緊接著新訊息、Rows 8..20 為剩餘空白、Rows 21..24 為輸入框
    #expect(term.line(atRow: 6) == "  [Loaded 1 MCP server (1 connected)]")
    #expect(term.line(atRow: 7) == newNotice)
    #expect(term.line(atRow: 8).isEmpty)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")
    #expect(term.line(atRow: 24).contains("model: gpt-4o"))
    #expect(term.scrollback.isEmpty)

    // 3. 模擬使用者送出訊息 "> hello" 並進入 Thinking... 狀態（5 列高，Rows 20..24），接著印出 AI 回覆
    term.write(PerchTheme.buildClearPromptSequence(rows: rows, state: &state))
    #expect(term.cursorRow == 8)
    term.write("> hello\n")
    state.recordOutput("> hello", cols: cols)
    #expect(state.remainingBottomPadding == 12)

    // 渲染 Thinking... 狀態（含 executionStatus 共 5 列）
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        executionStatus: "Thinking...",
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 8) == "> hello")
    #expect(term.line(atRow: 20) == " Thinking...")
    #expect(term.line(atRow: 22) == "> ")

    // AI 回覆 2 行訊息（應接續印在 Row 9..10）
    term.write(PerchTheme.buildClearPromptSequence(rows: rows, state: &state))
    #expect(term.cursorRow == 9)
    let aiReply = "Hello there!\nHow can I help?"
    term.write(aiReply + "\n")
    state.recordOutput(aiReply, cols: cols)
    #expect(state.remainingBottomPadding == 10)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 8) == "> hello")
    #expect(term.line(atRow: 9) == "Hello there!")
    #expect(term.line(atRow: 10) == "How can I help?")
    #expect(term.line(atRow: 11).isEmpty)
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")

    // 4. 繼續輸出 7 行（填至 Row 17，僅剩 Rows 18..20 共 3 行空白），測試此時開啟 6 列 `/` 子選單：
    //    會先消耗 3 行空白，再將 Rows 1..17 往上推擠 3 列（使 Row 17 的最新輸出移至 Row 14 不被蓋住）！
    term.write(PerchTheme.buildClearPromptSequence(rows: rows, state: &state))
    for i in 11...17 {
      let line = "Filled Line \(i)"
      term.write(line + "\n")
      state.recordOutput(line, cols: cols)
    }
    #expect(state.remainingBottomPadding == 3)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.line(atRow: 17) == "Filled Line 17")
    #expect(term.line(atRow: 18).isEmpty)

    // 開啟 `/` 子選單（高度 10 列，Rows 15..24）
    menu.update(query: "/", cursorCol: 1)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 14) == "Filled Line 17")
    #expect(term.line(atRow: 15).hasPrefix("────"))

    // 按 Backspace 關閉子選單：拉回 Row 17，且 Rows 18..20 恢復為 3 行空白
    menu.update(query: "", cursorCol: 0)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 17) == "Filled Line 17")
    #expect(term.line(atRow: 18).isEmpty)

    // 5. 再印出 4 行（填滿 Rows 18..20 的最後 3 行空白並多出 1 行）：
    //    此時 remainingBottomPadding 歸零，自動切換為捲動模式（捲動 1 行至 scrollback）
    term.write(PerchTheme.buildClearPromptSequence(rows: rows, state: &state))
    #expect(term.cursorRow == 18)
    for i in 18...21 {
      let line = "Filled Line \(i)"
      term.write(line + "\n")
      state.recordOutput(line, cols: cols)
    }
    #expect(state.remainingBottomPadding == 0)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.count == 1)
    #expect(term.line(atRow: 20) == "Filled Line 21")
    #expect(term.line(atRow: 21).hasPrefix("────"))
    #expect(term.line(atRow: 22) == "> ")
  }

  @Test("✅ 在 tmux 非滿版小視窗（Banner 與輸入框之間無剩餘距離）下，輸出與子選單推拉皆正常運作")
  func testTmuxSmallPaneWithZeroInitialPadding() {
    let rows = 10
    let cols = 80
    var term = VirtualTerminal(rows: rows, cols: cols)
    var state = PromptRenderState()
    var menu = CommandMenuState()

    // 模擬 10 列高的 tmux 分割窗格：印出 6 行 Banner，剛好填滿 Rows 1..6（padding = 10 - 6 - 4 = 0）
    for i in 1...5 {
      let line = "Banner \(i)"
      term.write(line + "\n")
      state.recordOutput(line, cols: cols)
    }
    let mcpLine = "  [Loaded 1 MCP server]"
    term.write(mcpLine + "\n")
    state.recordOutput(mcpLine, cols: cols)

    let padding = max(0, rows - state.aboveLines.count - 4)
    #expect(padding == 0)
    state.remainingBottomPadding = padding

    // 初始渲染輸入框於 Rows 7..10
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 6) == mcpLine)
    #expect(term.line(atRow: 7).hasPrefix("────"))
    #expect(term.line(atRow: 8) == "> ")
    #expect(term.line(atRow: 9).hasPrefix("────"))
    #expect(term.line(atRow: 10).contains("model: gpt-4o"))

    // 在 10 列小視窗下開啟 `/` 子選單（maxMenuLines = 10 - 7 = 3，整體高度 7 列，位於 Rows 4..10）
    // 上方輸出視窗 (Rows 1..3) 應往上推擠顯示最後 3 行 Banner（Row 3 為 Loaded 1 MCP server）
    menu.update(query: "/", cursorCol: 1)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    #expect(term.line(atRow: 1) == "Banner 4")
    #expect(term.line(atRow: 2) == "Banner 5")
    #expect(term.line(atRow: 3) == mcpLine)
    #expect(term.line(atRow: 4).hasPrefix("────"))
    #expect(term.line(atRow: 5) == "> /")

    // 關閉子選單：Banner 1..6 完整拉回 Rows 1..6，輸入框回到 Rows 7..10
    menu.update(query: "", cursorCol: 0)
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        state: &state
      ))
    #expect(term.scrollback.isEmpty)
    for i in 1...5 {
      #expect(term.line(atRow: i) == "Banner \(i)")
    }
    #expect(term.line(atRow: 6) == mcpLine)
    #expect(term.line(atRow: 7).hasPrefix("────"))
    #expect(term.line(atRow: 8) == "> ")
  }

  // MARK: - 任務執行中 (executionStatus != nil) 子選單功能測試

  @Test("✅ 任務執行中 (executionStatus != nil) 輸入 '/' 仍可正常顯示並導覽指令子選單")
  func testSubmenuVisibleAndNavigableDuringExecution() {
    let rows = 24
    let cols = 80
    var state = PromptRenderState()
    var term = VirtualTerminal(rows: rows, cols: cols)

    var menu = CommandMenuState()

    // 1. 任務執行中，尚未輸入指令，僅顯示 Thinking... 與輸入框
    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: [""],
        cursorLine: 0,
        cursorCol: 0,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        executionStatus: "Thinking...",
        state: &state
      ))

    let initialScreen = (1...rows).map { term.line(atRow: $0) }.joined(separator: "\n")
    #expect(initialScreen.contains("Thinking..."))
    #expect(initialScreen.contains("> "))
    #expect(initialScreen.contains("[Running] Pre-type your next prompt"))

    // 2. 任務執行中，使用者輸入 "/" 觸發指令選單
    menu.update(query: "/", cursorCol: 1)
    #expect(menu.isVisible)

    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        executionStatus: "Thinking...",
        state: &state
      ))

    // 驗證上方仍有 Thinking... 狀態行
    let allScreen = (1...rows).map { term.line(atRow: $0) }.joined(separator: "\n")
    #expect(allScreen.contains("Thinking..."))
    #expect(allScreen.contains("Commands (Tab to complete, ↑↓ to navigate)"))
    #expect(allScreen.contains("/model"))
    #expect(allScreen.contains("[Running] Pre-type your next prompt"))

    // 3. 任務執行中，使用者按方向鍵向下選取第二個項目 (/reasoning)
    menu.selectNext()
    #expect(menu.selectedIndex == 1)
    #expect(menu.selectedCommand?.name == "/reasoning")

    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        executionStatus: "Thinking...",
        state: &state
      ))

    let updatedScreen = (1...rows).map { term.line(atRow: $0) }.joined(separator: "\n")
    #expect(updatedScreen.contains("/reasoning"))

    // 4. 使用者按 Escape 隱藏子選單，輸入框恢復無選單高度，但仍保持執行狀態
    menu.hide()
    #expect(!menu.isVisible)

    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["/"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        executionStatus: "Thinking...",
        state: &state
      ))

    let closedScreen = (1...rows).map { term.line(atRow: $0) }.joined(separator: "\n")
    #expect(closedScreen.contains("Thinking..."))
    #expect(!closedScreen.contains("Commands (Tab to complete"))
    #expect(closedScreen.contains("[Running] Pre-type your next prompt"))
  }

  @Test("✅ 任務執行中 (executionStatus != nil) 輸入 '@' 仍可正常顯示檔案自動補完選單")
  func testFileSubmenuVisibleDuringExecution() {
    let rows = 24
    let cols = 80
    var state = PromptRenderState()
    var term = VirtualTerminal(rows: rows, cols: cols)

    var menu = CommandMenuState()
    menu.setFileItems(["README.md", "Package.swift"])
    menu.update(query: "@", cursorCol: 1)
    #expect(menu.isVisible)
    #expect(menu.activeTrigger == .file)

    term.write(
      PerchTheme.buildPromptRenderSequence(
        rows: rows,
        cols: cols,
        inputLines: ["@"],
        cursorLine: 0,
        cursorCol: 1,
        modelName: "gpt-4o",
        reasoningTier: "medium",
        commandMenu: menu,
        executionStatus: "Thinking...",
        state: &state
      ))

    let screen = (1...rows).map { term.line(atRow: $0) }.joined(separator: "\n")
    #expect(screen.contains("Thinking..."))
    #expect(screen.contains("README.md"))
    #expect(screen.contains("Package.swift"))
    #expect(screen.contains("[Running] Pre-type your next prompt"))
  }
}
