# MagicTrack Threat Model

## 1. System Scope & Trust Boundaries

MagicTrack is a local-only, unsandboxed macOS desktop utility (macOS 13–26) that turns a MacBook or Magic Trackpad into a modifier-gated control surface (brightness/volume/backlight/scrub sliders, top-row buttons, corner triggers, and point-cloud gestures).

### Privilege & Architecture Boundaries
- **`MagicTrackCore`** (pure Swift, Foundation-only): configuration schema, strict validator, `ConfigStore`, zone hit-testing, gesture recognizer, state machine, rate limiter. No AppKit, no IOKit, no private frameworks, no process spawning.
- **`MagicTrackPlatform`** (macOS adapters): Accessibility (`AXUIElement`), `CGEventTap` (pointer/scroll/gesture only), `CGEvent` posting, CoreAudio, IOKit DDC/CI, `dlopen`-loaded private frameworks (`MultitouchSupport`, `DisplayServices`, `CoreBrightness`, `login`, CoreDock), and direct `/usr/bin/shortcuts` execution.
- **`MagicTrack` app shell**: regular Dock app (SwiftUI), ad-hoc signed with Hardened Runtime, zero network capabilities.

**Trust boundary:** Everything persisted on disk (`~/Library/Application Support/MagicTrack/config.json`), any external display/system state, and any user-supplied text (bundle IDs, shortcut names, labels) is treated as untrusted input at decode and dispatch boundaries.

---

## 2. Attack Surfaces & Implemented Mitigations

| Attack Surface | Threat Scenario | Implemented Mitigation |
|---|---|---|
| **Config file tampering** | Attacker or corrupt write injects invalid action kinds (e.g., arbitrary command), NaN/Infinity values, oversized payloads (memory DoS), or schema mismatch into `config.json`. | Closed `ActionKind` enum with strict `Codable` decoding (unknown `kind` throws `DecodingError.dataCorrupted`); explicit `schemaVersion == 1`; finite & range validation on every numeric field via `MagicTrackConfig.validate()`; **1 MB (`1_048_576` byte) hard size cap checked BEFORE reading/decoding**; corrupt/oversized/invalid files moved aside to `config.corrupt-<YYYYMMDD-HHMMSS>.json` (with non-overwriting counter suffix) and defaults loaded. |
| **File permission exposure / partial writes** | World-readable config or torn writes during crash/power loss. | Config directory enforced `0o700`; config file written atomically via same-directory unique temp file (`O_CREAT \| O_EXCL \| O_NOFOLLOW`), explicit `fchmod(0o600)`, `fsync`, atomic `rename`, and post-write `lstat` mode verification (`0o600`). |
| **Symlink & TOCTOU attacks** | Local attacker replaces `config.json` or the `MagicTrack` directory with a symlink pointing to a sensitive file (e.g. `~/.ssh/config`) to trigger unintended read, overwrite, or chmod. | `LocalFileSystem` uses `lstat` on both directory and file paths, opens reads with `O_RDONLY \| O_NOFOLLOW` (rejecting `ELOOP` and non-regular files via `fstat`), opens temp writes with `O_CREAT \| O_EXCL \| O_NOFOLLOW`, refuses `chmod`/`rename` on symlinks, and `ConfigStore` propagates `.symlinkNotAllowed` without reading, writing, or moving the symlink. |
| **Arbitrary code execution / shell injection** | Compromised config or UI input attempts shell execution, AppleScript, or command-line option injection into `shortcuts`. | Closed `ActionKind` has zero shell/AppleScript/arbitrary-command cases. `URLSession`, `NWConnection`, `Socket`, `NSAppleScript`, `/bin/sh`, `/bin/bash`, `/bin/zsh`, `osascript`, `system(`, `popen`, and `Process`/`NSTask` (outside `ShortcutsRunner.swift`) are statically banned by `scripts/security_audit.sh`. |
| **Malicious shortcut names / argv injection** | A crafted shortcut name such as `--help`, `-i /etc/passwd`, or names with control characters/NULs is passed to `/usr/bin/shortcuts`. | `ActionKind.isValidShortcutName` rejects empty/whitespace strings, >256 chars, any Unicode control character (`Cc`, including NUL/CR/LF/TAB), and any name starting with `-`. `ShortcutsRunner` invokes `/usr/bin/shortcuts` directly with `arguments = ["run", name]` (no shell), re-validates the name, verifies exact membership in the live `shortcuts list` output before running, and enforces a timeout. |
| **Bundle ID injection / path traversal** | Crafted `launchApp` payload passes paths, URLs, or malformed identifiers. | `ActionKind.isValidBundleId` enforces `^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$` with max 255 bytes. Re-validated on decode, in `MagicTrackConfig.validate()`, and again in `AppLauncher` before calling `NSWorkspace`. |
| **Event tap keylogger risk & input lockup** | `CGEventTap` intercepts keystrokes/passwords or hangs/freezes the user's cursor and input. | **Keyboard events are NEVER in `CGEventMask`** (verified by `PointerSuppressionPolicy` exhaustive tests and `scripts/security_audit.sh`). Modifier state is polled via `CGEventSource.flagsState(.combinedSessionState)` without a tap. `PointerSuppressor` is strictly **fail-open**: swallows allowed mouse/scroll/gesture events ONLY when `isEnabled && isSuppressing && isTapActive`, passes through on any error/untrusted Accessibility/timeout/user-disabled notification, auto-reenables on `tapDisabledByTimeout` while returning the event unmodified, runs on a dedicated non-blocking run-loop thread with `OSAllocatedUnfairLock`, and provides an immediate Settings kill switch. |
| **Private framework `dlopen`/`dlsym` safety** | Dynamic library hijacking or macOS updates removing/changing private symbols causing crashes. | Hardened Runtime enables library validation (no `disable-library-validation` or `allow-dyld-environment-variables`). Private frameworks are loaded only via absolute `/System/Library/PrivateFrameworks/...` paths with `dlopen`/`dlsym`. Missing symbols or unsupported hardware cleanly set `isSupported = false` and never crash. |
| **Data exfiltration / network exposure** | Unauthorized telemetry, update checks, or exfiltration of user activity. | **Zero-network posture**: no networking frameworks or APIs anywhere in `Sources/`, no network entitlements, enforced on every audit by `scripts/security_audit.sh`. |
| **Touch & input data privacy** | Touch coordinates, cursor positions, or keystrokes persisted to disk or leaked into unified system logs. | Touch frames are processed ephemerally in memory and never persisted except via the explicit, opt-in Diagnostics `TouchFrameRecorder`. `os.Logger` uses `.private` redaction and never logs touch coordinates, cursor coordinates, or keystrokes. |
| **Action flood / local DoS** | Rapid/malicious touch frames triggering unbounded app launches, shortcuts, or synthetic events. | `RateLimiter` enforces per-trigger cooldown (`actionCooldownMs`) and global actions-per-second ceiling (`maxActionsPerSecond`), applied inside `ActionDispatcher` alongside action re-validation. |

---

## 3. Automated Security Verification

1. **Static & Binary Audit (`scripts/security_audit.sh`)**:
   - Fails build/CI if any forbidden network/shell/AppleScript/C-exec pattern appears in `Sources/`.
   - Fails if `Process`/`NSTask` appears anywhere outside `Sources/MagicTrackPlatform/ShortcutsRunner.swift`, or if `ShortcutsRunner.swift` fails to invoke `/usr/bin/shortcuts` cleanly.
   - Fails if any keyboard event token or bit-shift appears in `Sources/MagicTrackPlatform/PointerSuppressor.swift`.
   - Verifies `codesign --verify --deep --strict`, Hardened Runtime (`flags=.*runtime`), and absence of dangerous entitlements on `dist/MagicTrack.app`.
2. **Core Security Tests (`Tests/MagicTrackCoreTests/ConfigStoreTests.swift`)**:
   - Verifies `0o700`/`0o600` permissions, atomic write without temp leftovers, symlink rejection (both valid and dangling, directory and file), 1 MB pre-read size cap (`readCallCount == 0`), corrupt/invalid/oversized backup rotation without overwriting, and pre-write validation.
3. **Platform Security Tests (`Tests/MagicTrackPlatformTests/SecurityPlatformTests.swift`)**:
   - Exhaustively verifies all 64 bits of `PointerSuppressionPolicy.eventMask` (zero keyboard bits, exact 13 allowed pointer/scroll/gesture bits), `shouldSwallow` truth table, fail-open behavior on untrusted Accessibility / tap failure / timeout / user-disabled, immediate teardown on `setEnabled(false)`, and thread-safety under concurrent access.

---

## 4. Residual Risks

1. **Unsandboxed Accessibility & PostEvent privileges**: Because macOS requires Accessibility (`AXIsProcessTrusted`) and `CGEvent` posting to manipulate windows, suppress pointer events, and synthesize media/system actions, MagicTrack cannot run inside the Mac App Sandbox. If another vulnerability allowed code execution inside the MagicTrack process, an attacker would inherit Accessibility privileges. Hardened Runtime, closed `ActionKind`, and zero-network posture minimize this attack surface.
2. **User-configured Shortcuts**: Users may bind a trigger to a Shortcuts.app workflow that itself performs privileged or network actions. MagicTrack restricts execution strictly to shortcuts already installed in the user's Shortcuts library (`shortcuts list`) and never crafts or modifies shortcuts.
3. **Same-UID local processes**: POSIX `0o600` / `0o700` permissions protect `config.json` from other local accounts, but malicious software already running under the same macOS user UID can still modify files owned by that user. Strict decoding, closed `ActionKind`, and validation prevent a modified `config.json` from escalating into arbitrary shell execution.
4. **Ad-hoc signing (personal distribution)**: Ad-hoc signatures (`codesign -s -`) provide Hardened Runtime and local integrity verification (`codesign --verify`), but do not provide Apple Developer ID notarization or Gatekeeper attestation for untrusted third-party downloads.
