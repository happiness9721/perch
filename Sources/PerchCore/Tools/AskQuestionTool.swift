import Foundation

/// 供模型在需求釐清或架構拷問 (grill-me) 流程中向 Harness 與使用者提出結構化選項的問題工具。
/// 支援：
/// - 單一問題與選項清單 (question: String, options: [String])
/// - 是否支援多選 (is_multi_select: Bool)
/// - 若環境提供 questionHandler 則等待使用者挑選選項；
///   若無 questionHandler（例如無人值守測試或非互動模式），自動選擇標有 (Recommended) 之推薦選項或第一筆選項。
public struct AskQuestionTool: AgentTool, Sendable {
  public let name: String = "ask_question"
  public let description: String =
    "Ask the user a structured multiple-choice question to clarify requirements or resolve design decisions. Presents options to the harness and returns the user's selected choice."

  public var parametersSchema: [String: Any]? {
    [
      "type": "object",
      "properties": [
        "question": [
          "type": "string",
          "description": "The clarification question text to ask the user.",
        ],
        "options": [
          "type": "array",
          "items": ["type": "string"],
          "description":
            "List of choices/options for the user to select from. Prefix the recommended choice with '(Recommended)'.",
        ],
        "is_multi_select": [
          "type": "boolean",
          "description": "Whether the user can select multiple options. Defaults to false.",
        ],
      ],
      "required": ["question", "options"],
    ]
  }

  public let isReadOnlySafe: Bool = true

  public init() {}

  public func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult {
    // 支援 arguments 中傳入 "question" 或 "questions"
    var questionText = arguments["question"] as? String
    var optionsList = arguments["options"] as? [String]
    let isMultiSelect = (arguments["is_multi_select"] as? Bool) ?? false

    if questionText == nil, let questions = arguments["questions"] as? [[String: Any]],
      let first = questions.first
    {
      questionText = first["question"] as? String
      optionsList = first["options"] as? [String]
    }

    if optionsList == nil, let rawString = arguments["options"] as? String {
      if let data = rawString.data(using: .utf8),
        let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [String]
      {
        optionsList = jsonArray
      } else {
        let lines = rawString.components(separatedBy: "\n")
        var parsed: [String] = []
        for line in lines {
          let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
          if trimmed.hasPrefix("[") && trimmed.hasSuffix("]"),
            let data = trimmed.data(using: .utf8),
            let arr = try? JSONSerialization.jsonObject(with: data) as? [String]
          {
            parsed.append(contentsOf: arr)
          } else if !trimmed.isEmpty {
            parsed.append(trimmed)
          }
        }
        if !parsed.isEmpty {
          optionsList = parsed
        }
      }
    }

    guard let question = questionText?.trimmingCharacters(in: .whitespacesAndNewlines),
      !question.isEmpty
    else {
      return .failure("Missing required parameter 'question'.")
    }

    guard let options = optionsList, !options.isEmpty else {
      return .failure("Missing or empty required parameter 'options'.")
    }

    let trimmedOptions = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty
    }
    guard !trimmedOptions.isEmpty else {
      return .failure("Parameter 'options' must contain at least one non-empty option.")
    }

    if let handler = context.questionHandler {
      do {
        let answer = try await handler(question, trimmedOptions, isMultiSelect)
        return .success("User selected/answered: \(answer)")
      } catch {
        return .failure("Failed to obtain answer from user: \(error.localizedDescription)")
      }
    } else {
      // 降級預設邏輯：優先選擇帶有 (Recommended) 的選項，否則選第一個
      let chosen =
        trimmedOptions.first(where: {
          $0.lowercased().contains("(recommended)")
        }) ?? trimmedOptions[0]
      return .success("User selected (default/recommended): \(chosen)")
    }
  }
}
