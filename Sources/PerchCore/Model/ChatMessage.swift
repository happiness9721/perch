import Foundation

public struct ChatMessage: Sendable, Equatable {
  public enum Role: String, Sendable, Equatable {
    case system
    case user
    case assistant
    case tool
  }

  public let role: Role
  public let content: String
  public let toolCalls: [ToolCall]?
  public let toolCallId: String?
  /// 已附加的檔案（圖片或一般檔案），僅在使用者訊息中有意義
  public let attachments: [Attachment]

  public init(
    role: Role,
    content: String,
    toolCalls: [ToolCall]? = nil,
    toolCallId: String? = nil,
    attachments: [Attachment] = []
  ) {
    self.role = role
    self.content = content
    self.toolCalls = toolCalls
    self.toolCallId = toolCallId
    self.attachments = attachments
  }
}
