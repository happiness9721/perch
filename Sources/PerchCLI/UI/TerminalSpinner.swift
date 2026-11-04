import Foundation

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
    guard TerminalWindow.isTTY else { return }
    lock.lock()
    if let msg = message {
      self.message = msg
    }
    guard !isRunning else {
      lock.unlock()
      return
    }
    isRunning = true
    lock.unlock()

    task = Task { [weak self, frames, onTick] in
      var index = 0
      while !Task.isCancelled {
        guard let self else { break }
        let currentMsg = self.lock.withLock { self.message }

        let frame = frames[index % frames.count]
        index += 1

        if let onTick {
          onTick("\(frame) \(currentMsg)")
        } else {
          print("\r\u{001B}[2K" + frame.bold.cyan + " " + currentMsg.dim, terminator: "")
          fflush(stdout)
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
      }
    }
  }

  public func updateMessage(_ msg: String) {
    lock.lock()
    self.message = msg
    lock.unlock()
  }

  public func stop() {
    guard TerminalWindow.isTTY else { return }
    lock.lock()
    guard isRunning else {
      lock.unlock()
      return
    }
    isRunning = false
    lock.unlock()

    task?.cancel()
    task = nil
    if onTick == nil {
      print("\r\u{001B}[2K", terminator: "")
      fflush(stdout)
    }
  }
}
