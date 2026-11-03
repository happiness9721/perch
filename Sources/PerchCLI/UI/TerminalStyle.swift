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
}
