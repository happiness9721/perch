import Foundation
import PerchCore
import Testing

@Suite("SoundPlayer 提示音播放器測試")
struct SoundPlayerTests {

  @Test("✅ bellByte 應為 ASCII BEL 字元 (0x07)")
  func testBellByteValue() {
    #expect(SoundPlayer.bellByte == 0x07)
  }

  @Test("✅ play() 僅寫入終端機 BEL 字元 (0x07)")
  func testPlayWritesOnlyBellByte() {
    var capturedData = Data()
    SoundPlayer.play(writer: { data in
      capturedData.append(data)
    })

    #expect(capturedData == Data([0x07]))
  }
}
