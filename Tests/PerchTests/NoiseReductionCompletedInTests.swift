import Foundation
import PerchCore
import Testing

@testable import PerchCLI

@Suite("消除 completed in 雜訊輸出測試 (NoiseReductionCompletedInTests)")
struct NoiseReductionCompletedInTests {

  @Test("✅ PerchTheme.tokenAndCompletionString 不應包含 completed in 訊息")
  func testTokenAndCompletionStringDoesNotContainCompletedIn() {
    let usage = TokenUsage(promptTokens: 100, completionTokens: 50, cachedTokens: 0)

    let outputWithMs = PerchTheme.tokenAndCompletionString(usage, completionMs: 42, maxCols: 80)
    #expect(!outputWithMs.contains("completed in"))
    #expect(!outputWithMs.contains("42ms"))
    #expect(outputWithMs.contains("tokens:"))

    let outputWithoutMs = PerchTheme.tokenAndCompletionString(usage, completionMs: nil, maxCols: 80)
    #expect(!outputWithoutMs.contains("completed in"))
    #expect(outputWithoutMs.contains("tokens:"))
  }

  @Test("✅ PerchTheme.successString 不應回傳 completed in 訊息")
  func testSuccessStringDoesNotReturnCompletedIn() {
    let result = PerchTheme.successString(elapsedMs: 120)
    #expect(result.isEmpty)
    #expect(!result.contains("completed in"))
  }

  @Test("✅ PerchTheme.successString 在帶有自訂訊息時保留自訂訊息但無 completed in")
  func testSuccessStringWithCustomMessage() {
    let result = PerchTheme.successString(elapsedMs: 120, customMessage: "All tasks done")
    #expect(result.contains("All tasks done"))
    #expect(!result.contains("completed in"))
  }
}
