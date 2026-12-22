import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  @preconcurrency import Glibc
#endif

public final class TerminalSpinner: @unchecked Sendable {
  private let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
  private var isRunning = false
  private var task: Task<Void, Never>?
  private var message: String
  private let onTick: (@Sendable (String) -> Void)?
  private let lock = NSLock()

  public init(message: String = "Thinking...", onTick: (@Sendable (String) -> Void)? = nil) {
    self.message = message
    self.onTick = onTick
  }

  public func start(message: String? = nil) {
    guard onTick != nil || TerminalWindow.isTTY else { return }
    let shouldStart: Bool = lock.withLock {
      if let msg = message {
        self.message = msg
      }
      guard !isRunning else { return false }
      isRunning = true
      return true
    }
    guard shouldStart else { return }

    task = Task { [weak self, frames, onTick] in
      var index = 0
      while !Task.isCancelled {
        guard let self else { break }
        let (isActive, currentMsg) = self.lock.withLock { (self.isRunning, self.message) }
        guard isActive, !Task.isCancelled else { break }

        let frame = frames[index % frames.count]
        index += 1

        if let onTick {
          onTick("\(frame) \(currentMsg)")
        } else {
          print("\r\u{001B}[2K" + frame.bold.blue + " " + currentMsg.dim, terminator: "")
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
      }
    }
  }

  public func updateMessage(_ msg: String) {
    lock.withLock {
      self.message = msg
    }
  }

  public func stop() {
    guard onTick != nil || TerminalWindow.isTTY else { return }
    let shouldStop: Bool = lock.withLock {
      guard isRunning else { return false }
      isRunning = false
      return true
    }
    guard shouldStop else { return }

    task?.cancel()
    task = nil
    if onTick == nil {
      print("\r\u{001B}[2K", terminator: "")
    }
  }
}
