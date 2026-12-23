# Perch Architecture in One Page

Perch is a Swift 6 agent harness with a deliberately small execution surface:
CLI/REPL, an agent loop, model clients, a tool registry, and SQLite persistence.

```text
CLI/REPL
  -> AgentLoop
       -> system prompt + ChatMessage history
       -> LLMClient
       -> normalized model/tool-call response
       -> ToolRegistry -> AgentTool
                         -> ReadTool/WriteTool/EditTool/BashTool
                         -> optional MCPToolProxy
       -> tool result -> next model step
  -> SessionDatabase (SQLite)
```

## Turn execution: `AgentLoop`

`PerchCLI` builds a workspace `ToolContext` and starts an `AgentLoop`. One turn:

1. Adds the user prompt to the in-memory `ChatMessage` history.
2. Builds the system prompt and loads only tools mentioned in the prompt/context.
3. Sends `ChatMessage` and available tools to `LLMClient`.
4. Appends assistant tool calls, executes each call, and appends tool results.
5. Repeats until the model stops, a turn limit is reached, or the run is cancelled.

`AgentLoop` also implements model retries, timeout handling, read-only mode,
usage accounting, and rollback of the turn on failure.

## Message model: `ChatMessage`

`ChatMessage` carries a role (`system`, `user`, `assistant`, or `tool`), text,
optional tool calls, an optional tool-call ID, and attachments. Provider clients
translate this normalized model into their wire format and translate responses
back into `ModelResponse` and `ToolCall`.

## Tool contract

`AgentTool` exposes `name`, `description`, `parametersSchema`,
`isReadOnlySafe`, and `execute(arguments:context:)`. `ToolRegistry` validates
tool names and dispatches calls; it provides the four core tools:

- `read`: workspace files or `skill://<name>` content
- `write`: workspace text writes
- `edit`: exact string replacement
- `bash`: sandboxed process execution

An implementation can mark an MCP or custom tool read-only; `/ask` then excludes
tools that are neither read-only nor explicitly approved for read behavior.

## Provider payloads

`LLMClient` is the provider-neutral boundary. OpenAI-compatible models use
`chat/completions`; Anthropic and Gemini clients translate the same
`ChatMessage` list and tool schemas into their respective API shapes. Tracing
records the provider request and response as structured JSONL under the
workspace session directory. `MockLocalModel` implements the same protocol
without network access or API credentials.

## MCP and skills

Project MCP servers are launched only after trust verification. `MCPToolProxy`
adapts JSON-RPC 2.0 tool definitions into native `AgentTool` implementations,
applies read-only and path safeguards, and forwards execution to the MCP client.

Skills are discovered as metadata first. Full skill content is lazy-loaded only
through `SkillRegistry` and is addressable with `skill://<name>`. Workspace
`AGENTS.md` context is loaded separately and included in the system prompt.

## Security boundary

`SafePathResolver` canonicalizes paths, rejects traversal and symlink escapes,
blocks protected workspace paths and sensitive credentials, and uses
`O_NOFOLLOW`, regular-file checks, and hard-link-count checks for file reads.
`ReadTool` also redacts private-key blocks. `BashTool` uses the platform
`SandboxProvider`: Linux Bubblewrap, macOS Seatbelt, or an explicit fallback.
Every tool call is also checked against `/ask` read-only mode.

## Session data flow

The CLI loads settings and the model registry, creates tool and MCP registries,
and constructs the agent loop. `SessionDatabase` stores conversations by
workspace in SQLite at `~/.perch/agent/sessions/<workspace>/sessions.sqlite3`.
The `sessions` table owns `messages` rows through cascading deletion; tracing
uses a separate JSONL log under the same per-workspace session area. Persistence
is best-effort per workspace and does not replace the model's runtime loop.
