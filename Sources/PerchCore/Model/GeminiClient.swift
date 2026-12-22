import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

public struct GeminiClient: LLMClient {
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
    baseUrl: String = "https://generativelanguage.googleapis.com",
    apiKey: String,
    customHeaders: [String: String] = [:],
    session: URLSession = .shared,
    contextWindow: Int = 1_048_576,
    timeoutInterval: TimeInterval = 120.0,
    traceHandler: (@Sendable (String, String) -> Void)? = nil,
    supportsVision: Bool = false
  ) {
    self.name = name ?? modelId
    self.modelId = modelId
    let trimmedBase = baseUrl.hasSuffix("/") ? String(baseUrl.dropLast()) : baseUrl
    self.baseUrl =
      trimmedBase.isEmpty ? "https://generativelanguage.googleapis.com" : trimmedBase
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
    let cleanModel = modelId.hasPrefix("models/") ? String(modelId.dropFirst(7)) : modelId

    var urlString: String
    if baseUrl.contains(":generateContent") {
      urlString = baseUrl
    } else if baseUrl.contains("/models/") {
      urlString = "\(baseUrl):generateContent"
    } else if baseUrl.hasSuffix("/v1beta") || baseUrl.hasSuffix("/v1") {
      urlString = "\(baseUrl)/models/\(cleanModel):generateContent"
    } else {
      urlString = "\(baseUrl)/v1beta/models/\(cleanModel):generateContent"
    }

    if !apiKey.isEmpty && !urlString.contains("key=") {
      let separator = urlString.contains("?") ? "&" : "?"
      urlString += "\(separator)key=\(apiKey)"
    }

    guard let endpoint = URL(string: urlString) else {
      throw PerchAPIError.invalidResponse("Invalid base URL: '\(baseUrl)'")
    }

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = timeoutInterval
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !apiKey.isEmpty {
      request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
    }
    for (k, v) in customHeaders {
      request.setValue(v, forHTTPHeaderField: k)
    }

    let systemPrompt = LLMRequestHelper.buildSystemPrompt(from: messages)

    // 建立 toolCallId 到 toolName 的映射以供 tool 回應使用
    var toolCallIdToName: [String: String] = [:]
    for msg in messages {
      if let calls = msg.toolCalls {
        for call in calls {
          toolCallIdToName[call.id] = call.name
        }
      }
    }

    var serializedContents: [[String: Any]] = []

    for msg in messages {
      switch msg.role {
      case .system:
        continue

      case .user:
        var parts: [[String: Any]] = []
        if supportsVision && !msg.attachments.isEmpty {
          for att in msg.attachments where att.isImage {
            parts.append([
              "inlineData": [
                "mimeType": att.mimeType,
                "data": att.data.base64EncodedString(),
              ]
            ])
          }
        }
        if !msg.content.isEmpty {
          parts.append(["text": msg.content])
        }
        Self.appendOrMergeParts(parts, role: "user", to: &serializedContents)

      case .assistant:
        var parts: [[String: Any]] = []
        if !msg.content.isEmpty {
          parts.append(["text": msg.content])
        }
        if let toolCalls = msg.toolCalls {
          for call in toolCalls {
            parts.append([
              "functionCall": [
                "name": call.name,
                "args": call.arguments,
              ]
            ])
          }
        }
        Self.appendOrMergeParts(parts, role: "model", to: &serializedContents)

      case .tool:
        let fnName =
          msg.toolCallId.flatMap { toolCallIdToName[$0] } ?? msg.toolCallId ?? "tool"
        let part: [String: Any] = [
          "functionResponse": [
            "name": fnName,
            "response": [
              "name": fnName,
              "content": msg.content,
            ],
          ]
        ]
        Self.appendOrMergeParts([part], role: "user", to: &serializedContents)
      }
    }

    let decls: [[String: Any]] = tools.map { tool in
      [
        "name": tool.name,
        "description": tool.description,
        "parameters": LLMRequestHelper.parametersSchema(for: tool),
      ]
    }

    var body: [String: Any] = [
      "contents": serializedContents
    ]
    if !systemPrompt.isEmpty {
      body["systemInstruction"] = [
        "parts": [
          ["text": systemPrompt]
        ]
      ]
    }
    if !decls.isEmpty {
      body["tools"] = [
        ["functionDeclarations": decls]
      ]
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

    if let usageMeta = json["usageMetadata"] as? [String: Any] {
      let prompt = (usageMeta["promptTokenCount"] as? Int) ?? 0
      let completion = (usageMeta["candidatesTokenCount"] as? Int) ?? 0
      let total = (usageMeta["totalTokenCount"] as? Int) ?? (prompt + completion)
      let cached = (usageMeta["cachedContentTokenCount"] as? Int) ?? 0
      let tokenUsage = TokenUsage(
        promptTokens: prompt,
        completionTokens: completion,
        totalTokens: total,
        cachedTokens: cached
      )
      usageBox.usage = tokenUsage
    }

    guard let candidates = json["candidates"] as? [[String: Any]],
      let firstCandidate = candidates.first,
      let content = firstCandidate["content"] as? [String: Any],
      let parts = content["parts"] as? [[String: Any]]
    else {
      throw PerchAPIError.invalidResponse("Missing candidates or parts in Gemini response JSON")
    }

    var toolCalls: [ToolCall] = []
    var textPieces: [String] = []

    for (idx, part) in parts.enumerated() {
      if let fc = part["functionCall"] as? [String: Any],
        let name = fc["name"] as? String
      {
        let args = (fc["args"] as? [String: Any]) ?? [:]
        let id = (fc["id"] as? String) ?? "gemini_\(name)_\(idx)"
        toolCalls.append(ToolCall(id: id, name: name, arguments: args))
      } else if let text = part["text"] as? String {
        textPieces.append(text)
      }
    }

    let textContent = textPieces.isEmpty ? nil : textPieces.joined()
    return ModelResponse(
      content: textContent,
      toolCalls: toolCalls.isEmpty ? nil : toolCalls
    )
  }

  /// 將零件追加或合併至相同角色的訊息中，確保符合 Gemini 嚴格要求角色 (user / model) 交替出現之規範。
  private static func appendOrMergeParts(
    _ newParts: [[String: Any]],
    role: String,
    to contents: inout [[String: Any]]
  ) {
    guard !newParts.isEmpty else { return }

    if var last = contents.last, (last["role"] as? String) == role {
      var existingParts = (last["parts"] as? [[String: Any]]) ?? []
      existingParts.append(contentsOf: newParts)
      last["parts"] = existingParts
      contents[contents.count - 1] = last
    } else {
      contents.append([
        "role": role,
        "parts": newParts,
      ])
    }
  }
}
