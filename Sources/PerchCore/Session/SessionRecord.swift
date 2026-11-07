import Foundation

/// 記錄對話 Session 核心元資料（不含詳細訊息內文）。
public struct SessionRecord: Sendable, Equatable {
  public let id: String
  public let workspacePath: String
  public var title: String
  public var model: String
  public var reasoningTier: String
  public let createdAt: Date
  public var updatedAt: Date
  public var cumulativeUsage: TokenUsage
  public var messageCount: Int

  public init(
    id: String = UUID().uuidString,
    workspacePath: String,
    title: String,
    model: String,
    reasoningTier: String,
    createdAt: Date = Date(),
    updatedAt: Date = Date(),
    cumulativeUsage: TokenUsage = TokenUsage(),
    messageCount: Int = 0
  ) {
    self.id = id
    self.workspacePath = workspacePath
    self.title = title
    self.model = model
    self.reasoningTier = reasoningTier
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.cumulativeUsage = cumulativeUsage
    self.messageCount = messageCount
  }
}
