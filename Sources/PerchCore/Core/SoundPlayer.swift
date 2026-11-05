import Foundation

/// 任務完成提示音播放器。
///
/// 僅寫終端機 BEL 字元，並在 macOS 上嘗試讓 Dock 上的終端機圖標彈跳（請求用戶注意）。
/// 播放或請求注意失敗時靜默降級，絕不阻斷主工作流。
public enum SoundPlayer {
  /// 播放任務完成提示音（終端機 BEL 字元），並請求 Dock 注意。
  public static func play() {
    let bell: UInt8 = 0x07
    FileHandle.standardOutput.write(Data([bell]))

    #if os(macOS)
      requestDockAttention()
    #endif
  }

  #if os(macOS)
    /// 透過 AppleScript 請求終端機應用程式的 Dock 圖標彈跳（請求用戶注意，不搶焦點）。
    private static func requestDockAttention() {
      let scripts = [
        "tell application \"Terminal\" to request user attention",
        "tell application \"iTerm\" to request user attention",
      ]

      for script in scripts {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        try? process.run()
      }
    }
  #endif
}
