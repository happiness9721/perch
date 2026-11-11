# AGENTS.md — Perch Development & Collaboration Guidelines

> **Project**: `perch`
> **Core Role**: Minimalist, zero-overhead, security-boundary-centric Swift Agent Harness CLI.

---

## 1. Vision & Purpose

Granting unrestricted local machine permissions to autonomous agents is a critical security vulnerability. `perch` provides an ultra-lightweight, predictable, and strictly sandboxed Tool Execution Harness.

### Core Principles
1. **Minimalism**: 4 built-in core tools (`read`, `write`, `edit`, `bash`) plus optional, security-gated MCP tools (`MCPToolProxy`) and lazy-loaded Skills (`skill://<name>`). No bloated abstractions.
2. **Zero-Trust Path Defense**: Confine all agent file, skill, and shell operations strictly within the designated Workspace.
3. **Minimal Dependencies**: Maximize Swift Standard Library & Foundation (plus system `SQLite3`) to minimize supply chain attack surface.

### Core Tools
| Tool | Description | Security Constraints |
| :--- | :--- | :--- |
| `read` | Read file contents (full or line range) or `skill://<name>` | Strictly deny reading outside Workspace; `O_NOFOLLOW`, hardlink (`st_nlink == 1`) & regular-file checks; auto-redact `.env` secrets & PEM private keys. **MANDATORY**: Call `read(path: "skill://write-swift")` before any Swift code creation, modification, or review |
| `write` | Write or overwrite file (auto-creates parent dirs) | Strictly deny writing outside Workspace or to protected targets; atomic `O_CREAT \| O_EXCL` temp file + `rename` |
| `edit` | Exact string search and replace | Strictly deny modifying outside Workspace or protected targets |
| `bash` | Execute shell command (captures stdout/stderr/code) | Working directory locked to Workspace; OS sandbox applied; prohibited in `/ask` read-only mode |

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

### 2.3 Mandatory Skills & Quality Standards (`skills-lock.json`)
- **Compulsory `write-swift` Skill Loading**:
  - The project locks and tracks skills via [`skills-lock.json`](skills-lock.json), specifically locking `write-swift` (`.agents/skills/write-swift/SKILL.md`).
  - **MANDATORY FOR ALL SWIFT WORK**: Before writing, modifying, creating, or refactoring ANY Swift file (`*.swift`), you MUST first use the `read` tool to load `skill://write-swift` (`read(path: "skill://write-swift")`). Never skip this step.
  - All Swift implementation must strictly follow the patterns in `write-swift`: Swift 6 data-race safety, approachable concurrency (`@Sendable`, actors, task groups), value-type modeling, modern Swift Testing (`@Test`, `#expect`), and explicit API design.

### 2.4 Code Smell Prevention Guidelines
- **Zero Force Unwraps (`!`) & Force Casts (`as!`, `try!`)**:
  Prohibit force unwrapping optionals (`val!`), force try (`try!`), or force cast (`as!`). Always use `guard let`, `if let`, optional chaining (`?.`), or nil-coalescing (`??`).
- **No Monolithic Methods (Long Method Smell)**:
  Methods must remain focused and cohesive (typically under 50~80 lines). Avoid sprawling procedural routines.
- **Open/Closed Principle & Design Patterns**:
  When dispatching or branching logic grows with new commands, tools, or providers, do not pile on `if / else if` statements. Refactor into appropriate design patterns (e.g. **Command Pattern**, **Chain of Responsibility**, or **Strategy Pattern**).
- **Zero Code Duplication (DRY)**:
  Unified logic (e.g. command dispatching, formatting, sanitization) must be shared across interactive REPL, non-interactive pipe modes, and CLI commands. Never copy-paste execution branches.
- **Value Types & Immutability First**:
  Default to immutable `struct` and `enum` with `let`. Avoid reference types (`class`) unless explicit object identity, shared mutable state, or deinit lifecycle is required.

---

## 3. Security Red Lines

**Security checks must precede all I/O operations and process executions.** Any attempt to escape the Workspace boundary must immediately fail-closed and return an explicit `SecurityError`.

### 3.1 Path Traversal & Protected Target Defense
- Prohibit `..`, multi-slash sequences, or relative escapes.
- Canonicalize all paths via `resolvingSymlinksInPath()`. Verify the absolute path prefix strictly matches `Workspace.standardizedFileURL.path`.
- Block agent modifications to sensitive workspace control paths (`.git/hooks`, `.git/config`, `.vscode`, `.idea`, `.github`, `.husky`, `.envrc`, `.perch`, `.agents`, `.agent`, `.mcp.json`, `.claude`, `.cursor`).

### 3.2 Symlink, Hardlink & TOCTOU Defense
- Resolve symlinks (`realpath` / `resolvingSymlinksInPath`) before any read, write, or traversal.
- Reject symlinks pointing outside Workspace, and prohibit writes if any component of the target path is or resolves through an external symlink.
- Enforce `O_NOFOLLOW`, regular-file verification (`S_IFREG`), and hardlink count checks (`st_nlink == 1`) at file-descriptor open time to prevent TOCTOU race conditions and hardlink escapes.
- Automatically redact secret values when reading `.env*` files or PEM private key blocks (`ReadTool`).

### 3.3 Dangerous Root Shield
- Reject setting system roots (`/`, `/etc`, `/var`, `/private`, `/System`, `/usr`) or user home (`$HOME`) as Workspace.
- Keeping Workspace in project subdirectories naturally keeps sensitive user credentials (e.g. `~/.ssh`, `~/.kube`) outside the boundary.

### 3.4 OS-Level Process Sandbox (`SandboxProvider`) & MCP Gatekeeper
- Wrap shell execution in unprivileged OS sandboxes:
  - **macOS**: Built-in `/usr/bin/sandbox-exec` (Seatbelt Profile) dynamically locks write permissions to Workspace and blocks sensitive host paths; system directories remain read-only.
  - **Linux**: `bwrap` (Bubblewrap) unprivileged container with `--ro-bind /` and read-write Workspace mount.
  - **Fallback**: Process-level containment (lock `currentDirectoryURL`, sanitize environment variables).
- **Nested Sandbox Notice**:
  - macOS kernel rejects nested `sandbox-exec` calls (`sandbox_apply: Operation not permitted`).
  - Tools with internal sandboxes (e.g. SwiftPM, Bazel, Chromium) executed inside the harness must disable their internal sandboxes (e.g. `swift build --disable-sandbox`, `swift test --disable-sandbox`, `bazel --spawn_strategy=local`).
  - `BashTool` returns structured diagnostic hints when `sandbox_apply` fails.
- Enforce command timeouts, full descendant process-tree termination (`SIGTERM` -> `SIGKILL`), and non-blocking output buffer size limits against DoS.
- **MCP Security**: Project-scoped `.mcp.json` files require explicit user trust verified by SHA-256 fingerprint (`MCPTrustStore`), and `MCPToolProxy` inspects path-like arguments with `SafePathResolver` before forwarding calls to external MCP servers.

---

## 4. Architecture

```
Sources/
├── PerchCLI/                 # CLI Executable Target (binary: perch)
│   ├── Core/                 # Shared CLI rendering & orchestration helpers (AgentEventRenderer)
│   ├── UI/                   # Terminal styling, ANSI formatting, and interactive TUI screens
│   └── *.swift               # CLI entrypoint, REPL session state, and slash command dispatcher
└── PerchCore/                # Core domain logic and tool library
    ├── Agent/                # AgentLoop (turn execution, timeout retry, read-only enforcement)
    ├── Core/                 # AgentTool protocol, ToolRegistry, ToolContext, SoundPlayer
    ├── MCP/                  # JSON-RPC 2.0 MCP client, stdio transport, trust store
    ├── Model/                # LLM clients (OpenAI, Anthropic, Gemini, Mock), settings, attachments
    ├── Resources/            # Localized .lproj/Localizable.strings resources
    ├── Safety/               # OS sandbox providers (Seatbelt, Bubblewrap), SafePathResolver
    ├── Session/              # SQLite-backed conversation session database & persistence
    ├── Skills/               # Skill index scanner, YAML parser, AGENTS.md context loader
    ├── Todo/                 # SQLite-backed task planning & clarification todo database
    ├── Tools/                # Core tool implementations (ReadTool, WriteTool, EditTool, BashTool)
    └── Tracing/              # Structured JSONL trace logger, debug logger, HTML trace viewer
```

### Core Tool Interface
```swift
public protocol AgentTool: Sendable {
  var name: String { get }
  var description: String { get }
  var parametersSchema: [String: Any]? { get }
  var isReadOnlySafe: Bool { get }
  func execute(arguments: [String: Any], context: ToolContext) async throws -> ToolResult
}
```

---

## 5. TDD Workflow

Development strictly follows **Test-Driven Development (TDD)** and modern Swift standards. Always ensure `read(path: "skill://write-swift")` has been executed before planning or writing Swift implementations:

### 5.1 Red-Green-Refactor
1. **Red**: Load `skill://write-swift`. Write test cases using Swift Testing (`@Test`, `#expect`) for new features or security boundaries. Run `swift test` and ensure tests fail as expected.
2. **Green**: Write minimal implementation code to pass tests complying with Swift 6 strict concurrency. Re-run `swift test`.
3. **Refactor**: Clean code, eliminate redundancy, and format via `swift format format --in-place --recursive Sources Tests`. Keep tests green.

### 5.2 Testing Rules
- **Security boundaries first**: Test path traversal, symlink escape, and forbidden targets before happy paths.
- **Isolated test environments**: Each test must use an isolated temp directory (`FileManager.default.temporaryDirectory`) and clean up in `defer`.

### 5.3 Essential Commands

```bash
# Install locked skills for this repository (first-time clone)
npx skills experimental_install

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
