import ArgumentParser
import Foundation

@main
struct PerchCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "perch",
    abstract: "Minimalist, secure agent tool harness CLI."
  )

  func run() async throws {
    print("Perch Agent Harness")
  }
}
