# MagicTrack

A lightweight, native macOS trackpad power tool that turns your MacBook or Magic Trackpad into a configurable control surface — **only while you hold your chosen modifier key** (default `⌥ Option`), leaving normal trackpad behavior completely untouched at all other times.

## Features

- **Modifier-Gated Activation**: Zero impact on standard macOS gestures or pointer movement when the activation modifier is not held. Configurable to any modifier or combination.
- **Edge Sliders**:
  - **Left edge (1-finger slide)**: Adjust display brightness (built-in displays via `DisplayServices`, external monitors via DDC/CI).
  - **Right edge (1-finger slide)**: Adjust system audio volume via CoreAudio.
  - **Left edge (2-finger slide)**: Adjust keyboard backlight (automatically hidden on hardware without a backlit keyboard).
  - **Right edge (2-finger slide)**: Media scrub (rewind / fast-forward).
- **Top Action Row (5 or 6 Buttons)**: Configurable equal-width buttons along the top of the trackpad with separate **Tap** (primary) and **Force Press** (secondary) actions.
- **4 Corner Quick Actions**: Top-left, top-right, bottom-left, and bottom-right corner tap zones.
- **Center Gesture Pad ($P / $Q Recognizer)**: Draw shapes with one finger in the center zone to trigger actions. Ships with 12 built-in presets (circle, check mark, X, triangle, arrows, Z, S, M, L), a dry-run test pad, and custom gesture recording (3+ samples).
- **Native macOS UI & HUD**: Built with SwiftUI + AppKit for macOS 13 Ventura through macOS 26 (native Liquid Glass HUD on macOS 26 with `NSVisualEffectView` fallback on macOS 13–15).
- **Tight Security Posture**: Closed action set only — no shell execution, no AppleScript, no networking, no keyboard logging, and zero embedded entitlements.

## Requirements

- **macOS 13.0 (Ventura) or later** (tested through macOS 26)
- **Apple Silicon (`arm64`) or Intel (`x86_64`)** — universal binary
- Built-in MacBook trackpad or Apple Magic Trackpad

## Installation (DMG)

1. Download **`MagicTrack.dmg`** from the Releases page (or build it locally with `./scripts/build_dmg.sh`).
2. Open `MagicTrack.dmg` and drag **MagicTrack.app** into your **Applications** folder.
3. **First launch (unsigned / ad-hoc signed build)**:
   - Because MagicTrack is ad-hoc signed with Hardened Runtime (no Apple Developer ID notarization), macOS Gatekeeper may warn on first open.
   - Open it by **Right-clicking → Open** in Applications, or run:
     ```bash
     xattr -cr /Applications/MagicTrack.app
     open /Applications/MagicTrack.app
     ```
4. **Grant Permissions** (in MagicTrack → **Permissions**):
   - **Accessibility**: Required for window snapping (`AXUIElement`) and modifier-gated pointer suppression while sliding/drawing in zones.
   - **Post-Event Access**: Required for media keys and system shortcuts.
   - *(Note: If you rebuild from source with ad-hoc signing, macOS resets Accessibility trust for the new signature; toggle MagicTrack off/on in System Settings → Privacy & Security → Accessibility or run `tccutil reset Accessibility io.magictrack.MagicTrack`.)*

## Building from Source

MagicTrack builds with **macOS Command Line Tools only** — **no Xcode required**.

```bash
# 1. Run the full test suite (207 tests)
./scripts/test.sh

# 2. Build universal signed app bundle -> dist/MagicTrack.app
./scripts/build_app.sh

# 3. Package into a drag-to-Applications DMG -> dist/MagicTrack.dmg
./scripts/build_dmg.sh

# 4. Run the automated security audit against source and built bundle
./scripts/security_audit.sh --require-app
```

> **Note:** If you have a Developer ID certificate, you can sign with it by setting `MAGICTRACK_SIGN_IDENTITY="Developer ID Application: ..."` before running `./scripts/build_app.sh` or `./scripts/build_dmg.sh`.

## Architecture

- `Sources/MagicTrackCore` — Pure Swift geometry, zone layout, gesture engine, `$P`/`$Q` recognizer, config persistence, and rate limiting (zero AppKit/IOKit dependencies).
- `Sources/MagicTrackPlatform` — macOS multitouch bridge, pointer suppression, brightness/DDC, CoreAudio volume, keyboard backlight, window management, media keys, Shortcuts runner, and HUD presenter.
- `Sources/MagicTrack` — SwiftUI + AppKit UI, settings views, and live touch preview.
- `Tests/` — 207 automated unit, replay, coverage, and security tests via `MagicTrackTestRunner`.
- `docs/SPEC.md` — Full product specification.
- `docs/THREAT_MODEL.md` — Security threat model and invariants.

## Privacy & Security

MagicTrack is strictly local and offline:
- **Zero networking**: No sockets, no HTTP requests, no analytics, no telemetry.
- **No arbitrary code execution**: Closed `ActionKind` enum only — no shell commands, no AppleScript, no `NSTask`/`Process` except `/usr/bin/shortcuts` invoked directly with an `argv` array validated against `shortcuts list`.
- **No keylogging**: Pointer suppression event taps only inspect mouse/scroll events and modifier flags — never keyboard key-down/key-up events.
- **Minimal privileges**: Hardened Runtime enabled with zero entitlements.

See [SECURITY.md](SECURITY.md) and [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md) for details.

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.

## License

Released under the [MIT License](LICENSE).
