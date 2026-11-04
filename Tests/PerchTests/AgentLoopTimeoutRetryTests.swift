import Foundation
import PerchCore
import Testing

private final class MockTimeoutClient: LLMClient, @unchecked Sendable {
  let name = "mock-timeout"
  let contextWindow = 32_768
  let latestUsage: TokenUsage? = nil

  private let lock = NSLock()
  private var remainingTimeouts: Int
  private let successResponse: ModelResponse

  init(failWithTimeoutTimes: Int, successResponse: ModelResponse = .message("Success!")) {
    self.remainingTimeouts = failWithTimeoutTimes
    self.successResponse = successResponse
  }

  func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    let shouldFail = lock.withLock {
      if remainingTimeouts > 0 {
        remainingTimeouts -= 1
        return true
      }
      return false
    }

    if shouldFail {
      throw URLError(.timedOut)
    }

    return successResponse
  }
}

private final class MockFailClient: LLMClient, @unchecked Sendable {
  let name = "mock-fail"
  let contextWindow = 32_768
  let latestUsage: TokenUsage? = nil
  let errorToThrow: Error

  init(error: Error) {
    self.errorToThrow = error
  }

  func generateResponse(
    messages: [ChatMessage],
    tools: [any AgentTool]
  ) async throws -> ModelResponse {
    throw errorToThrow
  }
}

@Suite("AgentLoop 逾時自動重試與錯誤中斷機制測試 (TimeoutRetryTests)")
struct AgentLoopTimeoutRetryTests {

  private func createTempWorkspace() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("perch_retry_test_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ 遇到 1 次逾時自動重試成功，發送 modelRetry 事件並順利取得回應")
  func testSingleTimeoutRetriesAndSucceeds() async throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let context = try ToolContext(workspaceURL: workspace)
    let registry = ToolRegistry()
    let client = MockTimeoutClient(
      failWithTimeoutTimes: 1, successResponse: .message("Recovered on attempt 2!"))

    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      maxConsecutiveTimeouts: 3,
      retryDelayNanoseconds: 0  // 測試環境不等待
    )

    final class EventCollector: @unchecked Sendable {
      var retryEvents: [(attempt: Int, maxRetries: Int)] = []
    }
    let collector = EventCollector()

    let result = try await loop.runTurn(prompt: "Hello") { event in
      if case .modelRetry(let attempt, let maxRetries, _) = event {
        collector.retryEvents.append((attempt, maxRetries))
      }
    }

    #expect(result == "Recovered on attempt 2!")
    #expect(collector.retryEvents.count == 1)
    #expect(collector.retryEvents[0].attempt == 1)
    #expect(collector.retryEvents[0].maxRetries == 3)
  }

  @Test("✅ 連續 2 次逾時重試成功，發送 2 次 modelRetry 事件並順利取得回應")
  func testDoubleTimeoutRetriesAndSucceeds() async throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let context = try ToolContext(workspaceURL: workspace)
    let registry = ToolRegistry()
    let client = MockTimeoutClient(
      failWithTimeoutTimes: 2, successResponse: .message("Recovered on attempt 3!"))

    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      maxConsecutiveTimeouts: 3,
      retryDelayNanoseconds: 0
    )

    final class EventCollector: @unchecked Sendable {
      var retryEvents: [(attempt: Int, maxRetries: Int)] = []
    }
    let collector = EventCollector()

    let result = try await loop.runTurn(prompt: "Hello") { event in
      if case .modelRetry(let attempt, let maxRetries, _) = event {
        collector.retryEvents.append((attempt, maxRetries))
      }
    }

    #expect(result == "Recovered on attempt 3!")
    #expect(collector.retryEvents.count == 2)
    #expect(collector.retryEvents[0].attempt == 1)
    #expect(collector.retryEvents[1].attempt == 2)
  }

  @Test("❌ 連續逾時達到 3 次上限時中斷任務，並拋出包含嘗試次數之 PerchAPIError.requestTimeout")
  func testTripleTimeoutAbortsTask() async throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let context = try ToolContext(workspaceURL: workspace)
    let registry = ToolRegistry()
    let client = MockTimeoutClient(failWithTimeoutTimes: 10)

    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      maxConsecutiveTimeouts: 3,
      retryDelayNanoseconds: 0
    )

    final class EventCollector: @unchecked Sendable {
      var retryEvents: [Int] = []
    }
    let collector = EventCollector()

    var caughtError: Error?
    do {
      _ = try await loop.runTurn(prompt: "Hello") { event in
        if case .modelRetry(let attempt, _, _) = event {
          collector.retryEvents.append(attempt)
        }
      }
    } catch {
      caughtError = error
    }

    #expect(caughtError != nil)
    guard let apiError = caughtError as? PerchAPIError else {
      Issue.record("Expected PerchAPIError but got \(String(describing: caughtError))")
      return
    }

    switch apiError {
    case .requestTimeout(_, let attempts):
      #expect(attempts == 3)
    default:
      Issue.record("Expected .requestTimeout error, got \(apiError)")
    }

    // 重試了 2 次 (第 1 次失敗 -> retry 1 -> 第 2 次失敗 -> retry 2 -> 第 3 次失敗 -> 中斷)
    #expect(collector.retryEvents == [1, 2])
  }

  @Test("❌ 非逾時錯誤 (如 HTTP 401) 不觸發逾時重試，立即拋出中斷")
  func testNonTimeoutErrorDoesNotRetry() async throws {
    let workspace = try createTempWorkspace()
    defer { cleanup(at: workspace) }

    let context = try ToolContext(workspaceURL: workspace)
    let registry = ToolRegistry()
    let client = MockFailClient(
      error: PerchAPIError.httpError(statusCode: 401, body: "Unauthorized"))

    let loop = AgentLoop(
      context: context,
      registry: registry,
      client: client,
      maxConsecutiveTimeouts: 3,
      retryDelayNanoseconds: 0
    )

    final class RetryCounter: @unchecked Sendable {
      var count = 0
    }
    let counter = RetryCounter()
    var caught = false

    do {
      _ = try await loop.runTurn(prompt: "Hello") { event in
        if case .modelRetry = event {
          counter.count += 1
        }
      }
    } catch {
      caught = true
    }

    #expect(caught)
    #expect(counter.count == 0)
  }
}
