import Foundation

/// 供模型在 /todo 拷問釐清結束後，將任務名稱與完整執行提示詞存入 ~/.perch todos 資料庫的專用工具。
public struct SaveTodoTool: AgentTool, Sendable {
  public let name: String = "save_todo"
  public let description: String =
    "Save the finalized task name and detailed implementation prompt into the todos database. Call this ONLY after the grilling round is completed."

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "name": [
          "type": "string",
          "description": "Concise, descriptive title of the task.",
        ],
        "prompt": [
          "type": "string",
          "description": "The detailed, self-contained implementation prompt ready for execution.",
        ],
      ],
      "required": ["name", "prompt"],
    ]
  }

  public let isReadOnlySafe: Bool = true

  private let database: TodoDatabase

  public init(database: TodoDatabase = .shared) {
    self.database = database
  }

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    guard let name = arguments["name"] as? String,
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      return .failure("Missing or empty required parameter 'name'.")
    }

    guard let prompt = arguments["prompt"] as? String,
      !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      return .failure("Missing or empty required parameter 'prompt'.")
    }

    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)

    do {
      let record = try database.saveTodo(
        name: trimmedName,
        prompt: trimmedPrompt,
        workspacePath: context.workspaceURL.path
      )
      return .success(
        "Task '\(record.name)' has been successfully saved to todos database. Prompt length: \(record.prompt.count) characters. User can run it anytime with '/todo run \(record.name)'."
      )
    } catch {
      return .failure("Failed to save todo to database: \(error.localizedDescription)")
    }
  }
}
