import Foundation
import PerchCore
import Testing

@Suite("Token 消耗計量與快取命中率測試 (TokenUsage)")
struct TokenUsageTests {

  @Test("✅ 計算總 Token 與快取命中率 (Cache Hit Rate)")
  func testTokenUsageAndCacheHitRate() {
    let usage = TokenUsage(
      promptTokens: 1000,
      completionTokens: 200,
      totalTokens: 1200,
      cachedTokens: 250
    )

    #expect(usage.promptTokens == 1000)
    #expect(usage.completionTokens == 200)
    #expect(usage.totalTokens == 1200)
    #expect(usage.cachedTokens == 250)
    #expect(usage.cacheHitRate == 25.0)

    let summary = usage.summaryString
    #expect(summary.contains("1000 in"))
    #expect(summary.contains("cached: 250, 25.0%"))
    #expect(summary.contains("200 out"))
    #expect(summary.contains("1200 total"))
  }

  @Test("✅ 零快取命中率不除以零且回傳 0.0%")
  func testZeroCacheHitRate() {
    let usage = TokenUsage(promptTokens: 500, completionTokens: 50, cachedTokens: 0)
    #expect(usage.cacheHitRate == 0.0)
    #expect(usage.summaryString.contains("cached: 0"))
  }

  @Test("✅ 多輪對話 Token 加總累計運算符 (+)")
  func testTokenUsageAddition() {
    let t1 = TokenUsage(promptTokens: 100, completionTokens: 20, cachedTokens: 10)
    let t2 = TokenUsage(promptTokens: 200, completionTokens: 30, cachedTokens: 50)
    let sum = t1 + t2

    #expect(sum.promptTokens == 300)
    #expect(sum.completionTokens == 50)
    #expect(sum.cachedTokens == 60)
    #expect(sum.totalTokens == 350)
    #expect(sum.cacheHitRate == 20.0)
  }
}
