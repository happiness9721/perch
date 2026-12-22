# Contributing to perch

Thank you for helping improve perch. This project is a Swift 6 agent harness with
strict workspace confinement and minimal dependencies.

## Before You Start

Read `AGENTS.md` before making changes. It is the repository's source of truth for
architecture, security requirements, testing, and implementation standards.

## Development Environment

Requirements:

- Swift 6.0 or later
- macOS 13 or later, or Linux
- SQLite development libraries on Linux (`libsqlite3-dev`)

Resolve dependencies and build:

```bash
swift package resolve
swift build
```

Run perch locally with the debug executable:

```bash
.build/debug/perch interactive
```

The package has two test targets: `PerchCoreTests` and `PerchTests`.

## Development Workflow

Use test-driven development:

1. Add or update a Swift Testing (`@Test`, `#expect`) test for the behavior or
   security boundary.
2. Run the focused test and confirm it fails before the implementation.
3. Implement the smallest focused change.
4. Format the changed Swift sources and run the relevant tests.
5. Run the full test suite and formatting lint before submitting.

Security behavior is part of correctness. Test workspace traversal, symlink escape,
hardlink escape, and protected targets before happy-path behavior.

## Testing and Formatting

Run the complete suite:

```bash
swift test
```

Format Swift sources and tests:

```bash
swift format format --in-place --recursive Sources Tests
swift format lint --recursive Sources Tests
```

CI runs build, formatting lint, and tests on macOS 14 and Ubuntu 24.04.
Commands inside this harness use the workspace sandbox; pass
`--disable-sandbox` for SwiftPM commands when working inside perch.

## Pull Requests

- Keep changes small and focused.
- Follow existing package layout and public API conventions.
- Use Swift standard-library and Foundation solutions before adding dependencies.
- Do not weaken workspace confinement or protected-target checks.
- Update documentation and tests when behavior changes.
- Include evidence that the relevant tests and formatting checks pass.

Report security-sensitive vulnerabilities privately instead of opening a public
issue.
