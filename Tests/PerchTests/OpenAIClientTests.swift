import Foundation
import PerchCore
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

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

    let calls = try #require(response.toolCalls)
    #expect(calls.count == 1)
    let call = calls[0]
    #expect(call.id == "call-12345")
    #expect(call.name == "view_file")
    #expect((call.arguments["path"] as? String) == "main.swift")
    #expect((call.arguments["start_line"] as? Int) == 10)
  }

  @Test("✅ 將核心身分與所有 .system 訊息合併為單一一段 role: system")
  func testMergesSystemMessagesIntoSingleBlock() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()
    let capturedBodyBox = NSLock()
    nonisolated(unsafe) var capturedMessages: [[String: Any]] = []

    MockOpenAIURLProtocol.register(testId: testId) { request in
      var bodyData = request.httpBody
      if bodyData == nil, let stream = request.httpBodyStream {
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
        bodyData = data
      }
      if let bodyData,
        let payload = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let msgs = payload["messages"] as? [[String: Any]]
      {
        capturedBodyBox.lock()
        capturedMessages = msgs
        capturedBodyBox.unlock()
      }

      let json = """
        {
          "id": "chatcmpl-sys-merge",
          "choices": [
            {
              "index": 0,
              "message": {
                "role": "assistant",
                "content": "OK"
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

    _ = try await client.generateResponse(
      messages: [
        ChatMessage(
          role: .system, content: "# Project Context (AGENTS.md)\n\n# Available Skills"),
        ChatMessage(role: .user, content: "Hello"),
      ],
      tools: []
    )

    let systemMessages = capturedMessages.filter { ($0["role"] as? String) == "system" }
    #expect(systemMessages.count == 1)
    #expect(capturedMessages.count == 2)
    #expect((capturedMessages.first?["role"] as? String) == "system")
    let combinedContent = (systemMessages.first?["content"] as? String) ?? ""
    #expect(combinedContent.contains("You are Perch, an expert AI coding assistant."))
    #expect(combinedContent.contains("# Project Context (AGENTS.md)"))
    #expect(combinedContent.contains("# Available Skills"))
  }

  @Test("✅ 支援 Vision 時將使用者訊息中的圖片附件序列化為 image_url 結構")
  func testSerializesVisionAttachmentsWhenSupported() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()
    let capturedBodyBox = NSLock()
    nonisolated(unsafe) var capturedMessages: [[String: Any]] = []

    MockOpenAIURLProtocol.register(testId: testId) { request in
      var bodyData = request.httpBody
      if bodyData == nil, let stream = request.httpBodyStream {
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
        bodyData = data
      }
      if let bodyData,
        let payload = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let msgs = payload["messages"] as? [[String: Any]]
      {
        capturedBodyBox.lock()
        capturedMessages = msgs
        capturedBodyBox.unlock()
      }

      let json = """
        {
          "id": "chatcmpl-vision",
          "choices": [
            {
              "index": 0,
              "message": {
                "role": "assistant",
                "content": "I see an image."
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
      session: mockSession,
      supportsVision: true
    )

    let attachment = Attachment(
      relativePath: "screenshot.png",
      absolutePath: "/tmp/screenshot.png",
      mimeType: "image/png",
      data: Data([0x89, 0x50, 0x4E, 0x47])
    )
    _ = try await client.generateResponse(
      messages: [
        ChatMessage(role: .user, content: "Describe this image", attachments: [attachment])
      ],
      tools: []
    )

    let userMessages = capturedMessages.filter { ($0["role"] as? String) == "user" }
    #expect(userMessages.count == 1)
    let contentArray = userMessages.first?["content"] as? [[String: Any]]
    #expect(contentArray?.count == 2)
    let imageBlock = contentArray?.first { ($0["type"] as? String) == "image_url" }
    let imageUrlDict = imageBlock?["image_url"] as? [String: Any]
    let urlString = imageUrlDict?["url"] as? String
    #expect(urlString == "data:image/png;base64,\(attachment.data.base64EncodedString())")
    let textBlock = contentArray?.first { ($0["type"] as? String) == "text" }
    #expect((textBlock?["text"] as? String) == "Describe this image")
  }

  @Test("✅ 正確同時解析 message.content 與 tool_calls 工具呼叫")
  func testSimultaneousContentAndToolCallsResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockOpenAIURLProtocol.register(testId: testId) { request in
      let respJson = """
        {
          "id": "chatcmpl-both-123",
          "object": "chat.completion",
          "created": 1677652288,
          "choices": [{
            "index": 0,
            "message": {
              "role": "assistant",
              "content": "正在為您查詢檔案內容...",
              "tool_calls": [
                {
                  "id": "call-both-1",
                  "type": "function",
                  "function": {
                    "name": "view_file",
                    "arguments": "{\\"path\\": \\"main.swift\\", \\"start_line\\": 1}"
                  }
                }
              ]
            },
            "finish_reason": "tool_calls"
          }]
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
    defer { MockOpenAIURLProtocol.unregister(testId: testId) }

    let client = OpenAIClient(
      modelId: "gpt-4o",
      baseUrl: "https://api.openai.com/v1",
      apiKey: "test-api-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let response = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Please read main.swift")],
      tools: [ViewFileTool()]
    )

    #expect(response.content == "正在為您查詢檔案內容...")
    let calls = try #require(response.toolCalls)
    #expect(calls.count == 1)
    #expect(calls[0].name == "view_file")
    #expect(calls[0].id == "call-both-1")
  }
}
