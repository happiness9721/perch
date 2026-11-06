import Foundation

/// 使用者附加至對話中的檔案（圖片或一般檔案）。
public struct Attachment: Sendable, Equatable, Codable {
  /// 檔案在 Workspace 內的相對路徑
  public let relativePath: String
  /// 檔案完整絕對路徑（僅供本機讀取使用，不會發送給模型）
  public let absolutePath: String
  /// MIME 類型（例如 "image/png", "text/plain"）
  public let mimeType: String
  /// 檔案二進位資料（Base64 編碼後才可能納入多模態訊息）
  public let data: Data

  public init(
    relativePath: String,
    absolutePath: String,
    mimeType: String,
    data: Data
  ) {
    self.relativePath = relativePath
    self.absolutePath = absolutePath
    self.mimeType = mimeType
    self.data = data
  }

  /// 是否為圖片類型
  public var isImage: Bool {
    mimeType.hasPrefix("image/")
  }
}
