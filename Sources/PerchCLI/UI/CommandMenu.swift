import Foundation

public struct PerchCommandItem: Sendable, Equatable {
  public let name: String
  public let description: String
  public let insertText: String

  public init(name: String, description: String, insertText: String? = nil) {
    self.name = name
    self.description = description
    self.insertText = insertText ?? (name + " ")
  }
}

public struct CommandMenuState: Sendable, Equatable {
  public var allCommands: [PerchCommandItem]
  public private(set) var filteredCommands: [PerchCommandItem]
  public private(set) var selectedIndex: Int
  public private(set) var isVisible: Bool

  public static let defaultCommands: [PerchCommandItem] = [
    PerchCommandItem(
      name: "/model",
      description: "Switch or view active model",
      insertText: "/model "
    ),
    PerchCommandItem(
      name: "/reasoning",
      description: "Set reasoning tier (low/standard/high)",
      insertText: "/reasoning "
    ),
    PerchCommandItem(
      name: "/ask",
      description: "Ask question about workspace in read-only mode (no file edits)",
      insertText: "/ask "
    ),
    PerchCommandItem(
      name: "/tokens",
      description: "Toggle turn token consumption metrics",
      insertText: "/tokens "
    ),
    PerchCommandItem(
      name: "/tokens on",
      description: "Show token usage (in/out/cache) after each turn",
      insertText: "/tokens on"
    ),
    PerchCommandItem(
      name: "/tokens off",
      description: "Hide token usage after each turn",
      insertText: "/tokens off"
    ),
    PerchCommandItem(
      name: "/tracing",
      description: "Toggle model request/response inspection",
      insertText: "/tracing "
    ),
    PerchCommandItem(
      name: "/tracing on",
      description: "Enable verbose model request/response tracing",
      insertText: "/tracing on"
    ),
    PerchCommandItem(
      name: "/tracing off",
      description: "Disable model request/response tracing",
      insertText: "/tracing off"
    ),
    PerchCommandItem(
      name: "/skills",
      description: "List loaded skills and instructions",
      insertText: "/skills"
    ),
    PerchCommandItem(
      name: "/help",
      description: "Show harness help guide",
      insertText: "/help"
    ),
    PerchCommandItem(
      name: "/clear",
      description: "Clear conversation history",
      insertText: "/clear"
    ),
    PerchCommandItem(
      name: "/exit",
      description: "Exit interactive harness",
      insertText: "/exit"
    ),
    PerchCommandItem(
      name: "/test-escape-read",
      description: "Verify sandbox blocks reading ~/.bashrc",
      insertText: "test-escape-read"
    ),
    PerchCommandItem(
      name: "/test-escape-write",
      description: "Verify sandbox blocks writing /etc/",
      insertText: "test-escape-write"
    ),
    PerchCommandItem(
      name: "/test-traversal",
      description: "Verify path traversal ../../ is rejected",
      insertText: "test-traversal"
    ),
  ]

  public init(commands: [PerchCommandItem] = defaultCommands) {
    self.allCommands = commands
    self.filteredCommands = commands
    self.selectedIndex = 0
    self.isVisible = false
  }

  public mutating func addCommands(_ commands: [PerchCommandItem]) {
    for cmd in commands {
      if !allCommands.contains(where: { $0.name == cmd.name }) {
        allCommands.append(cmd)
      }
    }
    filteredCommands = allCommands
  }

  public mutating func update(query: String) {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("/") else {
      isVisible = false
      filteredCommands = []
      selectedIndex = 0
      return
    }

    if trimmed == "/" {
      // Only show top-level commands without sub-arguments
      filteredCommands = allCommands.filter { !$0.name.contains(" ") }
    } else if trimmed.hasPrefix("/model ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/model"
      }
    } else if trimmed.hasPrefix("/tokens ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/tokens"
      }
    } else if trimmed.hasPrefix("/tracing ") {
      let subQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(subQuery) && item.name != "/tracing"
      }
    } else {
      let lowerQuery = trimmed.lowercased()
      filteredCommands = allCommands.filter { item in
        item.name.lowercased().hasPrefix(lowerQuery)
      }
    }

    isVisible = !filteredCommands.isEmpty
    if selectedIndex >= filteredCommands.count {
      selectedIndex = max(0, filteredCommands.count - 1)
    }
  }

  public mutating func selectNext() {
    guard isVisible, !filteredCommands.isEmpty else { return }
    selectedIndex = (selectedIndex + 1) % filteredCommands.count
  }

  public mutating func selectPrevious() {
    guard isVisible, !filteredCommands.isEmpty else { return }
    selectedIndex = (selectedIndex - 1 + filteredCommands.count) % filteredCommands.count
  }

  public var selectedCommand: PerchCommandItem? {
    guard isVisible, selectedIndex >= 0, selectedIndex < filteredCommands.count else {
      return nil
    }
    return filteredCommands[selectedIndex]
  }

  public mutating func hide() {
    isVisible = false
  }
}
