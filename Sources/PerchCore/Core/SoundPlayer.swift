import Foundation

/// 任務完成提示音播放器。
///
/// 寫入終端機 BEL 控制字元（0x07），由終端機（如 Terminal.app / Ghostty / WezTerm 等）處理提示音與通知。
/// 保證輕量、跨平台且不阻斷主工作流。
public enum SoundPlayer {
  /// 終端機 BEL 字元（0x07）。
  public static let bellByte: UInt8 = 0x07

  /// 播放任務完成提示音（寫入終端機 BEL 字元 0x07）。
  /// - Parameter writer: 自訂輸出寫入閉包（測試用，預設寫入 FileHandle.standardOutput）。
  public static func play(
    writer: (Data) -> Void = { FileHandle.standardOutput.write($0) }
  ) {
    writer(Data([bellByte]))
  }
}
