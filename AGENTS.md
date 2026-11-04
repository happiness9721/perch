# AGENTS.md — Perch Development & Collaboration Guidelines

> **Project**: `perch`
> **Core Role**: Minimalist, zero-overhead, security-boundary-centric Swift Agent Harness CLI.

---

## 1. Vision & Purpose

Granting unrestricted local machine permissions to autonomous agents is a critical security vulnerability. `perch` provides an ultra-lightweight, predictable, and strictly sandboxed Tool Execution Harness.

### Core Principles
1. **Minimalism**: Exactly 4 core tools (`read`, `write`, `edit`, `bash`). No bloated abstractions.
2. **Zero-Trust Path Defense**: Confine all agent file and shell operations strictly within the designated Workspace.
3. **Minimal Dependencies**: Maximize Swift Standard Library & Foundation to minimize supply chain attack surface.

### Core Tools
| Tool | Description | Security Constraints |
| :--- | :--- | :--- |
| `read` | Read file contents (full or line range) | Strictly deny reading outside Workspace |
| `write` | Write or overwrite file (auto-creates parent dirs) | Strictly deny writing outside Workspace |
| `edit` | Exact string search and replace | Strictly deny modifying outside Workspace or protected targets |
| `bash` | Execute shell command (captures stdout/stderr/code) | Working directory locked to Workspace; OS sandbox applied |

---

## 2. Tech Stack & Dependencies

### 2.1 Stack
- **Language**: Swift 6.0+ (strict concurrency and type safety)
- **Package Manager**: Swift Package Manager (SPM)
- **Testing**: Swift Testing (`import Testing`, `@Test`, `#expect`) preferred; `XCTest` when necessary
- **Code Style**: Strictly follow [`.swift-format`](.swift-format) (2-space indent, 100-char line width, sorted imports). Enforced via `swift format`.

### 2.2 Dependency Rules (Phase 1)
- **Sole external dependency**: [`apple/swift-argument-parser`](https://github.com/apple/swift-argument-parser) for type-safe CLI interfaces.
- **Standard Library first**: All file I/O, process execution (`Process`/`Pipe`), and path normalization must use Swift Standard Library and `Foundation`.
- **No extra dependencies**: Third-party file watchers, shell wrappers, JSON parsers, or networking libraries are strictly prohibited.

---

## 3. Security Red Lines

**Security checks must precede all I/O operations and process executions.** Any attempt to escape the Workspace boundary must immediately fail-closed and return an explicit `SecurityError`.

### 3.1 Path Traversal Defense
- Prohibit `..`, multi-slash sequences, or relative escapes.
- Canonicalize all paths via `resolvingSymlinksInPath()`. Verify the absolute path prefix strictly matches `Workspace.standardizedFileURL.path`.

### 3.2 Symlink Attack Defense
- Resolve symlinks (`realpath` / `resolvingSymlinksInPath`) before any read, write, or traversal.
- Reject symlinks pointing outside Workspace.
- Prohibit writes if the target path is or resolves through an external symlink.

### 3.3 Dangerous Root Shield
- Reject setting system roots (`/`, `/etc`, `/var`, `/private`, `/System`, `/usr`) or user home (`$HOME`) as Workspace.
- Keeping Workspace in project subdirectories naturally keeps sensitive user credentials (e.g. `~/.ssh`, `~/.kube`) outside the boundary.

### 3.4 OS-Level Process Sandbox (`SandboxProvider`)
- Wrap shell execution in unprivileged OS sandboxes:
  - **macOS**: Built-in `/usr/bin/sandbox-exec` (Seatbelt Profile) dynamically locks write permissions to Workspace; all system directories are read-only.
  - **Linux**: `bwrap` (Bubblewrap) unprivileged container with `--ro-bind /` and read-write Workspace mount.
  - **Fallback**: Process-level containment (lock `currentDirectoryURL`, sanitize environment variables).
- **Nested Sandbox Notice**:
  - macOS kernel rejects nested `sandbox-exec` calls (`sandbox_apply: Operation not permitted`).
  - Tools with internal sandboxes (e.g. SwiftPM, Bazel, Chromium) executed inside the harness must disable their internal sandboxes (e.g. `swift build --disable-sandbox`, `swift test --disable-sandbox`, `bazel --spawn_strategy=local`).
  - `BashTool` returns structured diagnostic hints when `sandbox_apply` fails.
- Enforce command timeouts and output buffer size limits against DoS.

---

## 4. Architecture

```
Sources/
├── PerchCLI/                 # CLI Executable Target (binary: perch)
│   ├── UI/                   # Terminal styling and TUI components
│   │   ├── TerminalStyle.swift
│   │   └── PerchTheme.swift
│   └── PerchCommand.swift    # CLI Entrypoint (interactive, single-run, commands)
└── PerchCore/                # Core domain logic and tool library
    ├── Core/
    │   ├── AgentTool.swift       # Tool protocol and interface
    │   ├── ToolResult.swift      # Execution result encapsulation
    │   ├── ToolContext.swift     # Execution context (workspace URL, sandbox)
    │   └── ToolRegistry.swift    # Tool registry and dispatcher
    ├── Model/
    │   ├── AgentSettings.swift   # User preferences & harness settings (settings.json)
    │   ├── ToolCall.swift        # Tool call model
    │   ├── ChatMessage.swift     # Conversation message structure
    │   ├── ModelResponse.swift   # Model response type
    │   ├── LLMClient.swift       # LLM Client protocol
    │   └── MockLocalModel.swift  # Local testing mock model
    ├── Agent/
    │   └── AgentLoop.swift       # Agent loop & tool calling runner
    ├── Safety/
    │   ├── SafePathResolver.swift              # Canonical path resolver & symlink validator
    │   ├── SecurityError.swift                 # Security violation error definitions
    │   ├── SandboxProvider.swift               # Cross-platform sandbox protocol & factory
    │   ├── SandboxedCommand.swift              # Sandboxed command model
    │   ├── MacOSSeatbeltSandboxProvider.swift   # macOS Seatbelt (sandbox-exec)
    │   ├── LinuxBubblewrapSandboxProvider.swift # Linux Bubblewrap (bwrap)
    │   └── PassthroughSandboxProvider.swift    # Fallback sandbox
    └── Tools/
        ├── ReadTool.swift        # Read file
        ├── WriteTool.swift       # Write file
        ├── EditTool.swift        # Edit / replace in file
        └── BashTool.swift        # Run sandboxed shell command
```

### Core Tool Interface
```swift
public protocol AgentTool: Sendable {
  var name: String { get }
  var description: String { get }
  func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult
}
```

---

## 5. TDD Workflow

Development strictly follows **Test-Driven Development (TDD)**:

### 5.1 Red-Green-Refactor
1. **Red**: Write test cases for new features or security boundaries. Run `swift test` and ensure tests fail as expected.
2. **Green**: Write minimal implementation code to pass tests. Re-run `swift test`.
3. **Refactor**: Clean code, eliminate redundancy, and format via `swift format format --in-place --recursive Sources Tests`. Keep tests green.

### 5.2 Testing Rules
- **Security boundaries first**: Test path traversal, symlink escape, and forbidden targets before happy paths.
- **Isolated test environments**: Each test must use an isolated temp directory (`FileManager.default.temporaryDirectory`) and clean up in `defer`.

### 5.3 Essential Commands

```bash
# Resolve dependencies
swift package resolve

# Build debug binary (pass --disable-sandbox when inside Perch harness)
swift build --disable-sandbox

# Run all test suites
swift test --disable-sandbox

# Run specific tests
swift test --disable-sandbox --filter SafePathResolverTests

# Build release binary
swift build -c release --disable-sandbox

# Code formatting and linting
swift format format --in-place --recursive Sources Tests
swift format lint --recursive Sources Tests
```

---

## 6. Error Handling & Output Norms

- Distinguish operational errors (e.g. file not found) from security violations (e.g. boundary escape).
- Never silently ignore I/O errors or path validation failures.
- CLI must emit structured, LLM-friendly error messages indicating failure causes and boundary violations.
