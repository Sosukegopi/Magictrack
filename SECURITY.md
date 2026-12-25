# Security Policy

## Security Architecture

MagicTrack is designed with a minimal-privilege, offline-first security posture:

- **Zero networking**: No network sockets, URL requests, or telemetry.
- **Zero embedded entitlements**: Signed with Hardened Runtime (`--options runtime`) and no entitlements.
- **Closed action surface**: Only predefined `ActionKind` variants are supported. No shell execution, no AppleScript, and no arbitrary command invocation.
- **Safe Shortcuts execution**: `/usr/bin/shortcuts` is invoked directly via `Process` with an `argv` array (no shell), and shortcut names are validated against `shortcuts list`.
- **No keyboard event capture**: Event taps in `PointerSuppressor` inspect only mouse/scroll events and modifier flags — never keystrokes.
- **Automated enforcement**: Every release build is verified by `./scripts/security_audit.sh --require-app`.

For full details, see [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md).

## Reporting a Vulnerability

If you discover a security vulnerability in MagicTrack, please **do not** open a public GitHub issue with exploit details. Instead, use GitHub's **Private Vulnerability Reporting** feature on the repository (Security → Advisories → Report a vulnerability) so the maintainers can investigate and publish a fix before disclosure.
