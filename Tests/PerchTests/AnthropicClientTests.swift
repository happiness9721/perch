import Foundation
import PerchCore
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

final class MockAnthropicURLProtocol: URLProtocol, @unchecked Sendable {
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

extension URLRequest {
  fileprivate func extractBodyData() -> Data? {
    if let body = self.httpBody {
      return body
    }
    guard let stream = self.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let bufferSize = 4096
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
      let readCount = stream.read(buffer, maxLength: bufferSize)
      if readCount > 0 {
        data.append(buffer, count: readCount)
      } else {
        break
      }
    }
    return data
  }
}

@Suite("Anthropic (Claude) API 格式整合與通訊測試 (AnthropicClient)")
struct AnthropicClientTests {

  private func createMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockAnthropicURLProtocol.self]
    return URLSession(configuration: config)
  }

  @Test("✅ 正確解析 Anthropic Messages 文字回覆")
  func testTextResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockAnthropicURLProtocol.register(testId: testId) { request in
      #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
      #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
      #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
      #expect(request.url?.path.hasSuffix("/v1/messages") == true)

      let json = """
        {
          "id": "msg_01X9",
          "type": "message",
          "role": "assistant",
          "content": [
            {
              "type": "text",
              "text": "Hello from Claude!"
            }
          ],
          "stop_reason": "end_turn",
          "usage": {
            "input_tokens": 25,
            "output_tokens": 10,
            "cache_read_input_tokens": 5
          }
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
    defer { MockAnthropicURLProtocol.unregister(testId: testId) }

    let client = AnthropicClient(
      modelId: "claude-3-5-sonnet-20241022",
      baseUrl: "https://api.anthropic.com",
      apiKey: "sk-ant-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let messages = [ChatMessage(role: .user, content: "Hello!")]
    let resp = try await client.generateResponse(messages: messages, tools: [])

    #expect(resp.content == "Hello from Claude!")
    #expect(resp.toolCalls == nil)

    #expect(client.latestUsage?.promptTokens == 25)
    #expect(client.latestUsage?.completionTokens == 10)
    #expect(client.latestUsage?.cachedTokens == 5)
    #expect(client.latestUsage?.totalTokens == 35)
  }

  @Test("✅ 正確序列化 Tool 與解析 tool_use 工具呼叫")
  func testToolUseResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    struct DummyTool: AgentTool {
      let name = "read"
      let description = "Read file"
      var parametersSchema: [String: Any]? {
        [
          "type": "object",
          "properties": [
            "path": ["type": "string"]
          ],
          "required": ["path"],
        ]
      }
      func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
        .success("done")
      }
    }

    MockAnthropicURLProtocol.register(testId: testId) { request in
      guard let bodyData = request.extractBodyData(),
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
      else {
        Issue.record("Missing request body")
        throw URLError(.badServerResponse)
      }

      // 檢查 tools 格式 (Anthropic 使用 input_schema)
      let tools = json["tools"] as? [[String: Any]]
      #expect(tools?.count == 1)
      #expect(tools?[0]["name"] as? String == "read")
      let schema = tools?[0]["input_schema"] as? [String: Any]
      #expect(schema?["type"] as? String == "object")

      // 檢查 max_tokens
      #expect(json["max_tokens"] as? Int != nil)

      let respJson = """
        {
          "id": "msg_02Y1",
          "type": "message",
          "role": "assistant",
          "content": [
            {
              "type": "text",
              "text": "Checking file..."
            },
            {
              "type": "tool_use",
              "id": "toolu_01ABC",
              "name": "read",
              "input": {
                "path": "Package.swift"
              }
            }
          ],
          "stop_reason": "tool_use",
          "usage": {
            "input_tokens": 50,
            "output_tokens": 20
          }
        }
        """
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 200,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, Data(respJson.utf8))
    }
    defer { MockAnthropicURLProtocol.unregister(testId: testId) }

    let client = AnthropicClient(
      modelId: "claude-3-7-sonnet-20250219",
      baseUrl: "https://api.anthropic.com/v1",
      apiKey: "sk-ant-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let resp = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Read Package.swift")],
      tools: [DummyTool()]
    )

    let calls = try #require(resp.toolCalls)
    #expect(calls.count == 1)
    #expect(calls[0].id == "toolu_01ABC")
    #expect(calls[0].name == "read")
    #expect(calls[0].arguments["path"] as? String == "Package.swift")
  }

  @Test("✅ 正確將連續 Tool 回傳合併至單一 user role 訊息，確保角色嚴格交替")
  func testConsecutiveToolResultsConsolidation() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockAnthropicURLProtocol.register(testId: testId) { request in
      guard let bodyData = request.extractBodyData(),
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let msgs = json["messages"] as? [[String: Any]]
      else {
        throw URLError(.badServerResponse)
      }

      // 檢查序列化訊息：user -> assistant -> user (包含兩個 tool_result)
      #expect(msgs.count == 3)
      #expect(msgs[0]["role"] as? String == "user")
      #expect(msgs[1]["role"] as? String == "assistant")
      #expect(msgs[2]["role"] as? String == "user")

      // 檢查第 3 則訊息的 content 內有兩個 tool_result blocks
      if let contentBlocks = msgs[2]["content"] as? [[String: Any]] {
        #expect(contentBlocks.count == 2)
        #expect(contentBlocks[0]["type"] as? String == "tool_result")
        #expect(contentBlocks[0]["tool_use_id"] as? String == "toolu_1")
        #expect(contentBlocks[0]["content"] as? String == "file 1 content")
        #expect(contentBlocks[1]["type"] as? String == "tool_result")
        #expect(contentBlocks[1]["tool_use_id"] as? String == "toolu_2")
        #expect(contentBlocks[1]["content"] as? String == "file 2 content")
      } else {
        Issue.record("Expected content blocks array for user message with tool results")
      }

      let respJson = """
        {
          "id": "msg_03",
          "type": "message",
          "role": "assistant",
          "content": [
            {
              "type": "text",
              "text": "Both files processed."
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
      return (response, Data(respJson.utf8))
    }
    defer { MockAnthropicURLProtocol.unregister(testId: testId) }

    let client = AnthropicClient(
      modelId: "claude-3-5-haiku-20241022",
      baseUrl: "https://api.anthropic.com",
      apiKey: "sk-ant-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let messages: [ChatMessage] = [
      ChatMessage(role: .user, content: "Process both files"),
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [
          ToolCall(id: "toolu_1", name: "read", arguments: ["path": "1.txt"]),
          ToolCall(id: "toolu_2", name: "read", arguments: ["path": "2.txt"]),
        ]
      ),
      ChatMessage(role: .tool, content: "file 1 content", toolCallId: "toolu_1"),
      ChatMessage(role: .tool, content: "file 2 content", toolCallId: "toolu_2"),
    ]

    let resp = try await client.generateResponse(messages: messages, tools: [])
    #expect(resp.content == "Both files processed.")
  }

  @Test("✅ 支援視覺圖片附件 (image content block)")
  func testVisionAttachment() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockAnthropicURLProtocol.register(testId: testId) { request in
      guard let bodyData = request.extractBodyData(),
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let msgs = json["messages"] as? [[String: Any]],
        let userContent = msgs.first?["content"] as? [[String: Any]]
      else {
        throw URLError(.badServerResponse)
      }

      // 檢查是否有 image block 與 text block
      let hasImage = userContent.contains { $0["type"] as? String == "image" }
      let hasText = userContent.contains { $0["type"] as? String == "text" }
      #expect(hasImage)
      #expect(hasText)

      let respJson = """
        {
          "id": "msg_04",
          "type": "message",
          "role": "assistant",
          "content": [
            {
              "type": "text",
              "text": "Image saw a blue button."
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
      return (response, Data(respJson.utf8))
    }
    defer { MockAnthropicURLProtocol.unregister(testId: testId) }

    let client = AnthropicClient(
      modelId: "claude-3-5-sonnet-20241022",
      baseUrl: "https://api.anthropic.com",
      apiKey: "sk-ant-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession,
      supportsVision: true
    )

    let att = Attachment(
      relativePath: "button.png",
      absolutePath: "/tmp/button.png",
      mimeType: "image/png",
      data: Data([0x89, 0x50, 0x4E, 0x47])
    )
    let messages = [ChatMessage(role: .user, content: "Describe this image", attachments: [att])]
    let resp = try await client.generateResponse(messages: messages, tools: [])
    #expect(resp.content == "Image saw a blue button.")
  }

  @Test("✅ HTTP 錯誤狀態碼時拋出 PerchAPIError.httpError")
  func testHttpError() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockAnthropicURLProtocol.register(testId: testId) { request in
      let errJson = """
        {
          "type": "error",
          "error": {
            "type": "authentication_error",
            "message": "invalid x-api-key"
          }
        }
        """
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 401,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, Data(errJson.utf8))
    }
    defer { MockAnthropicURLProtocol.unregister(testId: testId) }

    let client = AnthropicClient(
      modelId: "claude-3-5-sonnet-20241022",
      baseUrl: "https://api.anthropic.com",
      apiKey: "invalid-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    do {
      _ = try await client.generateResponse(
        messages: [ChatMessage(role: .user, content: "Hi")], tools: [])
      Issue.record("Expected httpError")
    } catch let PerchAPIError.httpError(status, body) {
      #expect(status == 401)
      #expect(body.contains("invalid x-api-key"))
    }
  }

  @Test("✅ 正確同時解析 text 區塊與 tool_use 工具呼叫區塊")
  func testSimultaneousTextAndToolUseResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockAnthropicURLProtocol.register(testId: testId) { request in
      let respJson = """
        {
          "id": "msg_both",
          "type": "message",
          "role": "assistant",
          "content": [
            {
              "type": "text",
              "text": "讓我先為您檢查專案結構。"
            },
            {
              "type": "tool_use",
              "id": "toolu_read_1",
              "name": "read",
              "input": {
                "path": "Package.swift"
              }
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
      return (response, Data(respJson.utf8))
    }
    defer { MockAnthropicURLProtocol.unregister(testId: testId) }

    let client = AnthropicClient(
      modelId: "claude-3-5-sonnet-20241022",
      baseUrl: "https://api.anthropic.com",
      apiKey: "sk-ant-test",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let resp = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "請檢查 Package.swift")],
      tools: [ViewFileTool()]
    )

    #expect(resp.content == "讓我先為您檢查專案結構。")
    let calls = try #require(resp.toolCalls)
    #expect(calls.count == 1)
    #expect(calls[0].name == "read")
    #expect(calls[0].id == "toolu_read_1")
  }
}
