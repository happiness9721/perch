# perch

[![CI](https://github.com/happiness9721/perch/actions/workflows/ci.yml/badge.svg)](https://github.com/happiness9721/perch/actions/workflows/ci.yml)

English | [繁體中文](README.zh_TW.md)

Perch is a minimalist, local Swift agent harness for running coding agents in a
workspace. It provides a terminal interface and sandboxed tool execution for
AI-assisted software work.

Perch is implemented in Swift 6 and designed to keep file and shell operations
inside a designated workspace.

## Features

- Interactive terminal REPL and single-turn agent execution
- Strict workspace path confinement
- Core tools: `read`, `write`, `edit`, and `bash`
- OpenAI-compatible, Anthropic, Gemini, and local mock model support
- Model, reasoning-tier, tracing, token, and session controls
- Optional MCP tools with workspace trust verification
- Lazy-loaded skills and workspace `AGENTS.md` context
- SQLite-backed sessions and todo records
- macOS Seatbelt and Linux Bubblewrap sandbox providers

## Requirements

- Swift 6.0 or later
- macOS 13 or later, or Linux
- One configured model provider, or the built-in `mock-local` test model

## Build

Resolve and build the package:

```bash
swift package resolve
swift build
```

The executable is available at `.build/debug/perch`.

To build and run directly:

```bash
swift run perch
```

## Usage

### Interactive mode

Start a REPL:

```bash
.build/debug/perch
```

Or select the interactive subcommand explicitly:

```bash
.build/debug/perch interactive
```

The default workspace is the current directory. Use `--workspace` to select
another workspace:

```bash
.build/debug/perch interactive --workspace /path/to/project
```

Common options include:

- `--workspace <path>`: workspace directory
- `--model <name>`: model override
- `--reasoning <tier>`: reasoning tier override
- `--tracing`: enable request and response tracing
- `--tokens`: show token usage
- `--resume`: resume the latest workspace session
- `--session <id>`: resume a specific session

Inside the REPL, use `/help` for commands such as `/ask`, `/todo`, `/model`,
`/skills`, `/mcp`, `/resume`, `/settings`, `/tracing`, and `/tokens`.

`/ask <question>` runs in read-only mode. Tool execution in normal turns is
confined to the selected workspace.

### Single-turn mode

Run one natural-language task:

```bash
.build/debug/perch run "Inspect this workspace and summarize the project"
```

Use a read-only question:

```bash
.build/debug/perch run "/ask What is this project?"
```

Add model and workspace options as needed:

```bash
.build/debug/perch run --workspace /path/to/project --model mock-local "Explain the current workspace"
```

## Project Layout

```text
Sources/
  PerchCLI/       CLI entry point, REPL, terminal UI, and slash commands
  PerchCore/      Agent loop, tools, model clients, safety, sessions, and MCP
Tests/
  PerchCoreTests/ PerchCore unit and integration tests
  PerchTests/     CLI and harness tests
Package.swift     Swift package and executable/library targets
```

## Testing

```bash
swift test
```

Swift sources use the repository's `.swift-format` configuration. Format and
lint checks use the Swift toolchain's bundled `swift format` command:

```bash
swift format format --in-place --recursive Sources Tests
swift format lint --recursive Sources Tests
```

`swift-format` was selected instead of an additional lint dependency such as
SwiftLint because it follows the repository's single-toolchain/minimal-
dependency principles and is available consistently to Swift developers and CI.

## Security

Perch resolves workspace paths, rejects traversal and protected targets, and
checks symlinks and file descriptors before file operations. Shell execution uses
the OS-specific sandbox provider when available; Linux uses Bubblewrap and
macOS uses Seatbelt.

Project-scoped MCP configurations require explicit trust before their servers
are started.

## Architecture

For the one-page implementation guide, see [Architecture](docs/architecture.md).
For reproducible local traces, see [Trace Examples](docs/trace-examples.md).

## Teaching and Maintenance Status

This repository is maintained as a **teaching and reference product** for
learning agent-harness architecture, tool safety, provider adaptation, tracing,
and local session behavior. It may be forked and studied, but the project is no
longer under active maintenance. It is no longer receiving planned feature work,
regular releases, or proactive bug-fix commitments.

The included mock-local provider requires no API key and is sufficient for
working through the documented traces.

## License

MIT License. Copyright (c) 2026 Joe Jiang.
