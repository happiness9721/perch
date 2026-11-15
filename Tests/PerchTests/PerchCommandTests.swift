import ArgumentParser
import Foundation
import Testing

@testable import PerchCLI

@Suite("PerchCommand CLI 參數解析測試")
struct PerchCommandTests {

  @Test("✅ 解析預設子指令 InteractiveCommand 與預設選項")
  func testParseDefaultInteractiveCommand() throws {
    let command = try PerchCommand.parseAsRoot([])
    let interactive = try #require(command as? InteractiveCommand)
    #expect(interactive.common.model == nil)
    #expect(interactive.common.reasoning == nil)
    #expect(interactive.common.tracing == false)
    #expect(interactive.common.tokens == false)
    #expect(interactive.common.resume == false)
    #expect(interactive.common.sessionId == nil)
  }

  @Test("✅ 解析 run 子指令與共用旗標選項")
  func testParseRunCommandWithOptions() throws {
    let command = try PerchCommand.parseAsRoot([
      "run",
      "--workspace", "/tmp/my-ws",
      "--model", "mock-local",
      "--reasoning", "high",
      "--tracing",
      "--tokens",
      "-r",
      "--session", "sess-42",
      "inspect", "Package.swift",
    ])
    let run = try #require(command as? RunCommand)
    #expect(run.common.workspace == "/tmp/my-ws")
    #expect(run.common.model == "mock-local")
    #expect(run.common.reasoning == "high")
    #expect(run.common.tracing == true)
    #expect(run.common.tokens == true)
    #expect(run.common.resume == true)
    #expect(run.common.sessionId == "sess-42")
    #expect(run.prompt == ["inspect", "Package.swift"])
  }
}
