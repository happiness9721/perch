import Foundation

public struct TokenUsage: Sendable, Equatable, Codable {
  public let promptTokens: Int
  public let completionTokens: Int
  public let totalTokens: Int
  public let cachedTokens: Int

  public init(
    promptTokens: Int = 0,
    completionTokens: Int = 0,
    totalTokens: Int = 0,
    cachedTokens: Int = 0
  ) {
    self.promptTokens = promptTokens
    self.completionTokens = completionTokens
    self.totalTokens = totalTokens > 0 ? totalTokens : (promptTokens + completionTokens)
    self.cachedTokens = cachedTokens
  }

  public var cacheHitRate: Double {
    guard promptTokens > 0 else { return 0.0 }
    return (Double(cachedTokens) / Double(promptTokens)) * 100.0
  }

  public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
    TokenUsage(
      promptTokens: lhs.promptTokens + rhs.promptTokens,
      completionTokens: lhs.completionTokens + rhs.completionTokens,
      totalTokens: lhs.totalTokens + rhs.totalTokens,
      cachedTokens: lhs.cachedTokens + rhs.cachedTokens
    )
  }

  public var summaryString: String {
    let inStr = "\(promptTokens)"
    let outStr = "\(completionTokens)"
    let totalStr = "\(totalTokens)"
    let cachePart: String
    if cachedTokens > 0 {
      let rate = String(format: "%.1f", cacheHitRate)
      cachePart = " (cached: \(cachedTokens), \(rate)%)"
    } else {
      cachePart = " (cached: 0)"
    }
    return "\(inStr) in\(cachePart) • \(outStr) out • \(totalStr) total"
  }
}
