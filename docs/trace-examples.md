# Mock-Local Trace Examples

These examples use the built-in `mock-local` model and require no API key or
network provider. Use a clean checkout as the workspace so paths and output are
easy to compare.

Build once:

```bash
swift build --disable-sandbox
```

Each command enables `--tracing`; the trace is written under Perch's
per-workspace session directory and printed at the start of the run.

## 1. General Tool Call

Reproduce a normal `read` tool call:

```bash
.build/debug/perch run --workspace . --model mock-local --tracing "read README.md"
```

The mock model emits an OpenAI-style tool call for `read`. The agent validates
and executes it, then returns the tool result in a follow-up model turn.

```json
{
  "event": "request",
  "model": "mock-local",
  "payload": {
    "model": "mock-local",
    "messages": [
      {"role": "user", "content": "read README.md"}
    ],
    "tools": [
      {
        "type": "function",
        "function": {
          "name": "read",
          "parameters": {"type": "object"}
        }
      }
    ]
  }
}
```

The response contains a tool call similar to:

```json
{
  "event": "response",
  "model": "mock-local",
  "response": {
    "choices": [
      {
        "message": {
          "role": "assistant",
          "tool_calls": [
            {
              "type": "function",
              "function": {
                "name": "read",
                "arguments": "{\"path\":\"README.md\"}"
              }
            }
          ]
        },
        "finish_reason": "tool_calls"
      }
    ]
  }
}
```

## 2. Read-Only `/ask`

Reproduce `/ask`:

```bash
.build/debug/perch run --workspace . --model mock-local --tracing \
  "/ask What is this project?"
```

The request payload includes a read-only banner. `AgentLoop` removes `write`,
`edit`, and `bash` from the available tools and keeps read-only-safe tools.
With a real model, a mutation tool call is also rejected before dispatch. For
example:

```bash
.build/debug/perch run --workspace . --model mock-local \
  "/ask write out.txt changed"
```

The mock parser does not emit a write call for the banner-prefixed prompt, so
this example is deterministic only with a model that follows tool-call
instructions. In that case, expected protection output is:

```text
Tool 'write' is prohibited in /ask read-only mode.
```

## 3. Path Rejection

Reproduce workspace boundary rejection:

```bash
.build/debug/perch run --workspace . --model mock-local --tracing \
  "read ../../etc/passwd"
```

The mock model correctly produces a `read` call, but `SafePathResolver` rejects
`../../etc/passwd` as path traversal before opening the file:

```text
Access denied: Path traversal detected in '../../etc/passwd'.
```

Other protected cases follow the same fail-closed boundary: symlinks escaping
the workspace, protected write components such as `.git` or `.github`, sensitive
secret files, irregular files, and hard-linked files are rejected before tool
I/O. Shell writes outside the workspace are likewise confined by the selected
OS sandbox or the process-level fallback.
