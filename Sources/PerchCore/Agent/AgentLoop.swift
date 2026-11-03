import Foundation

public enum AgentEvent: Sendable {
  case toolCallStarted(toolName: String, summary: String)
  case toolCallFinished(toolName: String, success: Bool, output: String, durationMs: Int)
  case assistantMessage(String)

  public var description: String {
    switch self {
    case .toolCallStarted(let name, let summary):
      return "ToolStarted(\(name), \(summary))"
    case .toolCallFinished(let name, let success, _, let ms):
      return "ToolFinished(\(name), success: \(success), \(ms)ms)"
    case .assistantMessage(let msg):
      return "AssistantMessage(\(msg))"
    }
  }
}

public actor AgentLoop {
  public let context: ToolContext
  public let registry: ToolRegistry
  public let client: any LLMClient
  public private(set) var messages: [ChatMessage] = []

  public init(context: ToolContext, registry: ToolRegistry, client: any LLMClient) {
    self.context = context
    self.registry = registry
    self.client = client
  }

  public func runTurn(
    prompt: String,
    onEvent: @Sendable (AgentEvent) -> Void
  ) async throws -> String {
    messages.append(ChatMessage(role: .user, content: prompt))

    let maxSteps = 10
    var step = 0
    let clock = ContinuousClock()

    while step < maxSteps {
      step += 1
      let response = try await client.generateResponse(messages: messages, tools: registry.tools)

      switch response {
      case .message(let text):
        messages.append(ChatMessage(role: .assistant, content: text))
        onEvent(.assistantMessage(text))
        return text

      case .toolCalls(let calls):
        messages.append(ChatMessage(role: .assistant, content: "", toolCalls: calls))

        for call in calls {
          let summary = call.arguments.values.map { "\($0)" }.joined(separator: " ")
          onEvent(.toolCallStarted(toolName: call.name, summary: summary))

          let start = clock.now
          let result: ToolResult
          do {
            result = try await registry.execute(
              toolName: call.name,
              arguments: call.arguments,
              context: context
            )
          } catch {
            result = .failure("\(error)")
          }

          let elapsed = clock.now - start
          let ms = Int(
            elapsed.components.seconds * 1000
              + elapsed.components.attoseconds / 1_000_000_000_000_000)

          onEvent(
            .toolCallFinished(
              toolName: call.name,
              success: result.success,
              output: result.output,
              durationMs: ms
            ))

          messages.append(
            ChatMessage(
              role: .tool,
              content: result.output,
              toolCallId: call.id
            ))
        }
      }
    }

    return "Max turn steps exceeded."
  }
}
