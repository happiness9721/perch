import Foundation

/// 模型能力宣告，用於判斷是否可處理多模態（視覺/圖片）內容等。
public struct ModelCapabilities: Sendable, Equatable, Codable {
  /// 是否支援視覺（可理解圖片附件）
  public var supportsVision: Bool

  public init(supportsVision: Bool = false) {
    self.supportsVision = supportsVision
  }
}
