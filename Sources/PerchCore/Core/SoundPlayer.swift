import Foundation

/// 任務完成提示音播放器。
///
/// 僅寫終端機 BEL 字元，播放失敗時靜默降級，絕不阻斷主工作流。
public enum SoundPlayer {
  /// 播放任務完成提示音（終端機 BEL 字元）。
  public static func play() {
    let bell: UInt8 = 0x07
    FileHandle.standardOutput.write(Data([bell]))
  }
}
