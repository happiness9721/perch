import Foundation
import PerchCore
import Testing

final class MockOpenAIURLProtocol: URLProtocol, @unchecked Sendable {
  private static let lock = NSLock()
  static nonisolated(unsafe) var handlers:
    [String: @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)] = [:]

  static func register(
    testId: String, handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
  ) {
    lock.lock()
    handlers[testId] = handler
    lock.unlock()
  }

  static func unregister(testId: String) {
    lock.lock()
    handlers.removeValue(forKey: testId)
    lock.unlock()
  }

  override class func canInit(with request: URLRequest) -> Bool {
    true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    let testId = request.value(forHTTPHeaderField: "X-Test-Id") ?? ""
    Self.lock.lock()
    let handler = Self.handlers[testId]
    Self.lock.unlock()

    guard let handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.unknown))
      return
    }

    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

@Suite("OpenAI API 格式整合與通訊測試 (OpenAIClient)")
struct OpenAIClientTests {

  private func createMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockOpenAIURLProtocol.self]
    return URLSession(configuration: config)
  }

  @Test("✅ 正確解析 OpenAI Chat Completion 文字回覆")
  func testTextResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockOpenAIURLProtocol.register(testId: testId) { request in
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
      #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")

      let json = """
        {
          "id": "chatcmpl-test-1",
          "choices": [
            {
              "index": 0,
              "message": {
                "role": "assistant",
                "content": "Hello from OpenAI!"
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

    let client = OpenAIClient(
      modelId: "gpt-4o",
      baseUrl: "https://api.openai.com/v1",
      apiKey: "sk-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let response = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Hello")],
      tools: []
    )

    #expect(response == .message("Hello from OpenAI!"))
  }

  @Test("✅ 正確解析 OpenAI Tool Calls 回覆並反序列化 arguments")
  func testToolCallsResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockOpenAIURLProtocol.register(testId: testId) { request in
      let json = """
        {
          "id": "chatcmpl-tool-test",
          "choices": [
            {
              "index": 0,
              "message": {
                "role": "assistant",
                "content": null,
                "tool_calls": [
                  {
                    "id": "call-12345",
                    "type": "function",
                    "function": {
                      "name": "view_file",
                      "arguments": "{\\"path\\":\\"main.swift\\",\\"start_line\\":10}"
                    }
                  }
                ]
              },
              "finish_reason": "tool_calls"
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

    let client = OpenAIClient(
      modelId: "gpt-4o",
      baseUrl: "https://api.openai.com/v1",
      apiKey: "sk-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let response = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Please read main.swift")],
      tools: [ViewFileTool()]
    )

    switch response {
    case .toolCalls(let calls):
      #expect(calls.count == 1)
      let call = calls[0]
      #expect(call.id == "call-12345")
      #expect(call.name == "view_file")
      #expect((call.arguments["path"] as? String) == "main.swift")
      #expect((call.arguments["start_line"] as? Int) == 10)
    case .message(let text):
      Issue.record("Expected tool calls but got message: \(text)")
    }
  }
}
