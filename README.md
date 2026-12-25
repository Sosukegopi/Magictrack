# MagicTrack

**Unlock your MacBook's trackpad — without ever changing how it normally works.**

MagicTrack is a free, open-source macOS power tool that transforms your trackpad into a precision control surface **only while you hold your chosen modifier key** (default `⌥ Option`). Release the key and macOS behaves 100% natively.

> **Built 100% natively in Swift for macOS.** Zero bloat, zero background lag, negligible battery impact.  
> **FOSS (Free and Open Source).** No telemetry, no phone-home, 100% local processing.

---

## What Makes MagicTrack Different

Instead of replicating basic paid trackpad utilities, MagicTrack reimagines the trackpad surface as a layered, modifier-gated instrument:

- **Center-Pad Freeform Gesture Drawing ($P / $Q Recognizer)** — Draw shapes anywhere in the center of your trackpad to trigger actions. Ships with **12 built-in presets** (circle, check mark, X, triangle, arrows, Z, S, M, L), **3-sample custom gesture recording**, and an interactive **Dry-Run Test Pad** to tune match confidence before going live.
- **Dual-Layer Edge Sliders (1-Finger & 2-Finger)** — Slide the **left edge** with 1 finger for display brightness (built-in displays via `DisplayServices` **plus external monitors via native Apple Silicon & Intel DDC/CI**) and 2 fingers for keyboard backlight. Slide the **right edge** with 1 finger for CoreAudio volume and 2 fingers for media scrubbing (rewind / fast-forward).
- **Tap + Force Press Top Action Row** — 5 or 6 equal-width top buttons, each supporting **two distinct actions**: a light **Tap** (primary) and a **Force Press / deep click** (secondary).
- **4 Corner Quick Actions + Interactive Zone Map** — Dedicated top-left, top-right, bottom-left, and bottom-right corner actions (window snapping, Mission Control, screenshots, app switching, Shortcuts, and more) with **live touch visualization** and **drag-to-resize zone boundaries**.
- **Modifier-Gated Zero Interference** — Everything stays completely dormant until your activation modifier is held, so standard scrolling, pinch-to-zoom, and macOS multi-finger gestures are never delayed or hijacked.
- **Native macOS 26 Liquid Glass HUD** — Adaptive on-screen feedback using native `NSGlassEffectView` on macOS 26 with a clean `NSVisualEffectView` fallback on macOS 13–15.

---

## Performance First

> *"Built 100% natively in Swift for macOS. Zero bloat, zero background lag, negligible battery impact."*

- **~8 MB universal app** (`arm64` + `x86_64`) with zero Electron, zero webviews, and zero third-party runtime bloat.
- **Zero MainActor work when idle** — multitouch frames are filtered off the main thread in a lock-free/low-overhead pipeline, keeping idle CPU around **~0.3%**.
- **Automatic UI pause** — live touch previews automatically suspend whenever the settings window is closed, hidden, or minimized.
- **Non-blocking hardware control** — external DDC/CI writes and config persistence run asynchronously on dedicated queues so pointer tracking never stutters.

---

## Privacy & Security (FOSS)

> *"FOSS (Free and Open Source). No telemetry, no phone-home, 100% local processing."*

MagicTrack is engineered from the ground up with a minimal-privilege, offline-only security posture:

- **Zero networking** — no sockets, no HTTP calls, no analytics, no crash reporters, no update pings.
- **Zero arbitrary code execution** — closed `ActionKind` enum only. No shell commands, no AppleScript, and no `Process`/`NSTask` usage anywhere except `/usr/bin/shortcuts` invoked directly with an `argv` array validated against `shortcuts list`.
- **Zero keylogging** — pointer suppression event taps inspect only mouse/scroll events and modifier flags — never keyboard keystrokes.
- **Minimal privileges** — Hardened Runtime enabled with **zero embedded entitlements**.
- **Automated security gate** — every release build is verified by `./scripts/security_audit.sh --require-app`.

Read the full security architecture in [SECURITY.md](SECURITY.md) and [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md).

---

## Requirements

- **macOS 13.0 (Ventura) or later** (supports macOS 13 through macOS 26)
- **Apple Silicon (`arm64`) or Intel (`x86_64`)** — universal binary
- Built-in MacBook trackpad or Apple Magic Trackpad

## Installation (DMG)

1. Download **`MagicTrack.dmg`** from the [Releases](https://github.com/Sosukegopi/Magictrack/releases) page (or build it locally with `./scripts/build_dmg.sh`).
2. Open `MagicTrack.dmg` and drag **MagicTrack.app** into **Applications**.
3. **First launch (ad-hoc signed build)**:
   - Because MagicTrack is ad-hoc signed with Hardened Runtime (no paid Apple Developer ID notarization), macOS Gatekeeper may show a warning on first launch.
   - **Right-click → Open** in Applications, or run:
     ```bash
     xattr -cr /Applications/MagicTrack.app
     open /Applications/MagicTrack.app
     ```
4. **Grant Permissions** (in MagicTrack → **Permissions**):
   - **Accessibility**: Required for window snapping (`AXUIElement`) and modifier-gated pointer suppression while sliding/drawing in zones.
   - **Post-Event Access**: Required for media keys and system shortcuts.
   - *(Note: If you rebuild locally with ad-hoc signing, macOS resets Accessibility trust for the new signature; re-toggle MagicTrack in System Settings → Privacy & Security → Accessibility or run `tccutil reset Accessibility io.magictrack.MagicTrack`.)*

## Building from Source

Builds with **macOS Command Line Tools only** — **no Xcode required**.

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

> **Tip:** To sign with your own Developer ID certificate, set `MAGICTRACK_SIGN_IDENTITY="Developer ID Application: ..."` before running `./scripts/build_app.sh` or `./scripts/build_dmg.sh`.

## Architecture

- `Sources/MagicTrackCore` — Pure Swift geometry, zone layout, gesture engine, `$P`/`$Q` recognizer, config store, and rate limiter (zero AppKit/IOKit dependencies).
- `Sources/MagicTrackPlatform` — macOS multitouch bridge, pointer suppression, brightness/DDC, CoreAudio volume, keyboard backlight, window management, media keys, Shortcuts runner, and HUD presenter.
- `Sources/MagicTrack` — Native SwiftUI + AppKit UI, interactive zone editor, and live touch preview.
- `Tests/` — 207 automated unit, replay, coverage, and security tests via `MagicTrackTestRunner`.
- `docs/SPEC.md` — Full product specification.
- `docs/THREAT_MODEL.md` — Security threat model and invariants.

## Contributing

Contributions are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, test commands, and security invariants.

## License

Released under the [MIT License](LICENSE).
