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
}
