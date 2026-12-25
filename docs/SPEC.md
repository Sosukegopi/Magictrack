# MagicTrack Specification

## Context and decisions (the user has approved all of these)
- **Toolchain:** Built with Swift Package Manager using macOS Command Line Tools (no Xcode required).
- **Build & venv directories:** Use `.build.nosync/` and `.venv.nosync/` (both gitignored) to avoid cloud-sync churn when developing inside synced folders.
- **Activation:** zones only work while a modifier is held. The default is ⌥ Option, and it can be changed in Settings to any modifier or combination. With no modifier held, the app must change nothing: all events pass through untouched.
- **OS support:** macOS 13 Ventura through 26. SPM `platforms: [.macOS(.v13)]`. Gate newer APIs with `@available`/`#available`. Build a universal binary (arm64 + x86_64). If `--arch arm64 --arch x86_64` fails with the CLT, build each arch and `lipo` them together.
- **Distribution:** personal / direct download, not sandboxed, ad-hoc signed with hardened runtime: `codesign --force --options runtime --entitlements ... -s -`. Use no entitlements unless one is proven necessary.
- **Build system:** Swift Package Manager plus `scripts/build_app.sh`, which assembles `MagicTrack.app` (Info.plist with bundle id `io.magictrack.MagicTrack`, LSMinimumSystemVersion 13.0, NSAccessibility usage text), signs it, and writes it to `dist/`.
- **Trackpad layout** (normalized 0..1 coordinates; all sizes configurable, with defaults):
  - Left edge strip, 12% wide: 1-finger vertical slide changes display brightness.
  - Right edge strip, 12% wide: 1-finger vertical slide changes system volume.
  - Top row, 18% tall, between the strips: N buttons, 5 or 6 (default 6), equal width. A tap is the primary action; a force press (deep click) is the secondary action.
  - Four corner squares (edge width × row height, plus matching bottom corners): tap triggers a configurable quick action. The edge strips exclude the corners.
  - Center (the remainder): 1-finger draw, recognized as a gesture and mapped to an action.
  - Two-finger slide on the left edge: keyboard backlight (best effort; hide it if unsupported). Two-finger slide on the right edge: media scrub (rewind/fast-forward key events; configurable).
- **Action types: a closed set only.** No shell or AppleScript; the user excluded them, and there must be no arbitrary code execution path.
  - Media keys: play/pause, next, previous, mute, volume up/down.
  - Launch or focus an app by bundle id, via NSWorkspace.
  - Run a Shortcuts.app shortcut: run `/usr/bin/shortcuts` with an argv array and no shell. The name must match an entry from `shortcuts list`.
  - Window actions via AXUIElement: snap left/right, maximize, center, move to the next screen.
  - System actions: lock screen, screenshot (area/full/window), Mission Control, App Exposé, Show Desktop, Spotlight. Do Not Disturb works through a user-chosen Shortcut, with guidance shown in the UI.
- **Gestures:** use the $P / $Q point-cloud recognizer. Ship built-in presets that are generated programmatically: circle, check mark, X, triangle, ←, →, ↑, ↓, Z, S, M, L. Users can record their own gesture from the trackpad (3+ samples) and give it a name and an action. Matches below a score threshold do nothing. No on-screen trail; at most a small toast with the recognized name.
- **Brightness:**
  - Built-in display: DisplayServices private symbols via `dlopen`/`dlsym`.
  - External displays: DDC/CI. On Apple Silicon use IOAVService; on Intel use IOFramebuffer I2C.
  - Fallback: brightness key events.
  - Show our own small HUD panel for slider feedback.
- **Volume:** CoreAudio, using the VirtualMainVolume / scalar property of the default output device. If the device has no volume control, fall back to volume key events.
- **Touch input:**
  - Load the private MultitouchSupport.framework **only via dlopen/dlsym** (no link-time dependency). If symbols are missing, fail gracefully and show "unsupported" in the UI.
  - The callback must do minimal work and hand frames off to a serial queue.
  - Read modifier state by polling `CGEventSource.flagsState(.combinedSessionState)` on each frame. **Never install a keyboard event tap** (no keylogger surface).
  - Pointer suppression: a `CGEventTap` limited to mouse-move, drag, scroll, click and gesture events. It swallows events only while the modifier is held AND a zone interaction is active.
  - The tap fails open: on any error, on timeout, or while the app isn't trusted, events pass through. It re-enables itself on `tapDisabledByTimeout`, and a Settings toggle turns it off.
- **App shell:** a regular Dock app with a SwiftUI `NavigationSplitView` window (works on macOS 13). It keeps running when the window closes. Sidebar sections:
  - Overview: a live trackpad map with real-time touch dots and drag handles to resize zones.
  - Activation (modifier picker, global enable switch).
  - Sliders.
  - Buttons (count 5/6; primary + force-press actions).
  - Corners.
  - Gestures (presets, record new, test pad).
  - Permissions: Accessibility status and request, plus `CGPreflightPostEventAccess`/`CGRequestPostEventAccess`.
  - General: launch at login via `SMAppService`, default off; import/export is **not** requested.
  - Diagnostics.
  - Add no menu-bar extra and no haptics; the user didn't pick them.
- **Security, which must be very tight:**
  - No networking code at all.
  - Config lives at `~/Library/Application Support/MagicTrack/config.json`. Directory 0700, file 0600, atomic writes.
  - Decoding is strict: a versioned schema, a 1 MB size cap, bounds-checked numbers, unknown action kinds rejected, bundle ids checked by regex.
  - A corrupt config is moved to `config.corrupt-<date>.json` and defaults are loaded.
  - Rate-limit and debounce actions.
  - Never persist or log touch data; use `os_log` with `.private`.
  - `scripts/security_audit.sh` must fail if it finds `URLSession|NWConnection|Socket|NSAppleScript|/bin/sh|/bin/bash|system(|popen` or any `Process` outside the single allowlisted `ShortcutsRunner.swift`, or keyboard event masks in the tap. It also checks the codesign flags of the built app.
- **Models:** authoring and design workers use `claude-opus-5-5-high` (frontier). Testing, QA and other work use `claude-sonnet-5-5-medium`.

## Package layout (SPM, tools 5.9+, strict concurrency on)
- `Sources/MagicTrackCore`: pure Swift with no private APIs and no AppKit, so it is fully unit-testable. It contains:
  - `Config` (Codable, versioned, `validate()`), `ActionKind` enum, `ZoneLayout` (hit-testing), `TouchFrame`/`Touch` value types.
  - `GestureEngine`: a state machine that turns frames plus modifier state into `EngineEvent` (sliderDelta, buttonTap, buttonForcePress, cornerTap, strokeCompleted, twoFingerSlide, interactionBegan/Ended for suppression).
  - `PointCloudRecognizer` and `PresetGestures`, `RateLimiter`, `ConfigStore` (file I/O behind a `FileSystem` protocol).
- `Sources/MagicTrackPlatform`: system adapters, each behind a protocol defined in Core:
  - `MultitouchBridge`, `ModifierMonitor`, `PointerSuppressor` (event tap), `BrightnessController` (+ `DDCController`), `VolumeController`, `KeyboardBacklightController`, `MediaKeySender`, `AppLauncher`, `ShortcutsRunner`, `WindowManager`, `SystemActions`, `PermissionsService`, `HUDPresenter`.
  - Also an `ActionDispatcher` that maps `ActionKind` to adapters.
- `Sources/MagicTrack`: the executable. AppDelegate wiring plus SwiftUI views.
- `Tests/MagicTrackCoreTests`, `Tests/MagicTrackPlatformTests`: fakes for every protocol, plus replay tests using recorded `TouchFrame` JSON fixtures in `Tests/Fixtures`.

## Test framework & build notes (probed on macOS 26.5.2 CLT, Swift 6.3.2)
- **Test framework:** Command Line Tools alone do not include Swift Testing (`import Testing`) or `XCTest`. Both failed with `no such module`.
- **Solution:** `Tests/MagicTrackTestKit` provides a tiny zero-dependency assertion harness (`TestSuite`, `TestCase`, `expect`, `expectEqual`, `expectNotEqual`, `expectApproxEqual`, `expectNil`, `expectNotNil`, `expectThrows`, `fail`, `TestRunner`). `MagicTrackCoreTests` and `MagicTrackPlatformTests` are library targets exporting `MagicTrackCoreTestSuite.allSuites()` and `MagicTrackPlatformTestSuite.allSuites()`, executed by the `MagicTrackTestRunner` executable target.
- **Running tests:** Always use `MAGICTRACK_SCRATCH=.build.nosync/<worker> ./scripts/test.sh` (pass `--coverage` for `llvm-cov report`, or `--filter <name>` to run a subset).
- **Direct `swift build` in sandbox:** Set `TMPDIR=/tmp/magictrack-tmp CLANG_MODULE_CACHE_PATH=/tmp/magictrack-module-cache SWIFTPM_MODULECACHE_OVERRIDE=/tmp/magictrack-module-cache` (with `mkdir -p` first) and pass `--scratch-path .build.nosync/<worker> --disable-sandbox`.
- **MultitouchSupport probe:** Confirmed `MultitouchSupport.framework` dlopens on macOS 26.5.2 with `MTDeviceCreateList`, `MTRegisterContactFrameCallback`, and `MTDeviceStart` present.

## How to navigate (graphify mind map)
- Read `graphify-out/GRAPH_REPORT.md` first (or use `.venv.nosync/bin/graphify outline <file>`, `def <name>`, `callers <name>`, `query "<q>"`) before opening source files, so you only open the files you actually need and avoid burning tokens.
- Run `./scripts/graph.sh` after finishing a milestone to regenerate `graphify-out/GRAPH_REPORT.md`, `graphify-out/graph.json`, and the interactive `graphify-out/graph.html` mind map.
