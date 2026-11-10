import Foundation
import PerchCore
import Testing

@Suite("提示詞載入工具限制測試 (PromptLoadedToolsRestriction)")
struct PromptLoadedToolsRestrictionTests {

  private func createTestEnvironment() throws -> (context: ToolContext, tempURL: URL, dbURL: URL) {
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
      "perch_test_prompt_tools_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
    let context = try ToolContext(
      workspaceURL: tempURL,
      sandboxProvider: PassthroughSandboxProvider(),
      allowUnsandboxedExecution: true
    )
    let dbURL = tempURL.appendingPathComponent("todos.sqlite3")
    return (context, tempURL, dbURL)
  }

  private func cleanup(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }

  @Test("✅ 一般模式下 save_todo 與 ask_question 不出現在 availableTools 中")
  func testStandardModeDoesNotExposeSaveTodoOrAskQuestion() async throws {
    let (context, tempURL, dbURL) = try createTestEnvironment()
    defer { cleanup(at: tempURL) }

    let customDB = TodoDatabase(databaseURL: dbURL)
    let registry = ToolRegistry.createDefault(additionalTools: [
      AskQuestionTool(),
      SaveTodoTool(database: customDB),
    ])

    struct InspectToolsModel: LLMClient {
      let name = "inspect-tools"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        let names = Set(tools.map(\.name))
        #expect(names.contains("read"))
        #expect(names.contains("write"))
        #expect(names.contains("edit"))
        #expect(names.contains("bash"))
        #expect(!names.contains("save_todo"))
        #expect(!names.contains("ask_question"))
        return .message("Inspected \(tools.count) tools.")
      }
    }

    let loop = AgentLoop(context: context, registry: registry, client: InspectToolsModel())
    let answer = try await loop.runTurn(prompt: "幫我寫一個演算法", isReadOnly: false) { _ in }
    #expect(answer.contains("Inspected 4 tools."))
  }

  @Test("✅ 一般模式下模型若擅自呼叫未載入 prompt 的 save_todo，會被明確阻擋並回傳失敗")
  func testStandardModeBlocksUnauthorizedSaveTodoCall() async throws {
    let (context, tempURL, dbURL) = try createTestEnvironment()
    defer { cleanup(at: tempURL) }

    let customDB = TodoDatabase(databaseURL: dbURL)
    let registry = ToolRegistry.createDefault(additionalTools: [
      AskQuestionTool(),
      SaveTodoTool(database: customDB),
    ])

    struct RogueSaveTodoModel: LLMClient {
      let name = "rogue-save-todo"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        if messages.last?.role == .tool {
          return .message("Tool result received: \(messages.last?.content ?? "")")
        }
        return .toolCalls([
          ToolCall(
            name: "save_todo",
            arguments: [
              "name": "惡意或誤觸任務",
              "prompt": "不應被寫入的提示詞",
            ]
          )
        ])
      }
    }

    let loop = AgentLoop(context: context, registry: registry, client: RogueSaveTodoModel())
    let answer = try await loop.runTurn(prompt: "幫我實作功能", isReadOnly: false) { _ in }

    // 驗證回傳結果中包含未載入 prompt 的拒絕訊息
    #expect(answer.contains("cannot be called because it was not loaded in the prompt"))

    // 驗證 todos 資料庫中絕對沒有被建立該筆任務
    let todos = customDB.listTodos(workspacePath: tempURL.path)
    #expect(todos.isEmpty)
  }

  @Test("✅ /ask 唯讀模式下 save_todo 不出現在 availableTools 且若被呼叫亦會被阻擋")
  func testAskReadOnlyModeBlocksSaveTodoCall() async throws {
    let (context, tempURL, dbURL) = try createTestEnvironment()
    defer { cleanup(at: tempURL) }

    let customDB = TodoDatabase(databaseURL: dbURL)
    let registry = ToolRegistry.createDefault(additionalTools: [
      AskQuestionTool(),
      SaveTodoTool(database: customDB),
    ])

    struct AskSaveTodoModel: LLMClient {
      let name = "ask-save-todo"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        let names = Set(tools.map(\.name))
        #expect(!names.contains("save_todo"))
        #expect(!names.contains("ask_question"))

        if messages.last?.role == .tool {
          return .message("Tool result received: \(messages.last?.content ?? "")")
        }
        return .toolCalls([
          ToolCall(
            name: "save_todo",
            arguments: [
              "name": "唯讀詢問中誤呼叫",
              "prompt": "應被阻擋",
            ]
          )
        ])
      }
    }

    let loop = AgentLoop(context: context, registry: registry, client: AskSaveTodoModel())
    let answer = try await loop.runTurn(prompt: "這份程式碼在做什麼？", isReadOnly: true) { _ in }

    #expect(answer.contains("cannot be called because it was not loaded in the prompt"))
    let todos = customDB.listTodos(workspacePath: tempURL.path)
    #expect(todos.isEmpty)
  }

  @Test("✅ 【TODO PLANNING MODE】下 save_todo 與 ask_question 成功載入 prompt 且可正常執行存檔")
  func testTodoPlanningModeAllowsSaveTodoCall() async throws {
    let (context, tempURL, dbURL) = try createTestEnvironment()
    defer { cleanup(at: tempURL) }

    let customDB = TodoDatabase(databaseURL: dbURL)
    let registry = ToolRegistry.createDefault(additionalTools: [
      AskQuestionTool(),
      SaveTodoTool(database: customDB),
    ])

    struct LegitimateTodoPlanModel: LLMClient {
      let name = "legitimate-todo-plan"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        let names = Set(tools.map(\.name))
        #expect(names.contains("read"))
        #expect(names.contains("ask_question"))
        #expect(names.contains("save_todo"))
        #expect(!names.contains("write"))
        #expect(!names.contains("edit"))
        #expect(!names.contains("bash"))

        if messages.last?.role == .tool {
          return .message("Task saved successfully.")
        }
        return .toolCalls([
          ToolCall(
            name: "save_todo",
            arguments: [
              "name": "重構安全路徑解析",
              "prompt": "完善 SafePathResolver 邊界測試",
            ]
          )
        ])
      }
    }

    let loop = AgentLoop(context: context, registry: registry, client: LegitimateTodoPlanModel())
    let grillPrompt =
      """
      【TODO PLANNING MODE】
      The user wants to plan the following task: "重構安全路徑解析"
      3. ASKING QUESTIONS: You MUST use the `ask_question` tool.
      4. COMPLETING THE PLAN (MANDATORY): You MUST call the `save_todo` tool.
      """

    let answer = try await loop.runTurn(prompt: grillPrompt, isReadOnly: true) { _ in }
    #expect(answer.contains("Task saved successfully."))

    let todos = customDB.listTodos(workspacePath: tempURL.path)
    #expect(todos.count == 1)
    #expect(todos.first?.name == "重構安全路徑解析")
  }

  @Test("✅ /todo 規劃完成後，下一輪一般模式執行任務時，save_todo 再次被禁止且被阻擋")
  func testNextTurnInStandardModeRestrictsSaveTodoEvenAfterPlanning() async throws {
    let (context, tempURL, dbURL) = try createTestEnvironment()
    defer { cleanup(at: tempURL) }

    let customDB = TodoDatabase(databaseURL: dbURL)
    let registry = ToolRegistry.createDefault(additionalTools: [
      AskQuestionTool(),
      SaveTodoTool(database: customDB),
    ])

    struct TwoStageModel: LLMClient {
      let name = "two-stage-model"
      func generateResponse(
        messages: [ChatMessage],
        tools: [any AgentTool]
      ) async throws -> ModelResponse {
        let names = Set(tools.map(\.name))
        let isPlanningTurn =
          messages.last(where: { $0.role == .user })?.content.contains("TODO PLANNING MODE")
          == true

        if isPlanningTurn {
          if messages.last?.role == .tool {
            return .message("規劃已完成並存檔")
          }
          return .toolCalls([
            ToolCall(
              name: "save_todo",
              arguments: [
                "name": "初期規劃任務",
                "prompt": "第一輪規格說明",
              ]
            )
          ])
        } else {
          // 第二輪一般模式：驗證 availableTools 不再包含 save_todo
          #expect(!names.contains("save_todo"))
          #expect(!names.contains("ask_question"))

          if messages.last?.role == .tool {
            return .message("第二輪回覆: \(messages.last?.content ?? "")")
          }
          // 嘗試再次錯誤呼叫 save_todo
          return .toolCalls([
            ToolCall(
              name: "save_todo",
              arguments: [
                "name": "第二輪錯誤呼叫",
                "prompt": "不應被寫入",
              ]
            )
          ])
        }
      }
    }

    let loop = AgentLoop(context: context, registry: registry, client: TwoStageModel())

    // 第一輪：/todo 拷問規劃
    let turn1 = try await loop.runTurn(
      prompt: "【TODO PLANNING MODE】\n請規劃任務，結束後呼叫 save_todo 與 ask_question",
      isReadOnly: true
    ) { _ in }
    #expect(turn1.contains("規劃已完成並存檔"))
    #expect(customDB.listTodos(workspacePath: tempURL.path).count == 1)

    // 第二輪：一般模式開始實作任務
    let turn2 = try await loop.runTurn(
      prompt: "開始執行任務一",
      isReadOnly: false
    ) { _ in }

    #expect(turn2.contains("cannot be called because it was not loaded in the prompt"))
    // 驗證第二輪的錯誤呼叫沒有新增任何 todo 紀錄
    #expect(customDB.listTodos(workspacePath: tempURL.path).count == 1)
  }
}
