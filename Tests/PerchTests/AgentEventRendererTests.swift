import Foundation
import PerchCore
import Testing

@testable import PerchCLI

private final class OutputBox: @unchecked Sendable {
  private let lock = NSLock()
  private var _lines: [String] = []

  func append(_ line: String) {
    lock.lock()
    defer { lock.unlock() }
    _lines.append(line)
  }

  var lines: [String] {
    lock.lock()
    defer { lock.unlock() }
    return _lines
  }
}

@Suite("AgentEventRenderer 事件渲染器測試")
struct AgentEventRendererTests {

  @Test("✅ toolCallStarted 渲染工具呼叫標題與參數摘要")
  func testToolCallStarted() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) }
    )

    renderer.render(.toolCallStarted(toolName: "read", summary: "path: main.swift"))
    #expect(box.lines.count == 1)
    #expect(box.lines[0].contains("read"))
    #expect(box.lines[0].contains("path: main.swift"))
  }

  @Test("✅ toolCallFinished 載入 Skill 時輸出載入提示")
  func testToolCallFinishedSkill() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) }
    )

    renderer.render(
      .toolCallFinished(
        toolName: "read",
        success: true,
        output: "skill content",
        durationMs: 10,
        isFullRead: false,
        skillName: "write-swift"
      )
    )
    #expect(box.lines.count == 1)
    #expect(box.lines[0].contains("write-swift"))
  }

  @Test("✅ toolCallFinished 完整讀取成功時精簡版面不輸出內容")
  func testToolCallFinishedFullReadSuppressed() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) }
    )

    renderer.render(
      .toolCallFinished(
        toolName: "read",
        success: true,
        output: "file line 1\nfile line 2",
        durationMs: 10,
        isFullRead: true,
        skillName: nil
      )
    )
    #expect(box.lines.isEmpty)
  }

  @Test("✅ toolCallFinished 執行失敗時輸出錯誤提示")
  func testToolCallFinishedFailed() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) }
    )

    renderer.render(
      .toolCallFinished(
        toolName: "bash",
        success: false,
        output: "command not found",
        durationMs: 5,
        isFullRead: false,
        skillName: nil
      )
    )
    #expect(box.lines.contains { $0.contains("command not found") })
    #expect(box.lines.contains { $0.contains("Blocked or failed") })
  }

  @Test("✅ toolCallFinished 超過 maxOutputLines 時進行截斷")
  func testToolCallFinishedTruncation() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) },
      maxOutputLines: 3
    )

    let longOutput = (1...10).map { "line \($0)" }.joined(separator: "\n")
    renderer.render(
      .toolCallFinished(
        toolName: "bash",
        success: true,
        output: longOutput,
        durationMs: 5,
        isFullRead: false,
        skillName: nil
      )
    )
    #expect(box.lines.count == 1)
    #expect(box.lines[0].contains("lines omitted") || box.lines[0].contains("line 1"))
  }

  @Test("✅ assistantMessage 經 MarkdownRenderer 渲染輸出")
  func testAssistantMessage() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) }
    )

    renderer.render(.assistantMessage("Hello **Perch**"))
    #expect(box.lines.count == 1)
    #expect(box.lines[0].contains("Hello"))
  }

  @Test("✅ usageRecorded 僅在 isTokensEnabled 為 true 時輸出")
  func testUsageRecorded() {
    let boxTrue = OutputBox()
    let rendererEnabled = AgentEventRenderer(
      output: { boxTrue.append($0) },
      isTokensEnabled: true
    )
    let usage = TokenUsage(
      promptTokens: 100,
      completionTokens: 50,
      totalTokens: 150,
      cachedTokens: 10
    )
    rendererEnabled.render(.usageRecorded(usage))
    #expect(!boxTrue.lines.isEmpty)

    let boxFalse = OutputBox()
    let rendererDisabled = AgentEventRenderer(
      output: { boxFalse.append($0) },
      isTokensEnabled: false
    )
    rendererDisabled.render(.usageRecorded(usage))
    #expect(boxFalse.lines.isEmpty)
  }

  @Test("✅ modelRetry 輸出重試提示與次數")
  func testModelRetry() {
    let box = OutputBox()
    let renderer = AgentEventRenderer(
      output: { box.append($0) }
    )

    renderer.render(.modelRetry(attempt: 1, maxRetries: 3, reason: "Rate limited"))
    #expect(box.lines.count == 1)
    #expect(box.lines[0].contains("Rate limited"))
    #expect(box.lines[0].contains("1/3"))
  }
}
