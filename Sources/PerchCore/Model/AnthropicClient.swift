import Foundation

private final class UsageBox: @unchecked Sendable {
  var usage: TokenUsage?
}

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
  private let usageBox = UsageBox()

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

    var systemSections: [String] = [
      "You are Perch, an expert AI coding assistant. You are operating strictly inside the user's workspace. Always use the provided tools (read, write, edit, bash) to explore and modify the workspace as instructed. Be concise and precise."
    ]
    for msg in messages where msg.role == .system {
      let trimmed = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        systemSections.append(trimmed)
      }
    }
    let systemPrompt = systemSections.joined(separator: "\n\n")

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

    var toolsPayload: [[String: Any]] = []
    for tool in tools {
      var toolDict: [String: Any] = [
        "name": tool.name,
        "description": tool.description,
      ]
      if let schema = tool.parametersSchema {
        toolDict["input_schema"] = schema
      } else {
        toolDict["input_schema"] = [
          "type": "object",
          "properties": [:] as [String: Any],
        ]
      }
      toolsPayload.append(toolDict)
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

    let requestData = try JSONSerialization.data(
      withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
    request.httpBody = requestData

    let startTime = ContinuousClock().now
    if let trace = traceHandler {
      let bodyString = String(data: requestData, encoding: .utf8) ?? ""
      trace("TRACE → MODEL: \(modelId)", bodyString)
    }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      let elapsed = ContinuousClock().now - startTime
      let elapsedMs = Int(
        elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
      if let trace = traceHandler {
        trace(
          "TRACE ✖ ERROR: \(modelId) [duration: \(elapsedMs)ms]",
          "\((error as NSError).localizedDescription)")
      }
      if error.isTimeout {
        throw PerchAPIError.requestTimeout(url: baseUrl, attempts: 1)
      }
      throw error
    }

    let elapsed = ContinuousClock().now - startTime
    let elapsedMs = Int(
      elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)

    guard let httpResponse = response as? HTTPURLResponse else {
      throw PerchAPIError.invalidResponse("Not an HTTP response")
    }

    if let trace = traceHandler {
      let prettyData =
        (try? JSONSerialization.jsonObject(with: data)).flatMap {
          try? JSONSerialization.data(withJSONObject: $0, options: [.prettyPrinted, .sortedKeys])
        } ?? data
      let responseString = String(data: prettyData, encoding: .utf8) ?? ""
      trace(
        "TRACE ← MODEL: \(modelId) [HTTP \(httpResponse.statusCode), duration: \(elapsedMs)ms]",
        responseString)
    }

    guard (200...299).contains(httpResponse.statusCode) else {
      let errorBody = String(data: data, encoding: .utf8) ?? ""
      throw PerchAPIError.httpError(statusCode: httpResponse.statusCode, body: errorBody)
    }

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

    if !toolCalls.isEmpty {
      return .toolCalls(toolCalls)
    }

    return .message(textPieces.joined())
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
