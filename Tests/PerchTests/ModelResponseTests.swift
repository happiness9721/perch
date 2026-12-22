import PerchCore
import Testing

@Suite("ModelResponse tests")
struct ModelResponseTests {
  @Test("message stores text and has no tool calls")
  func messageFactory() {
    let response = ModelResponse.message("hello")
    #expect(response.content == "hello")
    #expect(response.toolCalls == nil)
  }

  @Test("toolCalls factory stores calls")
  func toolCallsFactory() {
    let call = ToolCall(id: "call-1", name: "read", arguments: ["path": "README.md"])
    let response = ModelResponse.toolCalls([call])
    #expect(response.content == nil)
    #expect(response.toolCalls == [call])
  }

  @Test("toolCalls factory preserves optional content")
  func toolCallsWithContent() {
    let response = ModelResponse.toolCalls([], content: "checking")
    #expect(response.content == "checking")
    #expect(response.toolCalls?.isEmpty == true)
  }

  @Test("responses with same content and calls are equal")
  func equalResponses() {
    let call = ToolCall(id: "call-1", name: "read", arguments: ["path": "a"])
    #expect(ModelResponse.toolCalls([call], content: "x") == ModelResponse.toolCalls([call], content: "x"))
  }

  @Test("responses differing by content or calls are unequal")
  func unequalResponses() {
    let call = ToolCall(id: "call-1", name: "read", arguments: [:])
    #expect(ModelResponse.message("a") != ModelResponse.message("b"))
    #expect(ModelResponse.toolCalls([call]) != ModelResponse.toolCalls([]))
  }
}
