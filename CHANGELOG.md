# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Interactive terminal REPL and single-turn agent execution.
- Four core tools: `read`, `write`, `edit`, and `bash`.
- OpenAI-compatible, Anthropic, Gemini, and mock model providers.
- Session persistence and conversation resume support.
- Todo planning, tracing, model selection, reasoning tiers, and token usage reporting.
- Lazy-loaded skills, workspace `AGENTS.md` context, MCP client support, and file attachments.
- macOS Seatbelt and Linux Bubblewrap sandbox providers.
- Linux and macOS GitHub Actions builds and tests.

### Changed

- Centralized CLI rendering and slash-command dispatch through shared components.
- Standardized tool and model interfaces for the Swift 6 concurrency model.
- Relocated per-workspace persistence outside the workspace.
- Improved terminal rendering, input history, cursor handling, and command menus.
- Added Swift formatting and lint checks to continuous integration.

### Fixed

- Hardened workspace path resolution, sandbox isolation, and tool execution safety.
- Prevented BashTool hangs and pipe descriptor deadlocks.
- Fixed terminal layout, prompt anchoring, cursor movement, and interruption handling.
- Prevented read-only agent turns from polluting conversation history.
- Improved tool output truncation and edit diff rendering.

### Security

- Added strict workspace path confinement and dangerous-root protection.
- Added symlink, traversal, protected-target, and hard-link defenses.
- Added MCP workspace trust verification and sandboxed shell execution.

### Documentation

- Added project README and development guidelines.
- Added contribution guidelines and GitHub issue and pull request templates.

## [1.0.0-teaching]

### Added

- Added an MIT license for the teaching release.
- Added a one-page architecture guide covering the agent loop, messages, tools,
  provider payloads, MCP and skills, security, and session data flow.
- Added reproducible mock-local trace examples for tool calls, read-only mode,
  and path or sandbox rejection.

### Documentation

- Made the README a release entry point with setup, architecture, security,
  limitations, and teaching-maintenance status.
- Clarified that the project is no longer under active maintenance.
