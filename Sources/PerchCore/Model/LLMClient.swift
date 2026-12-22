import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

public protocol LLMClient: Sendable {
  var name: String { get }
  var contextWindow: Int { get }
  var latestUsage: TokenUsage? { get }
  var capabilities: ModelCapabilities { get }
  var endpointDescription: String { get }
  func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse
}

extension LLMClient {
  public var contextWindow: Int {
    128_000
  }

  public var latestUsage: TokenUsage? {
    nil
  }

  public var capabilities: ModelCapabilities {
    ModelCapabilities(supportsVision: false)
  }

  public var endpointDescription: String {
    name
  }
}

extension ContinuousClock.Duration {
  /// 將 `ContinuousClock.Duration` 轉換為毫秒整數。
  public var milliseconds: Int {
    Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
  }
}

/// 執行緒安全的 Token 用量暫存盒，供各 `LLMClient` 實作跨隔離域安全讀寫最新用量。
final class ThreadSafeUsageBox: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: TokenUsage?

  var usage: TokenUsage? {
    get { lock.withLock { storage } }
    set { lock.withLock { storage = newValue } }
  }
}

/// 各家 `LLMClient` 共用的系統提示詞組裝、JSON Schema 預設值與 HTTP 請求/追蹤輔助工具。
enum LLMRequestHelper {
  static let coreIdentityPrompt =
    "You are Perch, an expert AI coding assistant. You are operating strictly inside the user's workspace. Always use the provided tools (read, write, edit, bash) to explore and modify the workspace as instructed. Be concise and precise."

  static func buildSystemPrompt(from messages: [ChatMessage]) -> String {
    var sections: [String] = [coreIdentityPrompt]
    for msg in messages where msg.role == .system {
      let trimmed = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        sections.append(trimmed)
      }
    }
    return sections.joined(separator: "\n\n")
  }

  static func parametersSchema(for tool: any AgentTool) -> [String: Any] {
    tool.parametersSchema ?? [
      "type": "object",
      "properties": [:] as [String: Any],
    ]
  }

  static func performJSONRequest(
    _ baseRequest: URLRequest,
    body: [String: Any],
    modelId: String,
    baseUrl: String,
    session: URLSession,
    traceHandler: (@Sendable (String, String) -> Void)?
  ) async throws -> Data {
    var request = baseRequest
    let requestData = try JSONSerialization.data(
      withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
    request.httpBody = requestData

    let clock = ContinuousClock()
    let startTime = clock.now
    if let trace = traceHandler {
      let bodyString = String(data: requestData, encoding: .utf8) ?? ""
      trace("TRACE → MODEL: \(modelId)", bodyString)
    }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      let elapsedMs = (clock.now - startTime).milliseconds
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

    let elapsedMs = (clock.now - startTime).milliseconds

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

    return data
  }
}
