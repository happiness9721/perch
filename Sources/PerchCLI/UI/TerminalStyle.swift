import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

public struct TerminalWindow {
  nonisolated(unsafe) public static var forceTTY: Bool? = nil

  public static var isTTY: Bool {
    if let forced = forceTTY { return forced }
    return isatty(STDOUT_FILENO) != 0 && isatty(STDIN_FILENO) != 0
  }

  public static func size() -> (rows: Int, cols: Int) {
    #if canImport(Darwin) || canImport(Glibc)
      var ws = winsize()
      if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0, ws.ws_row > 0, ws.ws_col > 0 {
        return (Int(ws.ws_row), Int(ws.ws_col))
      }
    #endif
    return (24, 80)
  }

  public static func enterAlternateScreen() {
    guard isTTY else { return }
    print("\u{001B}[?1049h\u{001B}[2J\u{001B}[H", terminator: "")
    fflush(stdout)
  }

  public static func exitAlternateScreen() {
    guard isTTY else { return }
    print("\u{001B}[?1049l", terminator: "")
    fflush(stdout)
  }

  public static func clearAndHome() {
    guard isTTY else { return }
    print("\u{001B}[2J\u{001B}[H", terminator: "")
    fflush(stdout)
  }

  public static func moveCursor(row: Int, col: Int) {
    guard isTTY else { return }
    print("\u{001B}[\(row);\(col)H", terminator: "")
    fflush(stdout)
  }

  public static func moveCursorUp(_ lines: Int) {
    guard isTTY, lines > 0 else { return }
    print("\u{001B}[\(lines)A", terminator: "")
    fflush(stdout)
  }

  public static func moveCursorDown(_ lines: Int) {
    guard isTTY, lines > 0 else { return }
    print("\u{001B}[\(lines)B", terminator: "")
    fflush(stdout)
  }

  public static func moveCursorToColumn(_ col: Int) {
    guard isTTY else { return }
    print("\u{001B}[\(col)G", terminator: "")
    fflush(stdout)
  }

  public static func clearFromCursorToEnd() {
    guard isTTY else { return }
    print("\u{001B}[J", terminator: "")
    fflush(stdout)
  }

  public static func hideCursor() {
    guard isTTY else { return }
    print("\u{001B}[?25l", terminator: "")
    fflush(stdout)
  }

  public static func showCursor() {
    guard isTTY else { return }
    print("\u{001B}[?25h", terminator: "")
    fflush(stdout)
  }
}

public enum TerminalColor {
  nonisolated(unsafe) public static var forceColor: Bool? = nil

  private static var isTTY: Bool {
    if let forced = forceColor { return forced }
    guard isatty(STDOUT_FILENO) != 0 else { return false }
    if ProcessInfo.processInfo.environment["NO_COLOR"] != nil { return false }
    if ProcessInfo.processInfo.environment["TERM"] == "dumb" { return false }
    return true
  }

  private static func wrap(_ text: String, code: String) -> String {
    guard isTTY else { return text }
    return "\u{001B}[\(code)m\(text)\u{001B}[0m"
  }

  public static func bold(_ text: String) -> String { wrap(text, code: "1") }
  public static func dim(_ text: String) -> String { wrap(text, code: "2") }
  public static func red(_ text: String) -> String { wrap(text, code: "31") }
  public static func green(_ text: String) -> String { wrap(text, code: "32") }
  public static func yellow(_ text: String) -> String { wrap(text, code: "33") }
  public static func blue(_ text: String) -> String { wrap(text, code: "34") }
  public static func magenta(_ text: String) -> String { wrap(text, code: "35") }
  public static func cyan(_ text: String) -> String { wrap(text, code: "36") }
  public static func gray(_ text: String) -> String { wrap(text, code: "90") }
  public static func white(_ text: String) -> String { wrap(text, code: "97") }
  public static func black(_ text: String) -> String { wrap(text, code: "30") }
  public static func bgCyan(_ text: String) -> String { wrap(text, code: "46") }
  public static func bgBlue(_ text: String) -> String { wrap(text, code: "44") }

  /// Swift Orange Badge with bold white foreground text
  public static func bgSwiftOrange(_ text: String) -> String {
    guard isTTY else { return text }
    return "\u{001B}[48;2;234;88;12m\u{001B}[97m\u{001B}[1m\(text)\u{001B}[0m"
  }
}

extension String {
  var bold: String { TerminalColor.bold(self) }
  var dim: String { TerminalColor.dim(self) }
  var red: String { TerminalColor.red(self) }
  var green: String { TerminalColor.green(self) }
  var yellow: String { TerminalColor.yellow(self) }
  var magenta: String { TerminalColor.magenta(self) }
  var blue: String { TerminalColor.blue(self) }
  var gray: String { TerminalColor.gray(self) }
  var white: String { TerminalColor.white(self) }
  var black: String { TerminalColor.black(self) }
  var bgSwiftOrange: String { TerminalColor.bgSwiftOrange(self) }
}

// MARK: - Character and String Display Width (East Asian Wide & wcwidth)

private let _localeInit: Void = {
  #if canImport(Darwin) || canImport(Glibc)
    setlocale(LC_ALL, "")
  #endif
}()

extension Character {
  public var displayWidth: Int {
    _ = _localeInit
    guard let scalar = unicodeScalars.first else { return 0 }
    let val = Int32(scalar.value)
    #if canImport(Darwin) || canImport(Glibc)
      let w = wcwidth(val)
      if w >= 0 {
        return Int(w)
      }
    #endif

    let code = scalar.value
    if (code >= 0x1100 && code <= 0x115F)
      || (code >= 0x2E80 && code <= 0xA4CF && code != 0x303F)
      || (code >= 0xAC00 && code <= 0xD7A3)
      || (code >= 0xF900 && code <= 0xFAFF)
      || (code >= 0xFE10 && code <= 0xFE19)
      || (code >= 0xFE30 && code <= 0xFE6F)
      || (code >= 0xFF00 && code <= 0xFF60)
      || (code >= 0xFFE0 && code <= 0xFFE6)
      || (code >= 0x1F000 && code <= 0x1FFFF)
      || (code >= 0x20000 && code <= 0x2FFFD)
      || (code >= 0x30000 && code <= 0x3FFFD)
    {
      return 2
    }
    return 1
  }
}

extension String {
  public var displayWidth: Int {
    reduce(0) { $0 + $1.displayWidth }
  }

  /// 去除 ANSI escape 代碼後的可見顯示寬度（用於靠右對齊計算 padding）
  public var visibleDisplayWidth: Int {
    strippingANSI.displayWidth
  }

  /// 移除 ANSI 顏色/樣式 escape sequences（\u{001B}[...m）
  public var strippingANSI: String {
    guard utf8.contains(0x1B) else { return self }
    return replacingOccurrences(
      of: "\u{001B}\\[[0-9;]*[a-zA-Z]",
      with: "",
      options: .regularExpression
    )
  }

  public func displayPrefixWidth(upTo characterCount: Int) -> Int {
    let bounded = max(0, min(characterCount, count))
    return prefix(bounded).reduce(0) { $0 + $1.displayWidth }
  }
}

// MARK: - Terminal Raw Mode & Key Reader

public final class TerminalRawMode: @unchecked Sendable {
  private var originalTermios = termios()
  private var isRaw = false

  public init() {}

  public func enable() {
    guard TerminalWindow.isTTY, !isRaw else { return }
    guard tcgetattr(STDIN_FILENO, &originalTermios) == 0 else { return }

    var raw = originalTermios
    raw.c_lflag &= ~tcflag_t(ICANON | ECHO | IEXTEN)
    raw.c_iflag &= ~tcflag_t(IXON | ICRNL)

    #if canImport(Darwin)
      let vminIdx = Int(VMIN)
      let vtimeIdx = Int(VTIME)
    #elseif canImport(Glibc)
      let vminIdx = Int(VMIN)
      let vtimeIdx = Int(VTIME)
    #endif

    withUnsafeMutablePointer(to: &raw.c_cc) { ptr in
      let bytePtr = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: UInt8.self)
      bytePtr[vminIdx] = 1
      bytePtr[vtimeIdx] = 0
    }

    if tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) == 0 {
      isRaw = true
      let enablePaste = "\u{001B}[?2004h"
      enablePaste.withCString { ptr in
        _ = write(STDOUT_FILENO, ptr, strlen(ptr))
      }
    }
  }

  public func disable() {
    guard isRaw else { return }
    let disablePaste = "\u{001B}[?2004l"
    disablePaste.withCString { ptr in
      _ = write(STDOUT_FILENO, ptr, strlen(ptr))
    }
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &originalTermios)
    isRaw = false
  }

  deinit {
    disable()
  }
}

public enum TerminalKey: Equatable, Sendable {
  case char(Character)
  case enter
  case newline
  case tab
  case backspace
  case escape
  case up
  case down
  case left
  case right
  case home
  case end
  case pageUp
  case pageDown
  case ctrlC
  case ctrlD
  case ctrlO
  case ctrlP
  case ctrlU
  case ctrlA
  case ctrlE
  case ctrlW
  case ctrlL
  case windowResize
  case paste(String)
  case unknown
}

public final class TerminalKeyReader: @unchecked Sendable {
  public static let shared = TerminalKeyReader()

  public static func readKey(from fd: Int32 = STDIN_FILENO) -> TerminalKey {
    shared.readKey(from: fd)
  }

  public static func resetBuffer() {
    shared.resetBuffer()
  }

  private let lock = NSLock()
  private var unreadBuffer: [UInt8] = []

  public init() {}

  public func resetBuffer() {
    lock.withLock {
      unreadBuffer.removeAll()
    }
  }

  private func readByte(from fd: Int32) -> UInt8? {
    if let buffered = lock.withLock({ unreadBuffer.isEmpty ? nil : unreadBuffer.removeFirst() }) {
      return buffered
    }

    var b: UInt8 = 0
    while true {
      let n = read(fd, &b, 1)
      if n == 1 { return b }
      if n == -1 && errno == EINTR {
        continue
      }
      return nil
    }
  }

  private func hasPendingInput(from fd: Int32, timeoutMs: Int32) -> Bool {
    if lock.withLock({ !unreadBuffer.isEmpty }) {
      return true
    }

    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    guard poll(&pfd, 1, timeoutMs) > 0, (pfd.revents & Int16(POLLIN)) != 0 else {
      return false
    }

    var peekByte: UInt8 = 0
    let n = read(fd, &peekByte, 1)
    if n == 1 {
      lock.withLock {
        unreadBuffer.insert(peekByte, at: 0)
      }
      return true
    }
    return false
  }

  private func findSequence(_ needle: [UInt8], in haystack: [UInt8]) -> Range<Int>? {
    guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
    let maxStart = haystack.count - needle.count
    for i in 0...maxStart {
      var match = true
      for j in 0..<needle.count {
        if haystack[i + j] != needle[j] {
          match = false
          break
        }
      }
      if match {
        return i..<(i + needle.count)
      }
    }
    return nil
  }

  private func readBracketedPaste(from fd: Int32) -> TerminalKey {
    let endMarker: [UInt8] = [
      0x1B,
      UInt8(ascii: "["),
      UInt8(ascii: "2"),
      UInt8(ascii: "0"),
      UInt8(ascii: "1"),
      UInt8(ascii: "~"),
    ]
    var pasteBytes: [UInt8] = []

    lock.lock()
    if !unreadBuffer.isEmpty {
      pasteBytes.append(contentsOf: unreadBuffer)
      unreadBuffer.removeAll()
    }
    lock.unlock()

    var chunk = [UInt8](repeating: 0, count: 1024)
    while true {
      if let range = findSequence(endMarker, in: pasteBytes) {
        let contentBytes = Array(pasteBytes[..<range.lowerBound])
        let trailingBytes = Array(pasteBytes[range.upperBound...])
        if !trailingBytes.isEmpty {
          lock.lock()
          unreadBuffer.append(contentsOf: trailingBytes)
          lock.unlock()
        }
        let rawText = String(decoding: contentBytes, as: UTF8.self)
        let normalized =
          rawText
          .replacingOccurrences(of: "\r\n", with: "\n")
          .replacingOccurrences(of: "\r", with: "\n")
        return .paste(normalized)
      }

      var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      if poll(&pfd, 1, 1000) <= 0 {
        break
      }

      let n = read(fd, &chunk, chunk.count)
      guard n > 0 else { break }
      pasteBytes.append(contentsOf: chunk[0..<n])
    }

    if let range = findSequence(endMarker, in: pasteBytes) {
      let contentBytes = Array(pasteBytes[..<range.lowerBound])
      let trailingBytes = Array(pasteBytes[range.upperBound...])
      if !trailingBytes.isEmpty {
        lock.lock()
        unreadBuffer.append(contentsOf: trailingBytes)
        lock.unlock()
      }
      let rawText = String(decoding: contentBytes, as: UTF8.self)
      let normalized =
        rawText
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
      return .paste(normalized)
    }

    let rawText = String(decoding: pasteBytes, as: UTF8.self)
    let normalized =
      rawText
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    return .paste(normalized)
  }

  public func readKey(from fd: Int32 = STDIN_FILENO) -> TerminalKey {
    guard let firstByte = readByte(from: fd) else { return .unknown }

    switch firstByte {
    case 3:
      return .ctrlC
    case 4:
      return .ctrlD
    case 15:
      return .ctrlO
    case 16:
      return .ctrlP
    case 21:
      return .ctrlU
    case 23:
      return .ctrlW
    case 1:
      return .ctrlA
    case 5:
      return .ctrlE
    case 9:
      return .tab
    case 10:
      return .newline
    case 12:
      return .ctrlL
    case 13:
      if hasPendingInput(from: fd, timeoutMs: 15) {
        return .newline
      }
      return .enter
    case 127, 8:
      return .backspace
    case 27:
      if !hasPendingInput(from: fd, timeoutMs: 25) {
        return .escape
      }

      guard let seqByte1 = readByte(from: fd) else { return .escape }

      if seqByte1 == 13 || seqByte1 == 10 {
        return .newline
      }

      if seqByte1 == UInt8(ascii: "[") || seqByte1 == UInt8(ascii: "O") {
        if !hasPendingInput(from: fd, timeoutMs: 25) {
          return .unknown
        }
        guard let seqByte2 = readByte(from: fd) else { return .unknown }

        switch seqByte2 {
        case UInt8(ascii: "A"): return .up
        case UInt8(ascii: "B"): return .down
        case UInt8(ascii: "C"): return .right
        case UInt8(ascii: "D"): return .left
        case UInt8(ascii: "H"): return .home
        case UInt8(ascii: "F"): return .end
        case UInt8(ascii: "Z"): return .tab
        default:
          var tail: [UInt8] = [seqByte2]
          while hasPendingInput(from: fd, timeoutMs: 15) {
            guard let b = readByte(from: fd) else { break }
            tail.append(b)
            if b == UInt8(ascii: "~") || b == UInt8(ascii: "u") {
              break
            }
          }
          let tailStr = String(decoding: tail, as: UTF8.self)
          if tailStr == "3~" {
            return .backspace
          }
          if tailStr == "5~" {
            return .pageUp
          }
          if tailStr == "6~" {
            return .pageDown
          }
          if tailStr == "1~" || tailStr == "7~" {
            return .home
          }
          if tailStr == "4~" || tailStr == "8~" {
            return .end
          }
          if tailStr.contains("13;2") || tailStr.contains("27;2") {
            return .newline
          }
          if tailStr == "200~" {
            return readBracketedPaste(from: fd)
          }
          return .unknown
        }
      }
      return .unknown

    default:
      let expectedBytes: Int
      if firstByte & 0x80 == 0 {
        expectedBytes = 1
      } else if firstByte & 0xE0 == 0xC0 {
        expectedBytes = 2
      } else if firstByte & 0xF0 == 0xE0 {
        expectedBytes = 3
      } else if firstByte & 0xF8 == 0xF0 {
        expectedBytes = 4
      } else {
        expectedBytes = 1
      }

      var bytes = [firstByte]
      if expectedBytes > 1 {
        for _ in 1..<expectedBytes {
          if let b = readByte(from: fd) {
            bytes.append(b)
          }
        }
      }
      if let str = String(bytes: bytes, encoding: .utf8), let char = str.first {
        return .char(char)
      }
      return .unknown
    }
  }
}
