import Foundation
import PerchCore
import Testing

@Suite("SoundPlayer 任務完成提示音測試 (SoundPlayerTests)")
struct SoundPlayerTests {

  @Test("✅ SoundPlayer.play 不拋出例外，可安全呼叫")
  func testPlayDoesNotThrow() {
    SoundPlayer.play()
  }

  @Test("✅ SoundPlayer.play 可重複呼叫不造成異常")
  func testPlayRepeatedCalls() {
    SoundPlayer.play()
    SoundPlayer.play()
    SoundPlayer.play()
  }
}
