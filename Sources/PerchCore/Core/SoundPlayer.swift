import Foundation

/// 跨平台任務完成提示音播放器。
///
/// 採用零額外依賴設計，僅使用 Swift Standard Library 與 Foundation。
/// 播放失敗時靜默降級（終端機 BEL 字元），絕不阻斷主工作流。
public enum SoundPlayer {
  /// 播放任務完成提示音。
  ///
  /// - macOS: 優先使用 `afplay` 播放系統提示音；失敗則退回終端機 BEL。
  /// - Linux: 優先使用 `aplay` / `paplay` / `beep`；失敗則退回終端機 BEL。
  /// - 其他平台: 直接寫終端機 BEL 字元 (`\u{0007}`)。
  public static func play() {
    #if os(macOS)
      if playWithCommand("/usr/bin/afplay", arguments: ["/System/Library/Sounds/Ping.aiff"]) {
        return
      }
    #elseif os(Linux)
      let candidates: [(path: String, arguments: [String])] = [
        ("/usr/bin/aplay", ["/usr/share/sounds/alsa/Front_Center.wav"]),
        ("/usr/bin/paplay", ["/usr/share/sounds/freedesktop/stereo/complete.oga"]),
        ("/usr/bin/beep", []),
      ]
      for candidate in candidates {
        if playWithCommand(candidate.path, arguments: candidate.arguments) {
          return
        }
      }
    #endif

    // 降級：寫終端機 BEL 字元，大多數終端機模擬器都會發出提示音
    writeBell()
  }

  private static func playWithCommand(_ path: String, arguments: [String]) -> Bool {
    guard FileManager.default.fileExists(atPath: path) else { return false }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    do {
      try process.run()
      return true
    } catch {
      return false
    }
  }

  private static func writeBell() {
    let bell: UInt8 = 0x07
    FileHandle.standardOutput.write(Data([bell]))
  }
}
