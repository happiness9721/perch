import Foundation

private final class UsageBox: @unchecked Sendable {
  var usage: TokenUsage?
}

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

    var systemSections: [String] = [
      "You are Perch, an expert AI coding assistant. You are operating strictly inside the user's workspace. Always use the provided tools (read, write, edit, bash) to explore and modify the workspace as instructed. Be concise and precise."
    ]
    for msg in messages where msg.role == .system {
      let trimmed = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        systemSections.append(trimmed)
      }
    }

    var serializedMessages: [[String: Any]] = [
      [
        "role": "system",
        "content": systemSections.joined(separator: "\n\n"),
      ]
    ]

    for msg in messages {
      switch msg.role {
      case .system:
        continue
      case .user:
        serializedMessages.append([
          "role": "user",
          "content": msg.content,
        ])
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

    var toolsPayload: [[String: Any]] = []
    for tool in tools {
      var functionDict: [String: Any] = [
        "name": tool.name,
        "description": tool.description,
      ]
      if let schema = tool.parametersSchema {
        functionDict["parameters"] = schema
      } else {
        functionDict["parameters"] = [
          "type": "object",
          "properties": [:] as [String: Any],
        ]
      }
      toolsPayload.append([
        "type": "function",
        "function": functionDict,
      ])
    }

    var body: [String: Any] = [
      "model": modelId,
      "messages": serializedMessages,
    ]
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

    if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
      var parsedCalls: [ToolCall] = []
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
      if !parsedCalls.isEmpty {
        return .toolCalls(parsedCalls)
      }
    }

    let content = (message["content"] as? String) ?? ""
    return .message(content)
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
