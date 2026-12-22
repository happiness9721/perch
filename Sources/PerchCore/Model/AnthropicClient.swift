import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

public struct AnthropicClient: LLMClient {
  public let name: String
  public let modelId: String
  public let baseUrl: String
  public let apiKey: String
  public let customHeaders: [String: String]
  public let session: URLSession
  public let contextWindow: Int
  public let maxTokens: Int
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
    baseUrl: String = "https://api.anthropic.com",
    apiKey: String,
    customHeaders: [String: String] = [:],
    session: URLSession = .shared,
    contextWindow: Int = 200_000,
    maxTokens: Int = 4096,
    timeoutInterval: TimeInterval = 60.0,
    traceHandler: (@Sendable (String, String) -> Void)? = nil,
    supportsVision: Bool = false
  ) {
    self.name = name ?? modelId
    self.modelId = modelId
    let trimmedBase = baseUrl.hasSuffix("/") ? String(baseUrl.dropLast()) : baseUrl
    self.baseUrl = trimmedBase.isEmpty ? "https://api.anthropic.com" : trimmedBase
    self.apiKey = apiKey
    self.customHeaders = customHeaders
    self.session = session
    self.contextWindow = contextWindow
    self.maxTokens = maxTokens
    self.timeoutInterval = timeoutInterval
    self.traceHandler = traceHandler
    self.supportsVision = supportsVision
  }

  public func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    let urlString: String
    if baseUrl.hasSuffix("/messages") {
      urlString = baseUrl
    } else if baseUrl.hasSuffix("/v1") {
      urlString = "\(baseUrl)/messages"
    } else {
      urlString = "\(baseUrl)/v1/messages"
    }

    guard let endpoint = URL(string: urlString) else {
      throw PerchAPIError.invalidResponse("Invalid base URL: '\(baseUrl)'")
    }

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = timeoutInterval
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    if !apiKey.isEmpty {
      request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    }
    for (k, v) in customHeaders {
      request.setValue(v, forHTTPHeaderField: k)
    }

    let systemPrompt = LLMRequestHelper.buildSystemPrompt(from: messages)

    var serializedMessages: [[String: Any]] = []

    for msg in messages {
      switch msg.role {
      case .system:
        continue

      case .user:
        var contentBlocks: [[String: Any]] = []
        if supportsVision && !msg.attachments.isEmpty {
          for att in msg.attachments where att.isImage {
            contentBlocks.append([
              "type": "image",
              "source": [
                "type": "base64",
                "media_type": att.mimeType,
                "data": att.data.base64EncodedString(),
              ],
            ])
          }
        }
        if !msg.content.isEmpty {
          contentBlocks.append([
            "type": "text",
            "text": msg.content,
          ])
        }

        let contentPayload: Any =
          (supportsVision && !msg.attachments.isEmpty) ? contentBlocks : msg.content
        Self.appendOrMergeUserContent(contentPayload, to: &serializedMessages)

      case .assistant:
        if let toolCalls = msg.toolCalls, !toolCalls.isEmpty {
          var contentBlocks: [[String: Any]] = []
          if !msg.content.isEmpty {
            contentBlocks.append([
              "type": "text",
              "text": msg.content,
            ])
          }
          for call in toolCalls {
            contentBlocks.append([
              "type": "tool_use",
              "id": call.id,
              "name": call.name,
              "input": call.arguments,
            ])
          }
          serializedMessages.append([
            "role": "assistant",
            "content": contentBlocks,
          ])
        } else {
          serializedMessages.append([
            "role": "assistant",
            "content": msg.content,
          ])
        }

      case .tool:
        let toolResultBlock: [String: Any] = [
          "type": "tool_result",
          "tool_use_id": msg.toolCallId ?? "",
          "content": msg.content,
        ]
        Self.appendOrMergeUserContent([toolResultBlock], to: &serializedMessages)
      }
    }

    let toolsPayload: [[String: Any]] = tools.map { tool in
      [
        "name": tool.name,
        "description": tool.description,
        "input_schema": LLMRequestHelper.parametersSchema(for: tool),
      ]
    }

    var body: [String: Any] = [
      "model": modelId,
      "max_tokens": maxTokens,
      "messages": serializedMessages,
    ]
    if !systemPrompt.isEmpty {
      body["system"] = systemPrompt
    }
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

    guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw PerchAPIError.invalidResponse("Missing JSON root in response")
    }

    if let usageDict = json["usage"] as? [String: Any] {
      let prompt = (usageDict["input_tokens"] as? Int) ?? 0
      let completion = (usageDict["output_tokens"] as? Int) ?? 0
      let total = prompt + completion
      let cached = (usageDict["cache_read_input_tokens"] as? Int) ?? 0
      let tokenUsage = TokenUsage(
        promptTokens: prompt,
        completionTokens: completion,
        totalTokens: total,
        cachedTokens: cached
      )
      usageBox.usage = tokenUsage
    }

    guard let contentBlocks = json["content"] as? [[String: Any]] else {
      throw PerchAPIError.invalidResponse("Missing content array in Anthropic response JSON")
    }

    var toolCalls: [ToolCall] = []
    var textPieces: [String] = []

    for block in contentBlocks {
      let type = (block["type"] as? String) ?? ""
      if type == "tool_use" {
        guard let id = block["id"] as? String,
          let name = block["name"] as? String
        else {
          continue
        }
        let input = (block["input"] as? [String: Any]) ?? [:]
        toolCalls.append(ToolCall(id: id, name: name, arguments: input))
      } else if type == "text" {
        if let text = block["text"] as? String {
          textPieces.append(text)
        }
      }
    }

    let textContent = textPieces.isEmpty ? nil : textPieces.joined()
    return ModelResponse(
      content: textContent,
      toolCalls: toolCalls.isEmpty ? nil : toolCalls
    )
  }

  /// 將使用者訊息或工具結果加入序列化訊息列表，若前一條亦為 user 訊息則將內容合併，
  /// 以確保符合 Anthropic 嚴格要求角色（user / assistant）必須交替出現之規範。
  private static func appendOrMergeUserContent(
    _ newContent: Any,
    to messages: inout [[String: Any]]
  ) {
    if var last = messages.last, (last["role"] as? String) == "user" {
      var mergedBlocks: [[String: Any]] = []

      if let existingBlocks = last["content"] as? [[String: Any]] {
        mergedBlocks = existingBlocks
      } else if let existingStr = last["content"] as? String {
        mergedBlocks = [["type": "text", "text": existingStr]]
      }

      if let incomingBlocks = newContent as? [[String: Any]] {
        mergedBlocks.append(contentsOf: incomingBlocks)
      } else if let incomingStr = newContent as? String {
        mergedBlocks.append(["type": "text", "text": incomingStr])
      }

      last["content"] = mergedBlocks
      messages[messages.count - 1] = last
    } else {
      messages.append([
        "role": "user",
        "content": newContent,
      ])
    }
  }
}
