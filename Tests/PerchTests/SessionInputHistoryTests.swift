import Foundation
import PerchCLI
import Testing

@Suite("對話 Session 輸入歷史訊息導覽測試 (SessionInputHistory)")
struct SessionInputHistoryTests {

  @Test("✅ 輸入歷史記錄與上下鍵巡訪 (historyPrevious / historyNext)")
  func testInputHistoryNavigation() {
    var history = SessionInputHistory()
    #expect(history.isEmpty)

    // 輸入三條訊息
    history.recordInput("command 1")
    history.recordInput("command 2")
    history.recordInput("command 3")

    #expect(history.entries == ["command 1", "command 2", "command 3"])

    // 按下「上」鍵，應依序拿到 command 3, command 2, command 1
    let p1 = history.historyPrevious(currentDraft: "draft text")
    #expect(p1 == "command 3")

    let p2 = history.historyPrevious(currentDraft: "draft text")
    #expect(p2 == "command 2")

    let p3 = history.historyPrevious(currentDraft: "draft text")
    #expect(p3 == "command 1")

    // 已到達最頂端，再按上鍵依然是 command 1
    let pTop = history.historyPrevious(currentDraft: "draft text")
    #expect(pTop == "command 1")

    // 按下「下」鍵，應依序前進回 command 2, command 3, 最後還原草稿 "draft text"
    let n1 = history.historyNext()
    #expect(n1 == "command 2")

    let n2 = history.historyNext()
    #expect(n2 == "command 3")

    let nDraft = history.historyNext()
    #expect(nDraft == "draft text")

    // 再按「下」鍵，無更多歷史
    let nNone = history.historyNext()
    #expect(nNone == nil)
  }

  @Test("✅ 空白輸入不加入歷史紀錄，連續相同輸入去重")
  func testInputDeduplicationAndEmptyFilter() {
    var history = SessionInputHistory()

    history.recordInput("")
    history.recordInput("   ")
    #expect(history.isEmpty)

    history.recordInput("test")
    history.recordInput("test")
    #expect(history.entries == ["test"])
  }
}
