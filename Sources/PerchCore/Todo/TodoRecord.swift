import Foundation

/// 待辦事項資料模型，代表一筆經由 /todo 拷問釐清後規劃完成的任務。
public struct TodoRecord: Sendable, Equatable, Identifiable {
  public let id: String
  public let workspacePath: String
  public let name: String
  public let prompt: String
  public let status: String
  public let createdAt: Double
  public let updatedAt: Double

  public init(
    id: String = UUID().uuidString,
    workspacePath: String,
    name: String,
    prompt: String,
    status: String = "pending",
    createdAt: Double = Date().timeIntervalSince1970,
    updatedAt: Double = Date().timeIntervalSince1970
  ) {
    self.id = id
    self.workspacePath = workspacePath
    self.name = name
    self.prompt = prompt
    self.status = status
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }

  public var isCompleted: Bool {
    status.lowercased() == "completed" || status.lowercased() == "done"
  }
}
