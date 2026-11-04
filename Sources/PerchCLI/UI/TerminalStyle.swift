import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

public struct TerminalWindow {
  public static var isTTY: Bool {
    isatty(STDOUT_FILENO) != 0 && isatty(STDIN_FILENO) != 0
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
}

public enum TerminalColor {
  private static let isTTY: Bool = {
    guard isatty(STDOUT_FILENO) != 0 else { return false }
    if ProcessInfo.processInfo.environment["NO_COLOR"] != nil { return false }
    if ProcessInfo.processInfo.environment["TERM"] == "dumb" { return false }
    return true
  }()

  private static func wrap(_ text: String, code: String) -> String {
    guard isTTY else { return text }
    return "\u{001B}[\(code)m\(text)\u{001B}[0m"
  }

  public static func bold(_ text: String) -> String { wrap(text, code: "1") }
  public static func dim(_ text: String) -> String { wrap(text, code: "2") }
  public static func red(_ text: String) -> String { wrap(text, code: "31") }
  public static func green(_ text: String) -> String { wrap(text, code: "32") }
  public static func yellow(_ text: String) -> String { wrap(text, code: "33") }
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
  var cyan: String { TerminalColor.cyan(self) }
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
    }
  }

  public func disable() {
    guard isRaw else { return }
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
  case ctrlC
  case ctrlD
  case ctrlO
  case ctrlP
  case ctrlU
  case unknown
}

public struct TerminalKeyReader {
  public static func readKey() -> TerminalKey {
    var firstByte: UInt8 = 0
    let n = read(STDIN_FILENO, &firstByte, 1)
    guard n == 1 else { return .unknown }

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
    case 9:
      return .tab
    case 10:
      return .newline
    case 13:
      return .enter
    case 127, 8:
      return .backspace
    case 27:
      var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
      if poll(&pfd, 1, 25) <= 0 {
        return .escape
      }

      var seqByte1: UInt8 = 0
      guard read(STDIN_FILENO, &seqByte1, 1) == 1 else { return .escape }

      if seqByte1 == 13 || seqByte1 == 10 {
        return .newline
      }

      if seqByte1 == UInt8(ascii: "[") || seqByte1 == UInt8(ascii: "O") {
        if poll(&pfd, 1, 25) <= 0 {
          return .unknown
        }
        var seqByte2: UInt8 = 0
        guard read(STDIN_FILENO, &seqByte2, 1) == 1 else { return .unknown }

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
          while poll(&pfd, 1, 15) > 0 {
            var b: UInt8 = 0
            if read(STDIN_FILENO, &b, 1) == 1 {
              tail.append(b)
              if b == UInt8(ascii: "~") || b == UInt8(ascii: "u") {
                break
              }
            }
          }
          let tailStr = String(decoding: tail, as: UTF8.self)
          if tailStr == "3~" {
            return .backspace
          }
          if tailStr.contains("13;2") || tailStr.contains("27;2") {
            return .newline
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
          var b: UInt8 = 0
          if read(STDIN_FILENO, &b, 1) == 1 {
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
