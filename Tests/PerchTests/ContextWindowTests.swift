import Foundation
import PerchCLI
import Testing

@Suite("上下文大小格式化與百分比測試 (ContextWindow)")
struct ContextWindowTests {

  @Test("✅ formatTokenCount 格式化數量級 (M, k, 原數字)")
  func testFormatTokenCount() {
    #expect(1_000_000.formatTokenCount == "1M")
    #expect(2_500_000.formatTokenCount == "2.5M")
    #expect(128_000.formatTokenCount == "128k")
    #expect(32_768.formatTokenCount == "32.8k")
    #expect(500.formatTokenCount == "500")
  }
}
