import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

public struct OpenAIClient: LLMClient {
  public let name: String
  public let modelId: String
  public let baseUrl: String
  public let apiKey: String
  public let customHeaders: [String: String]
  public let session: URLSession
  public let contextWindow: Int
  public let timeoutInterval: TimeInterval
  public var traceHandler: (@Sendable (String, String) -> Void)?
  private let usageBox = ThreadSafeUsageBox()

  public var latestUsage: TokenUsage? {
    usageBox.usage
  }

  /// 模型是否支援視覺（可處理圖片附件）
  public let supportsVision: Bool

  public var capabilities: ModelCapabilities {
    ModelCapabilities(supportsVision: supportsVision)
  }

  public var endpointDescription: String {
    baseUrl
  }

  public init(
    name: String? = nil,
    modelId: String,
    baseUrl: String,
    apiKey: String,
    customHeaders: [String: String] = [:],
    session: URLSession = .shared,
    contextWindow: Int = 128_000,
    timeoutInterval: TimeInterval = 60.0,
    traceHandler: (@Sendable (String, String) -> Void)? = nil,
    supportsVision: Bool = false
  ) {
    self.name = name ?? modelId
    self.modelId = modelId
    self.baseUrl = baseUrl.hasSuffix("/") ? String(baseUrl.dropLast()) : baseUrl
    self.apiKey = apiKey
    self.customHeaders = customHeaders
    self.session = session
    self.contextWindow = contextWindow
    self.timeoutInterval = timeoutInterval
    self.traceHandler = traceHandler
    self.supportsVision = supportsVision
  }

  public func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    guard let endpoint = URL(string: "\(baseUrl)/chat/completions") else {
      throw PerchAPIError.invalidResponse("Invalid base URL: '\(baseUrl)'")
    }

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = timeoutInterval
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !apiKey.isEmpty {
      request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    }
    for (k, v) in customHeaders {
      request.setValue(v, forHTTPHeaderField: k)
    }

    var serializedMessages: [[String: Any]] = [
      [
        "role": "system",
        "content": LLMRequestHelper.buildSystemPrompt(from: messages),
      ]
    ]

    for msg in messages {
      switch msg.role {
      case .system:
        continue
      case .user:
        if supportsVision && !msg.attachments.isEmpty {
          var contentBlocks: [[String: Any]] = []
          for att in msg.attachments where att.isImage {
            contentBlocks.append([
              "type": "image_url",
              "image_url": [
                "url": "data:\(att.mimeType);base64,\(att.data.base64EncodedString())"
              ],
            ])
          }
          if !msg.content.isEmpty {
            contentBlocks.append([
              "type": "text",
              "text": msg.content,
            ])
          }
          serializedMessages.append([
            "role": "user",
            "content": contentBlocks,
          ])
        } else {
          serializedMessages.append([
            "role": "user",
            "content": msg.content,
          ])
        }
      case .assistant:
        if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
          var callsPayload: [[String: Any]] = []
          for call in toolCalls {
            let argsData =
              (try? JSONSerialization.data(withJSONObject: call.arguments)) ?? Data("{}".utf8)
            let argsStr = String(data: argsData, encoding: .utf8) ?? "{}"
            callsPayload.append([
              "id": call.id,
              "type": "function",
              "function": [
                "name": call.name,
                "arguments": argsStr,
              ],
            ])
          }
          var entry: [String: Any] = [
            "role": "assistant",
            "tool_calls": callsPayload,
          ]
          if !msg.content.isEmpty {
            entry["content"] = msg.content
          }
          serializedMessages.append(entry)
        } else {
          serializedMessages.append([
            "role": "assistant",
            "content": msg.content,
          ])
        }
      case .tool:
        serializedMessages.append([
          "role": "tool",
          "tool_call_id": msg.toolCallId ?? "",
          "content": msg.content,
        ])
      }
    }

    let toolsPayload: [[String: Any]] = tools.map { tool in
      [
        "type": "function",
        "function": [
          "name": tool.name,
          "description": tool.description,
          "parameters": LLMRequestHelper.parametersSchema(for: tool),
        ] as [String: Any],
      ]
    }

    var body: [String: Any] = [
      "model": modelId,
      "messages": serializedMessages,
    ]
    if !toolsPayload.isEmpty {
      body["tools"] = toolsPayload
    }

    let data = try await LLMRequestHelper.performJSONRequest(
      request,
      body: body,
      modelId: modelId,
      baseUrl: baseUrl,
      session: session,
      traceHandler: traceHandler
    )

    guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let choices = json["choices"] as? [[String: Any]],
      let firstChoice = choices.first,
      let message = firstChoice["message"] as? [String: Any]
    else {
      throw PerchAPIError.invalidResponse("Missing choices or message in response JSON")
    }

    if let usageDict = json["usage"] as? [String: Any] {
      let prompt = (usageDict["prompt_tokens"] as? Int) ?? 0
      let completion = (usageDict["completion_tokens"] as? Int) ?? 0
      let total = (usageDict["total_tokens"] as? Int) ?? (prompt + completion)
      var cached = 0
      if let details = usageDict["prompt_tokens_details"] as? [String: Any],
        let c = details["cached_tokens"] as? Int
      {
        cached = c
      }
      let tokenUsage = TokenUsage(
        promptTokens: prompt,
        completionTokens: completion,
        totalTokens: total,
        cachedTokens: cached
      )
      usageBox.usage = tokenUsage
    }

    var parsedCalls: [ToolCall] = []
    if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
      for call in toolCalls {
        guard let id = call["id"] as? String,
          let function = call["function"] as? [String: Any],
          let name = function["name"] as? String
        else {
          continue
        }
        let argsStr = (function["arguments"] as? String) ?? "{}"
        let argsObj =
          (try? JSONSerialization.jsonObject(with: Data(argsStr.utf8))) as? [String: Any] ?? [:]
        parsedCalls.append(ToolCall(id: id, name: name, arguments: argsObj))
      }
    }

    let content = message["content"] as? String
    return ModelResponse(
      content: content,
      toolCalls: parsedCalls.isEmpty ? nil : parsedCalls
    )
  }
}

public enum PerchAPIError: Error, LocalizedError, Sendable {
  case httpError(statusCode: Int, body: String)
  case invalidResponse(String)
  case requestTimeout(url: String, attempts: Int)
  case networkUnavailable(String)

  public var errorDescription: String? {
    switch self {
    case .httpError(let code, let body):
      return "API returned HTTP \(code): \(body)"
    case .invalidResponse(let msg):
      return "Invalid API response: \(msg)"
    case .requestTimeout(let url, let attempts):
      return "Request timed out after \(attempts) attempts (\(url))"
    case .networkUnavailable(let msg):
      return "Network unavailable: \(msg)"
    }
  }
}
