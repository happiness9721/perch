import Foundation
import Testing

@testable import PerchCore

@Suite("MockLocalModel 本地測試模型測試")
struct MockLocalModelTests {

  @Test("✅ 識別一般自然語言發起對應 Tool Call")
  func testIntentToToolCall() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // 測試 list 意圖
    let res1 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "請幫我列出專案目錄")],
      tools: tools
    )
    if case .toolCalls(let calls) = res1 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "bash")
      #expect(calls[0].arguments["command"] as? String == "ls -la")
    } else {
      Issue.record("Expected toolCalls response")
    }

    // 測試 view / read 意圖
    let res2 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "read Package.swift")],
      tools: tools
    )
    if case .toolCalls(let calls) = res2 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "read")
      #expect(calls[0].arguments["path"] as? String == "Package.swift")
    } else {
      Issue.record("Expected toolCalls response")
    }

    // 測試 write 意圖
    let res3 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "write test.txt Hello World")],
      tools: tools
    )
    if case .toolCalls(let calls) = res3 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "write")
      #expect(calls[0].arguments["path"] as? String == "test.txt")
      #expect(calls[0].arguments["content"] as? String == "Hello World")
    } else {
      Issue.record("Expected toolCalls response for write")
    }

    // 測試 edit 意圖
    let res4 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "edit test.txt old new")],
      tools: tools
    )
    if case .toolCalls(let calls) = res4 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "edit")
      #expect(calls[0].arguments["path"] as? String == "test.txt")
      #expect(calls[0].arguments["target"] as? String == "old")
      #expect(calls[0].arguments["replacement"] as? String == "new")
    } else {
      Issue.record("Expected toolCalls response for edit")
    }

    // 測試自訂 bash 意圖
    let res5 = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "bash git status")],
      tools: tools
    )
    if case .toolCalls(let calls) = res5 {
      #expect(calls.count == 1)
      #expect(calls[0].name == "bash")
      #expect(calls[0].arguments["command"] as? String == "git status")
    } else {
      Issue.record("Expected toolCalls response for bash")
    }
  }

  @Test("✅ 模擬較長時間之 Thinking 思考延遲")
  func testThinkingDelay() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let clock = ContinuousClock()
    let start = clock.now
    let res = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "think 0.05")],
      tools: tools
    )
    let elapsed = clock.now - start

    #expect(elapsed.milliseconds >= 30)
    if case .message(let text) = res {
      #expect(text.contains("思考完成"))
      #expect(text.contains("0.1") || text.contains("0.05") || text.contains("秒"))
    } else {
      Issue.record("Expected message response for thinking")
    }
  }

  @Test("✅ 模擬透過 bash tool 執行較久之單一指令")
  func testSlowBashToolCommand() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let res = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "slow bash 3")],
      tools: tools
    )

    if case .toolCalls(let calls) = res {
      #expect(calls.count == 1)
      let first = calls[0]
      #expect(first.name == "bash")
      let cmd = first.arguments["command"] as? String ?? ""
      #expect(cmd.contains("sleep 3"))
      #expect(cmd.contains("長時間任務"))
    } else {
      Issue.record("Expected toolCalls response for slow bash")
    }
  }

  @Test("✅ 模擬一次回傳多個 tools call 且亦執行較久")
  func testMultipleSlowToolCalls() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let res = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "multi slow 2")],
      tools: tools
    )

    if case .toolCalls(let calls) = res {
      #expect(calls.count == 3)
      for (idx, call) in calls.enumerated() {
        #expect(call.name == "bash")
        let cmd = call.arguments["command"] as? String ?? ""
        #expect(cmd.contains("sleep 2"))
        #expect(cmd.contains("步驟 \(idx + 1)/3"))
      }
    } else {
      Issue.record("Expected toolCalls response for multi slow")
    }
  }

  @Test("✅ 模型說明與幫助字串包含所有可用功能且能正確查詢")
  func testHelpTextAndCommandDiscovery() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // 驗證靜態說明字串包含所有功能指示
    let help = MockLocalModel.helpText
    #expect(help.contains("think"))
    #expect(help.contains("slow bash"))
    #expect(help.contains("multi slow"))
    #expect(help.contains("list"))
    #expect(help.contains("read"))
    #expect(help.contains("write"))
    #expect(help.contains("edit"))
    #expect(help.contains("bash"))
    #expect(help.contains("summarize"))

    // 測試輸入 help 關鍵字
    let resHelp = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "help")],
      tools: tools
    )
    if case .message(let text) = resHelp {
      #expect(text.contains("MockLocalModel 本地測試模型功能指南"))
      #expect(text.contains("multi slow"))
      #expect(text.contains("slow bash"))
    } else {
      Issue.record("Expected help message")
    }

    // 測試空對話回傳歡迎詞與幫助字串
    let resEmpty = try await model.generateResponse(messages: [], tools: tools)
    if case .message(let text) = resEmpty {
      #expect(text.contains("MockLocalModel"))
      #expect(text.contains("功能指南"))
    } else {
      Issue.record("Expected welcome with help")
    }

    // 測試未匹配指令回傳確認與幫助字串
    let resUnknown = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "Hello Antigravity")],
      tools: tools
    )
    if case .message(let text) = resUnknown {
      #expect(text.contains("收到指令：「Hello Antigravity」"))
      #expect(text.contains("功能指南"))
      #expect(text.contains("think"))
    } else {
      Issue.record("Expected unknown command to return helpText")
    }
  }

  @Test("✅ 收到 Tool 執行結果後能輸出總結文字回答")
  func testSummarizeToolResult() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    let history: [ChatMessage] = [
      ChatMessage(role: .user, content: "list"),
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [ToolCall(id: "c1", name: "bash", arguments: ["command": "ls -la"])]
      ),
      ChatMessage(role: .tool, content: "[FILE] Package.swift\n[DIR] Sources", toolCallId: "c1"),
    ]

    let response = try await model.generateResponse(messages: history, tools: tools)
    if case .message(let text) = response {
      #expect(!text.isEmpty)
      #expect(text.contains("Package.swift") || text.contains("已完成"))
    } else {
      Issue.record("Expected message response")
    }
  }

  // MARK: - Tracing Simulation Tests

  @Test("✅ MockLocalModel 模擬 API 呼叫格式，並透過 traceHandler 輸出結構化 Request/Response")
  func testMockLocalSimulatedAPITracing() async throws {
    final class TraceRecorder: @unchecked Sendable {
      var traces: [(title: String, content: String)] = []
      let lock = NSLock()
      func record(title: String, content: String) {
        lock.lock()
        defer { lock.unlock() }
        traces.append((title, content))
      }
    }

    let recorder = TraceRecorder()
    let model = MockLocalModel(traceHandler: { title, content in
      recorder.record(title: title, content: content)
    })
    let tools = ToolRegistry.createDefault().tools

    let response = try await model.generateResponse(
      messages: [ChatMessage(role: .user, content: "list")],
      tools: tools
    )

    if case .toolCalls(let calls) = response {
      #expect(calls.count == 1)
      #expect(calls[0].name == "bash")
    } else {
      Issue.record("Expected bash tool call")
    }

    let recorded = recorder.traces
    #expect(recorded.count == 2)

    // 驗證 Request Trace
    #expect(recorded[0].title == "TRACE → MODEL: mock-local")
    guard let reqData = recorded[0].content.data(using: .utf8),
      let reqJSON = try? JSONSerialization.jsonObject(with: reqData) as? [String: Any]
    else {
      Issue.record("Request trace is not valid JSON")
      return
    }
    #expect(reqJSON["model"] as? String == "mock-local")
    let msgs = reqJSON["messages"] as? [[String: Any]]
    #expect(msgs?.contains { ($0["content"] as? String) == "list" } == true)
    let toolsJSON = reqJSON["tools"] as? [[String: Any]]
    #expect(
      toolsJSON?.contains { ($0["function"] as? [String: Any])?["name"] as? String == "bash" }
        == true)

    // 驗證 Response Trace
    #expect(recorded[1].title.contains("TRACE ← MODEL: mock-local"))
    #expect(recorded[1].title.contains("[HTTP 200"))
    guard let respData = recorded[1].content.data(using: .utf8),
      let respJSON = try? JSONSerialization.jsonObject(with: respData) as? [String: Any]
    else {
      Issue.record("Response trace is not valid JSON")
      return
    }
    #expect(respJSON["model"] as? String == "mock-local")
    let choices = respJSON["choices"] as? [[String: Any]]
    #expect(choices?.count == 1)
    let firstMsg = choices?[0]["message"] as? [String: Any]
    let tcList = firstMsg?["tool_calls"] as? [[String: Any]]
    #expect(tcList?.count == 1)
    #expect((tcList?[0]["function"] as? [String: Any])?["name"] as? String == "bash")
    let usage = respJSON["usage"] as? [String: Any]
    #expect(usage?["total_tokens"] as? Int == 40)
  }

  @Test("✅ MockLocalModel 配合 TraceLogger 產生日誌，且 TraceViewRenderer 能成功渲染 HTML 檢視")
  func testMockLocalTraceViewHTMLGeneration() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_mock_trace_view_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let logger = TraceLogger(workspaceURL: tempDir, isEnabled: true)
    let model = MockLocalModel(traceHandler: logger.makeTraceHandler())
    let tools = ToolRegistry.createDefault().tools

    let sem = DispatchSemaphore(value: 0)
    Task {
      _ = try? await model.generateResponse(
        messages: [ChatMessage(role: .user, content: "list")],
        tools: tools
      )
      sem.signal()
    }
    sem.wait()

    #expect(logger.entryCount >= 2)
    #expect(FileManager.default.fileExists(atPath: logger.latestLogURL.path))

    let renderer = TraceViewRenderer(workspaceURL: tempDir)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    #expect(FileManager.default.fileExists(atPath: htmlURL.path))

    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("mock-local"))
    #expect(html.contains("bash"))
    #expect(html.contains("HTTP 200"))
  }

  // MARK: - Todo Planning Scenario Tests

  @Test("✅ MockLocalModel 在單選情境下觸發 ask_question (is_multi_select: false) 並呼叫 save_todo 存檔")
  func testTodoPlanningSingleSelect() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // Step 1: 進入 /todo 規劃單選架構
    let step1Messages = [
      ChatMessage(
        role: .user,
        content: """
          【TODO PLANNING MODE】
          The user wants to plan the following task:
          "重構 SafePathResolver 模組 (單選測試)"
          """
      )
    ]

    let res1 = try await model.generateResponse(messages: step1Messages, tools: tools)
    let call1Id: String
    if case .toolCalls(let calls) = res1 {
      #expect(calls.count == 1)
      let call = calls[0]
      #expect(call.name == "ask_question")
      #expect(call.arguments["is_multi_select"] as? Bool == false)
      let options = call.arguments["options"] as? [String] ?? []
      #expect(options.count >= 2)
      #expect(options.contains { $0.contains("(Recommended)") })
      call1Id = call.id
    } else {
      Issue.record("Expected ask_question tool call in step 1")
      return
    }

    // Step 2: 回傳使用者單選回答
    var step2Messages = step1Messages
    step2Messages.append(
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [ToolCall(id: call1Id, name: "ask_question", arguments: [:])]
      ))
    step2Messages.append(
      ChatMessage(
        role: .tool,
        content: "User selected/answered: (Recommended) 方案 A：輕量化內建模組設計",
        toolCallId: call1Id
      ))

    let res2 = try await model.generateResponse(messages: step2Messages, tools: tools)
    let call2Id: String
    if case .toolCalls(let calls) = res2 {
      #expect(calls.count == 1)
      let call = calls[0]
      #expect(call.name == "save_todo")
      let name = call.arguments["name"] as? String ?? ""
      #expect(name.contains("SafePathResolver"))
      let prompt = call.arguments["prompt"] as? String ?? ""
      #expect(prompt.contains("方案 A"))
      call2Id = call.id
    } else {
      Issue.record("Expected save_todo tool call in step 2")
      return
    }

    // Step 3: save_todo 存檔成功，模型給出總結完成回覆
    var step3Messages = step2Messages
    step3Messages.append(
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [ToolCall(id: call2Id, name: "save_todo", arguments: [:])]
      ))
    step3Messages.append(
      ChatMessage(
        role: .tool,
        content:
          "Task '重構 SafePathResolver 模組 (單選測試)' has been successfully saved to todos database.",
        toolCallId: call2Id
      ))

    let res3 = try await model.generateResponse(messages: step3Messages, tools: tools)
    if case .message(let text) = res3 {
      #expect(text.contains("SafePathResolver"))
      #expect(text.contains("/todo run"))
    } else {
      Issue.record("Expected completion message in step 3")
    }
  }

  @Test("✅ MockLocalModel 在複選情境下觸發 ask_question (is_multi_select: true) 並呼叫 save_todo 存檔")
  func testTodoPlanningMultiSelect() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // Step 1: 進入 /todo 規劃複選功能
    let step1Messages = [
      ChatMessage(
        role: .user,
        content: "/todo 測試複選監控功能模組"
      )
    ]

    let res1 = try await model.generateResponse(messages: step1Messages, tools: tools)
    let call1Id: String
    if case .toolCalls(let calls) = res1 {
      #expect(calls.count == 1)
      let call = calls[0]
      #expect(call.name == "ask_question")
      #expect(call.arguments["is_multi_select"] as? Bool == true)
      let options = call.arguments["options"] as? [String] ?? []
      #expect(options.count >= 2)
      call1Id = call.id
    } else {
      Issue.record("Expected ask_question tool call with is_multi_select: true")
      return
    }

    // Step 2: 回傳使用者多選勾選結果
    var step2Messages = step1Messages
    step2Messages.append(
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [ToolCall(id: call1Id, name: "ask_question", arguments: [:])]
      ))
    step2Messages.append(
      ChatMessage(
        role: .tool,
        content: "User selected/answered: 核心架構模組, 除錯與追蹤日誌",
        toolCallId: call1Id
      ))

    let res2 = try await model.generateResponse(messages: step2Messages, tools: tools)
    let call2Id: String
    if case .toolCalls(let calls) = res2 {
      #expect(calls.count == 1)
      let call = calls[0]
      #expect(call.name == "save_todo")
      let name = call.arguments["name"] as? String ?? ""
      #expect(name.contains("測試複選"))
      call2Id = call.id
    } else {
      Issue.record("Expected save_todo tool call")
      return
    }

    // Step 3: 回傳存檔結果
    var step3Messages = step2Messages
    step3Messages.append(
      ChatMessage(
        role: .assistant,
        content: "",
        toolCalls: [ToolCall(id: call2Id, name: "save_todo", arguments: [:])]
      ))
    step3Messages.append(
      ChatMessage(
        role: .tool,
        content: "Task '測試複選監控功能模組' has been successfully saved to todos database.",
        toolCallId: call2Id
      ))

    let res3 = try await model.generateResponse(messages: step3Messages, tools: tools)
    if case .message(let text) = res3 {
      #expect(text.contains("測試複選"))
      #expect(text.contains("/todo run"))
    } else {
      Issue.record("Expected completion message")
    }
  }

  @Test("✅ MockLocalModel 支援單選與複選組合情境（先單選決策後複選模組）")
  func testTodoPlanningBothSingleAndMulti() async throws {
    let model = MockLocalModel()
    let tools = ToolRegistry.createDefault().tools

    // Round 1: 單選題
    let step1Messages = [
      ChatMessage(role: .user, content: "/todo 測試單選與複選完整架構規劃")
    ]
    let res1 = try await model.generateResponse(messages: step1Messages, tools: tools)
    guard case .toolCalls(let calls1) = res1, let c1 = calls1.first else {
      Issue.record("Expected first call")
      return
    }
    #expect(c1.arguments["is_multi_select"] as? Bool == false)

    // Round 2: 複選題
    var step2Messages = step1Messages
    step2Messages.append(ChatMessage(role: .assistant, content: "", toolCalls: [c1]))
    step2Messages.append(
      ChatMessage(role: .tool, content: "User selected: 方案 A", toolCallId: c1.id))

    let res2 = try await model.generateResponse(messages: step2Messages, tools: tools)
    guard case .toolCalls(let calls2) = res2, let c2 = calls2.first else {
      Issue.record("Expected second call")
      return
    }
    #expect(c2.arguments["is_multi_select"] as? Bool == true)

    // Round 3: save_todo 存檔
    var step3Messages = step2Messages
    step3Messages.append(ChatMessage(role: .assistant, content: "", toolCalls: [c2]))
    step3Messages.append(
      ChatMessage(role: .tool, content: "User selected: 模組 1, 模組 2", toolCallId: c2.id))

    let res3 = try await model.generateResponse(messages: step3Messages, tools: tools)
    guard case .toolCalls(let calls3) = res3, let c3 = calls3.first else {
      Issue.record("Expected save_todo call")
      return
    }
    #expect(c3.name == "save_todo")
  }

  @Test("✅ ModelRegistry 支援 mock-lock 別名並正確連結 traceHandler")
  func testModelRegistrySupportsMockLockAlias() {
    final class TraceFlag: @unchecked Sendable {
      var called = false
      let lock = NSLock()
      func mark() {
        lock.lock()
        defer { lock.unlock() }
        called = true
      }
      var isCalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return called
      }
    }

    let registry = ModelRegistry.shared
    let flag = TraceFlag()
    let client = registry.createClient(
      named: "mock-lock",
      traceHandler: { _, _ in
        flag.mark()
      })
    #expect(client.name == "mock-local")
    #expect(client is MockLocalModel)

    if let mockModel = client as? MockLocalModel {
      mockModel.traceHandler?("test", "content")
      #expect(flag.isCalled == true)
    }

    let summaries = registry.availableModelSummaries(matching: ["mock-lock"])
    #expect(summaries.count == 1)
    #expect(summaries[0].id == "mock-local")
  }

  @Test("✅ 端到端整合：AgentLoop + MockLocalModel 執行 /todo 單選與複選規劃，並成功存檔與生成追蹤檢視")
  func testAgentLoopEndToEndWithMockModelTodoAndTracing() async throws {
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_mock_todo_e2e_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempURL) }

    final class QuestionTracker: @unchecked Sendable {
      var isMultiRecords: [Bool] = []
      let lock = NSLock()
      func record(isMulti: Bool) {
        lock.lock()
        defer { lock.unlock() }
        isMultiRecords.append(isMulti)
      }
    }

    let tracker = QuestionTracker()
    let customDB = TodoDatabase(databaseURL: tempURL.appendingPathComponent("todos.sqlite3"))
    let saveTodoTool = SaveTodoTool(database: customDB)

    let baseContext = try ToolContext(workspaceURL: tempURL)
    let context = ToolContext(
      workspaceURL: tempURL,
      pathResolver: baseContext.pathResolver,
      sandboxProvider: baseContext.sandboxProvider,
      allowUnsandboxedExecution: baseContext.allowUnsandboxedExecution,
      useSandboxedBash: baseContext.useSandboxedBash,
      debugLogger: baseContext.debugLogger,
      skillRegistry: baseContext.skillRegistry,
      questionHandler: { question, options, isMulti in
        tracker.record(isMulti: isMulti)
        if isMulti {
          return options.prefix(2).joined(separator: ", ")
        } else {
          return options.first(where: { $0.contains("(Recommended)") }) ?? options[0]
        }
      }
    )

    let registry = ToolRegistry(tools: [
      ReadTool(),
      WriteTool(),
      EditTool(),
      BashTool(),
      AskQuestionTool(),
      saveTodoTool,
    ])

    let traceLogger = TraceLogger(workspaceURL: tempURL, isEnabled: true)
    let model = MockLocalModel(traceHandler: traceLogger.makeTraceHandler())
    let loop = AgentLoop(context: context, registry: registry, client: model)

    // 1. 執行單選任務規劃
    let singlePrompt = """
      【TODO PLANNING MODE】
      The user wants to plan the following task:
      "建立單選核心架構"
      """
    let singleAnswer = try await loop.runTurn(prompt: singlePrompt, isReadOnly: true) { _ in }
    #expect(singleAnswer.contains("/todo run"))
    #expect(singleAnswer.contains("建立單選核心架構"))

    let todosAfterSingle = customDB.listTodos(workspacePath: tempURL.path)
    #expect(todosAfterSingle.count == 1)
    #expect(todosAfterSingle[0].name.contains("建立單選核心架構"))

    // 2. 驗證追蹤檢視 HTML 產生並包含 single-select 與 save_todo
    let renderer = TraceViewRenderer(workspaceURL: tempURL)
    let htmlURL = try renderer.renderHTML(autoOpen: false)
    #expect(FileManager.default.fileExists(atPath: htmlURL.path))
    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("mock-local"))
    #expect(html.contains("ask_question"))
    #expect(html.contains("save_todo"))

    // 3. 執行複選任務規劃
    let multiPrompt = """
      【TODO PLANNING MODE】
      The user wants to plan the following task:
      "啟用複選監控模組"
      """
    let multiAnswer = try await loop.runTurn(prompt: multiPrompt, isReadOnly: true) { _ in }
    #expect(multiAnswer.contains("/todo run"))
    #expect(multiAnswer.contains("啟用複選監控模組"))

    let todosAfterMulti = customDB.listTodos(workspacePath: tempURL.path)
    #expect(todosAfterMulti.count == 2)

    // 驗證 QuestionHandler 分別收到單選 (false) 與複選 (true)
    let records = tracker.isMultiRecords
    #expect(records.count == 2)
    #expect(records[0] == false)
    #expect(records[1] == true)
  }
}
