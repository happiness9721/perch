# Dependency Audit

Audit date: 2026-12-22

## Summary

Perch has one direct third-party package dependency:

| Package | Manifest requirement | Resolved version | Latest stable | Assessment |
| --- | --- | --- | --- | --- |
| `apple/swift-argument-parser` | `from: "1.3.0"` | `1.8.2` | `1.8.2` | No upgrade is required |

The lockfile is current.  The manifest still permits older compatible releases, but the resolved dependency is already at the latest stable release listed by upstream.

## Security review

No GitHub reviewed security advisory was identified for `apple/swift-argument-parser` in the GitHub Advisory Database search.  This is a negative search result, not evidence that a future or privately disclosed vulnerability does not exist.

Continue to use the Swift Package Manager lockfile and periodically recheck upstream releases and the GitHub Advisory Database before dependency updates.

## Upgrade recommendation

- **Immediate action:** None. Keep `1.8.2` in `Package.resolved`.
- **Next maintenance change:** Consider raising the manifest minimum from `1.3.0` to `1.8.2` so a clean resolution documents the supported baseline rather than silently relying on an older semantically compatible release.
- **Test gate:** After the minimum is raised, run `swift package resolve --disable-sandbox`, `swift build --disable-sandbox`, and `swift test --disable-sandbox`.
- **Cadence:** Recheck quarterly and when a security advisory or upstream release is published.

ArgumentParser `1.8.2` is a compatibility and build-quality release: its published fixes concern Fish completion scripts and an explicit `Int32` cast on Windows.  It does not appear to describe a security fix.

## Sources

- Project manifest: [`Package.swift`](Package.swift)
- Resolved dependency lock: [`Package.resolved`](Package.resolved)
- Upstream latest release:
  [ArgumentParser 1.8.2](https://github.com/apple/swift-argument-parser/releases/tag/1.8.2)
- Upstream release metadata:
  [GitHub Releases API](https://api.github.com/repos/apple/swift-argument-parser/releases/latest)
- Upstream tags:
  [GitHub Tags API](https://api.github.com/repos/apple/swift-argument-parser/tags?per_page=10)
- Security database:
  [GitHub Advisory Database search for swift-argument-parser](https://github.com/advisories?query=swift-argument-parser)
