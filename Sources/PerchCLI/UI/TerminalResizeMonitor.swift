import Dispatch
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  @preconcurrency import Glibc
#endif

/// 終端機視窗大小變更 (SIGWINCH) 監聽器
///
/// 監聽作業系統核心送出的 SIGWINCH 訊號，並透過防抖動 (debounce) 機制，
/// 避免在使用者拖曳視窗或 tmux 窗格縮放時頻繁刷新終端機畫面造成閃爍。
public final class TerminalResizeMonitor: @unchecked Sendable {
  private let queue: DispatchQueue
  private var signalSource: (any DispatchSourceSignal)?
  private var debounceWorkItem: DispatchWorkItem?
  private let debounceIntervalMs: Int
  private let onResize: @Sendable () -> Void
  private let lock = NSLock()
  private var isCancelled = false

  public init(
    debounceIntervalMs: Int = 40,
    onResize: @escaping @Sendable () -> Void
  ) {
    self.debounceIntervalMs = debounceIntervalMs
    self.onResize = onResize
    self.queue = DispatchQueue(label: "perch.terminal.resize", qos: .userInteractive)

    #if canImport(Darwin) || canImport(Glibc)
      signal(SIGWINCH, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: queue)
      source.setEventHandler { [weak self] in
        self?.handleSignal()
      }
      source.resume()
      self.signalSource = source
    #endif
  }

  private func handleSignal() {
    lock.lock()
    guard !isCancelled else {
      lock.unlock()
      return
    }
    debounceWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.lock.lock()
      let cancelled = self.isCancelled
      self.lock.unlock()
      guard !cancelled else { return }
      self.onResize()
    }
    debounceWorkItem = workItem
    lock.unlock()

    queue.asyncAfter(
      deadline: .now() + .milliseconds(debounceIntervalMs),
      execute: workItem
    )
  }

  /// 供測試環境直接觸發回呼
  public func triggerForTesting() {
    onResize()
  }

  public func cancel() {
    lock.lock()
    defer { lock.unlock() }
    guard !isCancelled else { return }
    isCancelled = true
    debounceWorkItem?.cancel()
    debounceWorkItem = nil
    #if canImport(Darwin) || canImport(Glibc)
      signalSource?.cancel()
      signalSource = nil
      signal(SIGWINCH, SIG_DFL)
    #endif
  }

  deinit {
    cancel()
  }
}
