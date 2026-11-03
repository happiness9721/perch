import Foundation

/// Manages per-session command input history for arrow key navigation (Up/Down).
public struct SessionInputHistory: Sendable, Equatable {
  public private(set) var entries: [String]
  private var historyIndex: Int
  private var savedDraft: String

  public init() {
    self.entries = []
    self.historyIndex = -1
    self.savedDraft = ""
  }

  public var count: Int {
    entries.count
  }

  public var isEmpty: Bool {
    entries.isEmpty
  }

  public mutating func recordInput(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if entries.last != trimmed {
      entries.append(trimmed)
    }
    historyIndex = -1
    savedDraft = ""
  }

  public mutating func historyPrevious(currentDraft: String) -> String? {
    guard !entries.isEmpty else { return nil }

    if historyIndex == -1 {
      savedDraft = currentDraft
      historyIndex = entries.count - 1
      return entries[historyIndex]
    } else if historyIndex > 0 {
      historyIndex -= 1
      return entries[historyIndex]
    } else {
      return entries[0]
    }
  }

  public mutating func historyNext() -> String? {
    guard !entries.isEmpty, historyIndex != -1 else { return nil }

    if historyIndex < entries.count - 1 {
      historyIndex += 1
      return entries[historyIndex]
    } else {
      historyIndex = -1
      return savedDraft
    }
  }
}
