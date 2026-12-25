# Contributing to MagicTrack

Thanks for your interest in contributing to MagicTrack!

## Development Setup

- **macOS 13.0+** with Swift Command Line Tools installed (`xcode-select --install`). Xcode is not required.
- Build artifacts are placed in `.build.nosync/` (gitignored) to prevent cloud-sync churn if your checkout lives in a synced directory.

## Build, Test & Audit Workflow

Before opening a pull request, make sure all verification gates pass cleanly:

```bash
# Strict compile with warnings as errors
swift build --scratch-path .build.nosync/dev -Xswiftc -warnings-as-errors

# Run the full test suite
MAGICTRACK_SCRATCH=.build.nosync/dev ./scripts/test.sh

# Build the universal signed .app bundle
./scripts/build_app.sh

# Run the security audit against source and built bundle
./scripts/security_audit.sh --require-app
```

## Engineering & Security Guidelines

- **Keep `MagicTrackCore` pure**: Do not import `AppKit`, `IOKit`, or `CoreGraphics` into `MagicTrackCore`. Put all platform bridges behind protocols in `MagicTrackPlatform` so core logic stays 100% unit-testable.
- **Preserve macOS 13–26 compatibility**: Gate newer APIs with `#available` / `@available`.
- **Respect the security invariants**:
  - Do not add networking, telemetry, or update-check HTTP calls.
  - Do not add shell execution, AppleScript, or arbitrary command actions — keep `ActionKind` a closed, auditable enum.
  - Do not capture keyboard events in `PointerSuppressor`.
  - Keep `scripts/security_audit.sh --require-app` passing with `0 failure(s)`.
- **Test your changes**: Add unit or replay tests in `Tests/` for bug fixes and new core behavior.
