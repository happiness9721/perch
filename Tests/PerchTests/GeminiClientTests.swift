import Foundation
import PerchCore
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

final class MockGeminiURLProtocol: URLProtocol, @unchecked Sendable {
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

@Suite("Google Gemini API 格式整合與通訊測試 (GeminiClient)")
struct GeminiClientTests {

  private func createMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockGeminiURLProtocol.self]
    return URLSession(configuration: config)
  }

  @Test("✅ 正確解析 Gemini GenerateContent 文字回覆")
  func testTextResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockGeminiURLProtocol.register(testId: testId) { request in
      #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "AIza-test-key")
      #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
      #expect(request.url?.path.contains("/models/gemini-2.0-flash:generateContent") == true)

      let json = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "text": "Hello from Gemini!"
                  }
                ],
                "role": "model"
              },
              "finishReason": "STOP"
            }
          ],
          "usageMetadata": {
            "promptTokenCount": 15,
            "candidatesTokenCount": 8,
            "totalTokenCount": 23,
            "cachedContentTokenCount": 4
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
    defer { MockGeminiURLProtocol.unregister(testId: testId) }

    let client = GeminiClient(
      modelId: "gemini-2.0-flash",
      baseUrl: "https://generativelanguage.googleapis.com",
      apiKey: "AIza-test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let messages = [ChatMessage(role: .user, content: "Hello!")]
    let resp = try await client.generateResponse(messages: messages, tools: [])

    #expect(resp.content == "Hello from Gemini!")
    #expect(resp.toolCalls == nil)

    #expect(client.latestUsage?.promptTokens == 15)
    #expect(client.latestUsage?.completionTokens == 8)
    #expect(client.latestUsage?.cachedTokens == 4)
    #expect(client.latestUsage?.totalTokens == 23)
  }

  @Test("✅ 正確序列化 tools 為 functionDeclarations 並解析 functionCall")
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
        .success("ok")
      }
    }

    MockGeminiURLProtocol.register(testId: testId) { request in
      guard let bodyData = request.extractBodyData(),
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
      else {
        Issue.record("Missing request body")
        throw URLError(.badServerResponse)
      }

      // 檢查 tools 格式 (Gemini 使用 functionDeclarations)
      let tools = json["tools"] as? [[String: Any]]
      let decls = tools?[0]["functionDeclarations"] as? [[String: Any]]
      #expect(decls?.count == 1)
      #expect(decls?[0]["name"] as? String == "read")

      let respJson = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "functionCall": {
                      "name": "read",
                      "args": {
                        "path": "Package.swift"
                      }
                    }
                  }
                ],
                "role": "model"
              },
              "finishReason": "STOP"
            }
          ],
          "usageMetadata": {
            "promptTokenCount": 40,
            "candidatesTokenCount": 12,
            "totalTokenCount": 52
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
    defer { MockGeminiURLProtocol.unregister(testId: testId) }

    let client = GeminiClient(
      modelId: "gemini-1.5-pro",
      baseUrl: "https://generativelanguage.googleapis.com",
      apiKey: "AIza-test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let resp = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "Read Package.swift")],
      tools: [DummyTool()]
    )

    let calls = try #require(resp.toolCalls)
    #expect(calls.count == 1)
    #expect(calls[0].name == "read")
    #expect(calls[0].arguments["path"] as? String == "Package.swift")
  }

  @Test("✅ 正確將 Tool 執行結果格式化為 functionResponse 且角色交替合規")
  func testFunctionResponseSerialization() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockGeminiURLProtocol.register(testId: testId) { request in
      guard let bodyData = request.extractBodyData(),
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let contents = json["contents"] as? [[String: Any]]
      else {
        throw URLError(.badServerResponse)
      }

      // 檢查 contents 結構：user -> model -> user (functionResponse)
      #expect(contents.count == 3)
      #expect(contents[0]["role"] as? String == "user")
      #expect(contents[1]["role"] as? String == "model")
      #expect(contents[2]["role"] as? String == "user")

      if let parts = contents[2]["parts"] as? [[String: Any]],
        let fr = parts.first?["functionResponse"] as? [String: Any]
      {
        #expect(fr["name"] as? String == "read")
        let responseObj = fr["response"] as? [String: Any]
        #expect(responseObj?["content"] as? String == "file content")
      } else {
        Issue.record("Expected functionResponse in contents parts")
      }

      let respJson = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "text": "File read successfully."
                  }
                ],
                "role": "model"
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
    defer { MockGeminiURLProtocol.unregister(testId: testId) }

    let client = GeminiClient(
      modelId: "gemini-2.0-flash",
      baseUrl: "https://generativelanguage.googleapis.com",
      apiKey: "AIza-test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let messages: [ChatMessage] = [
      ChatMessage(role: .user, content: "Read test.txt"),
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [
          ToolCall(id: "call_read_1", name: "read", arguments: ["path": "test.txt"])
        ]
      ),
      ChatMessage(role: .tool, content: "file content", toolCallId: "call_read_1"),
    ]

    let resp = try await client.generateResponse(messages: messages, tools: [])
    #expect(resp.content == "File read successfully.")
  }

  @Test("✅ 支援視覺圖片附件 (inlineData part)")
  func testVisionAttachment() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockGeminiURLProtocol.register(testId: testId) { request in
      guard let bodyData = request.extractBodyData(),
        let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
        let contents = json["contents"] as? [[String: Any]],
        let parts = contents.first?["parts"] as? [[String: Any]]
      else {
        throw URLError(.badServerResponse)
      }

      let hasInlineData = parts.contains { $0["inlineData"] != nil }
      let hasText = parts.contains { $0["text"] != nil }
      #expect(hasInlineData)
      #expect(hasText)

      let respJson = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "text": "The image shows a diagram."
                  }
                ],
                "role": "model"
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
    defer { MockGeminiURLProtocol.unregister(testId: testId) }

    let client = GeminiClient(
      modelId: "gemini-2.0-flash",
      baseUrl: "https://generativelanguage.googleapis.com",
      apiKey: "AIza-test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession,
      supportsVision: true
    )

    let att = Attachment(
      relativePath: "diagram.png",
      absolutePath: "/tmp/diagram.png",
      mimeType: "image/png",
      data: Data([0x89, 0x50, 0x4E, 0x47])
    )
    let messages = [ChatMessage(role: .user, content: "Analyze diagram", attachments: [att])]
    let resp = try await client.generateResponse(messages: messages, tools: [])
    #expect(resp.content == "The image shows a diagram.")
  }

  @Test("✅ HTTP 錯誤狀態碼時拋出 PerchAPIError.httpError")
  func testHttpError() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockGeminiURLProtocol.register(testId: testId) { request in
      let errJson = """
        {
          "error": {
            "code": 403,
            "message": "The caller does not have permission",
            "status": "PERMISSION_DENIED"
          }
        }
        """
      let response = HTTPURLResponse(
        url: request.url!,
        statusCode: 403,
        httpVersion: nil,
        headerFields: nil
      )!
      return (response, Data(errJson.utf8))
    }
    defer { MockGeminiURLProtocol.unregister(testId: testId) }

    let client = GeminiClient(
      modelId: "gemini-2.0-flash",
      baseUrl: "https://generativelanguage.googleapis.com",
      apiKey: "invalid-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    do {
      _ = try await client.generateResponse(
        messages: [ChatMessage(role: .user, content: "Hi")], tools: [])
      Issue.record("Expected httpError")
    } catch let PerchAPIError.httpError(status, body) {
      #expect(status == 403)
      #expect(body.contains("PERMISSION_DENIED"))
    }
  }

  @Test("✅ 正確同時解析 text 零件與 functionCall 工具呼叫零件")
  func testSimultaneousTextAndFunctionCallResponse() async throws {
    let testId = UUID().uuidString
    let mockSession = createMockSession()

    MockGeminiURLProtocol.register(testId: testId) { request in
      let respJson = """
        {
          "candidates": [
            {
              "content": {
                "parts": [
                  {
                    "text": "即將讀取檔案設定。"
                  },
                  {
                    "functionCall": {
                      "name": "read",
                      "args": {
                        "path": "Package.swift"
                      }
                    }
                  }
                ],
                "role": "model"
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
    defer { MockGeminiURLProtocol.unregister(testId: testId) }

    let client = GeminiClient(
      modelId: "gemini-2.0-flash",
      baseUrl: "https://generativelanguage.googleapis.com",
      apiKey: "AIza-test-key",
      customHeaders: ["X-Test-Id": testId],
      session: mockSession
    )

    let resp = try await client.generateResponse(
      messages: [ChatMessage(role: .user, content: "請檢查 Package.swift")],
      tools: [ViewFileTool()]
    )

    #expect(resp.content == "即將讀取檔案設定。")
    let calls = try #require(resp.toolCalls)
    #expect(calls.count == 1)
    #expect(calls[0].name == "read")
    #expect(calls[0].arguments["path"] as? String == "Package.swift")
  }
}
