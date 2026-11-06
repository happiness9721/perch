import Foundation

/// 任務完成提示音與通知播放器。
///
/// 寫入終端機 BEL 字元與 iTerm2 專用 OSC 注意序列，並在 macOS 上非同步播放系統提示音。
/// 支援 macOS Dock 圖示彈跳與提示音播放，所有外部呼叫皆安全隔離 stdout/stderr，保證靜默降級且不阻斷主工作流。
public enum SoundPlayer {
  /// 終端機 BEL 字元（0x07），Terminal.app / Ghostty / WezTerm 等背景收到時會觸發 Dock 圖示跳動與提示音。
  public static let bellByte: UInt8 = 0x07

  /// iTerm2 專屬 OSC 1337 請求用戶注意序列（觸發 Dock 圖示彈跳一次，非 iTerm2 終端機將安全略過）。
  public static let itermAttentionSequence = "\u{001B}]1337;RequestAttention=once\u{0007}"

  /// 預設 macOS 系統提示音路徑。
  public static let defaultSoundPath = "/System/Library/Sounds/Glass.aiff"

  /// 播放任務完成提示音，並請求 Dock 圖標彈跳。
  /// - Parameters:
  ///   - soundPath: 自訂音效路徑（僅 macOS 生效，預設為 Glass.aiff）。
  ///   - writer: 自訂輸出寫入閉包（測試用，預設寫入 FileHandle.standardOutput）。
  public static func play(
    soundPath: String = defaultSoundPath,
    writer: (Data) -> Void = { FileHandle.standardOutput.write($0) }
  ) {
    // 1. 寫入終端機 BEL 字元（標準終端機 Dock 彈跳與鈴聲）
    writer(Data([bellByte]))

    #if os(macOS)
      // 2. 寫入 iTerm2 專屬注意序列（支援 iTerm2 Dock 彈跳）
      if let itermData = itermAttentionSequence.data(using: .utf8) {
        writer(itermData)
      }

      // 3. 非同步播放 macOS 系統提示音（afplay，重導 stdout/stderr 避免污染終端機）
      playSystemSound(at: soundPath)
    #endif
  }

  #if os(macOS)
    /// 非同步調用 afplay 播放提示音，嚴格隔離輸出串流。
    private static func playSystemSound(at path: String) {
      let fm = FileManager.default
      let targetPath: String
      if fm.fileExists(atPath: path) {
        targetPath = path
      } else if fm.fileExists(atPath: "/System/Library/Sounds/Ping.aiff") {
        targetPath = "/System/Library/Sounds/Ping.aiff"
      } else {
        return
      }

      let afplayURL = URL(fileURLWithPath: "/usr/bin/afplay")
      guard fm.isExecutableFile(atPath: afplayURL.path) else { return }

      let process = Process()
      process.executableURL = afplayURL
      process.arguments = [targetPath]
      process.standardOutput = Pipe()
      process.standardError = Pipe()
      try? process.run()
    }
  #endif
}
