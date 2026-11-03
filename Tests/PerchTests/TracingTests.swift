import Foundation
import PerchCLI
import PerchCore
import Testing

@Suite("通訊追蹤功能測試 (Tracing)")
struct TracingTests {

  @Test("✅ formatTraceBox 正確產生視覺化外框與標題")
  func testFormatTraceBox() {
    let box = PerchTheme.formatTraceBox(
      title: "TRACE → MODEL: test-model",
      content: "{\n  \"message\": \"test\"\n}",
      maxCols: 60
    )

    #expect(box.contains("TRACE → MODEL: test-model"))
    #expect(box.contains("┌──"))
    #expect(box.contains("│"))
    #expect(box.contains("└──"))
  }

  @Test("✅ OpenAIClient 於呼叫時觸發 traceHandler 輸出發送與接收內容")
  func testOpenAIClientTracer() async throws {
    let testId = UUID().uuidString
    let mockSession = {
      let config = URLSessionConfiguration.ephemeral
      config.protocolClasses = [MockOpenAIURLProtocol.self]
      return URLSession(configuration: config)
    }()

    MockOpenAIURLProtocol.register(testId: testId) { request in
      let json = """
        {
          "id": "chatcmpl-trace-test",
          "choices": [
            {
              "index": 0,
              "message": {
                "role": "assistant",
                "content": "Trace response"
              },
              "finish_reason": "stop"
            }
          ]
        }
        """
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, Data(json.utf8))
    }
    defer { MockOpenAIURLProtocol.unregister(testId: testId) }

    final class TraceRecorder: @unchecked Sendable {
      var traces: [(title: String, content: String)] = []
      let lock = NSLock()
      func record(title: String, content: String) {
        lock.lock()
        traces.append((title, content))
        lock.unlock()
      }
    }

    let recorder = TraceRecorder()

    let client = OpenAIClient(
      modelId: "test-model",
      baseUrl: "https://api.test.com/v1",
      apiKey: "test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession,
      traceHandler: { title, content in
        recorder.record(title: title, content: content)
      }
    )

    let resp = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Hello trace")],
      tools: []
    )

    #expect(resp == .message("Trace response"))
    #expect(recorder.traces.count == 2)
    #expect(recorder.traces[0].title.contains("TRACE → MODEL"))
    #expect(recorder.traces[0].content.contains("Hello trace"))
    #expect(recorder.traces[1].title.contains("TRACE ← MODEL"))
    #expect(recorder.traces[1].content.contains("Trace response"))
  }

  @Test("✅ 指令選單包含 /tracing, /tracing on, /tracing off")
  func testTracingCommandMenu() {
    var menu = CommandMenuState()
    menu.update(query: "/tracing")
    #expect(menu.isVisible)
    let names = menu.filteredCommands.map { $0.name }
    #expect(names.contains("/tracing"))
    #expect(names.contains("/tracing on"))
    #expect(names.contains("/tracing off"))
  }
}
