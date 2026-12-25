#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

REQUIRE_APP=0
APP_PATH="dist/MagicTrack.app"

for arg in "$@"; do
    case "$arg" in
        --require-app)
            REQUIRE_APP=1
            ;;
        --app=*)
            APP_PATH="${arg#--app=}"
            ;;
        *)
            echo "Usage: $0 [--require-app] [--app=<path>]" >&2
            exit 2
            ;;
    esac
done

FAILURES=0

pass() {
    printf '[PASS] %s\n' "$1"
}

fail() {
    printf '[FAIL] %s\n' "$1" >&2
    FAILURES=$((FAILURES + 1))
}

echo "=== MagicTrack Security Audit ==="

# ---------------------------------------------------------------------------
# 1. Forbidden APIs, networking, shells, AppleScript, and C command execution
# ---------------------------------------------------------------------------
FORBIDDEN_PATTERN='URLSession|NWConnection|Socket|NSAppleScript|(^|[^A-Za-z0-9_/])/bin/(sh|bash|zsh)([^A-Za-z0-9_]|$)|osascript|(^|[^A-Za-z0-9_.])system\(|(Darwin|Glibc|Libc)\.system\(|(^|[^A-Za-z0-9_])popen\('
if MATCHES="$(grep -rnE "$FORBIDDEN_PATTERN" Sources/ 2>/dev/null || true)"; [[ -n "$MATCHES" ]]; then
    fail "Forbidden pattern(s) detected in Sources/:"
    printf '%s\n' "$MATCHES" >&2
else
    pass "No networking, shell, AppleScript, or C exec patterns in Sources/"
fi

# ---------------------------------------------------------------------------
# 2. Process / NSTask allowlist (ONLY Sources/MagicTrackPlatform/ShortcutsRunner.swift)
# ---------------------------------------------------------------------------
SHORTCUTS_FILE="Sources/MagicTrackPlatform/ShortcutsRunner.swift"
PROCESS_PATTERN='(^|[^A-Za-z0-9_])(Process|NSTask)([^A-Za-z0-9_]|$)'

PROCESS_VIOLATIONS=""
while IFS= read -r -d '' file; do
    rel="${file#./}"
    if [[ "$rel" == "$SHORTCUTS_FILE" ]]; then
        continue
    fi
    if HITS="$(grep -nE "$PROCESS_PATTERN" "$rel" 2>/dev/null || true)"; [[ -n "$HITS" ]]; then
        while IFS= read -r line; do
            PROCESS_VIOLATIONS+="${rel}:${line}"$'\n'
        done <<< "$HITS"
    fi
done < <(find Sources -type f -print0)

if [[ -n "$PROCESS_VIOLATIONS" ]]; then
    fail "Disallowed Process/NSTask usage outside $SHORTCUTS_FILE:"
    printf '%s' "$PROCESS_VIOLATIONS" >&2
else
    pass "No Process/NSTask usage outside allowlisted $SHORTCUTS_FILE"
fi

if [[ -f "$SHORTCUTS_FILE" ]]; then
    if ! grep -q '/usr/bin/shortcuts' "$SHORTCUTS_FILE"; then
        fail "$SHORTCUTS_FILE must invoke /usr/bin/shortcuts directly"
    elif grep -nE '(^|[^A-Za-z0-9_/])/bin/(sh|bash|zsh)([^A-Za-z0-9_]|$)|osascript|(^|[^A-Za-z0-9_])NSTask([^A-Za-z0-9_]|$)' "$SHORTCUTS_FILE" >/dev/null 2>&1; then
        fail "$SHORTCUTS_FILE contains forbidden shell/osascript/NSTask reference"
    else
        pass "$SHORTCUTS_FILE invokes /usr/bin/shortcuts without shell"
    fi
else
    echo "[INFO] $SHORTCUTS_FILE not present yet; skipping ShortcutsRunner binary check"
fi

# ---------------------------------------------------------------------------
# 3. PointerSuppressor must NEVER contain keyboard event masks
# ---------------------------------------------------------------------------
SUPPRESSOR_FILE="Sources/MagicTrackPlatform/PointerSuppressor.swift"
KEYBOARD_MASK_PATTERN='keyDown|keyUp|flagsChanged|kCGEventKeyDown|kCGEventKeyUp|kCGEventFlagsChanged|<<[[:space:]]*(10|11|12)([^0-9]|$)'

if [[ ! -f "$SUPPRESSOR_FILE" ]]; then
    fail "Expected $SUPPRESSOR_FILE to exist"
else
    if KBD_HITS="$(grep -nE "$KEYBOARD_MASK_PATTERN" "$SUPPRESSOR_FILE" 2>/dev/null || true)"; [[ -n "$KBD_HITS" ]]; then
        fail "Keyboard event mask/token detected in $SUPPRESSOR_FILE:"
        printf '%s\n' "$KBD_HITS" >&2
    else
        pass "$SUPPRESSOR_FILE contains zero keyboard event masks"
    fi
fi

# ---------------------------------------------------------------------------
# 4. App bundle code signing, Hardened Runtime, and entitlements audit
# ---------------------------------------------------------------------------
if [[ -d "$APP_PATH" ]]; then
    echo "--- Auditing built app bundle: $APP_PATH ---"

    VERIFY_TARGET="$APP_PATH"
    VERIFY_TMP_DIR=""
    cleanup_verify_tmp() {
        if [[ -n "${VERIFY_TMP_DIR:-}" && -d "$VERIFY_TMP_DIR" ]]; then
            rm -rf "$VERIFY_TMP_DIR"
        fi
    }
    trap cleanup_verify_tmp EXIT

    CS_VERIFY_OUT="$(codesign --verify --deep --strict "$APP_PATH" 2>&1)" && CS_VERIFY_RC=0 || CS_VERIFY_RC=$?
    if [[ "$CS_VERIFY_RC" -eq 0 ]]; then
        pass "codesign --verify --deep --strict succeeded for $APP_PATH"
    else
        ABS_APP_PATH="$(cd "$(dirname "$APP_PATH")" && pwd)/$(basename "$APP_PATH")"
        if [[ "$ABS_APP_PATH" == *"Mobile Documents/com~apple~CloudDocs"* ]] \
            && printf '%s\n' "$CS_VERIFY_OUT" | grep -q "Finder information, or similar detritus not allowed"
        then
            echo "[INFO] iCloud Drive FileProvider attached FinderInfo xattr on $APP_PATH; verifying byte-for-byte copy without xattrs"
            VERIFY_TMP_DIR="$(mktemp -d /tmp/magictrack-audit.XXXXXX)"
            VERIFY_TARGET="${VERIFY_TMP_DIR}/$(basename "$APP_PATH")"
            ditto --noextattr --norsrc "$APP_PATH" "$VERIFY_TARGET"
            xattr -cr "$VERIFY_TARGET"
            if codesign --verify --deep --strict "$VERIFY_TARGET" >/dev/null 2>&1; then
                pass "codesign --verify --deep --strict succeeded on clean copy of $APP_PATH (iCloud FinderInfo xattr excluded)"
            else
                fail "codesign --verify --deep --strict FAILED even without iCloud xattrs for $APP_PATH"
            fi
        else
            fail "codesign --verify --deep --strict FAILED for $APP_PATH"
            printf '%s\n' "$CS_VERIFY_OUT" >&2
        fi
    fi

    CS_INFO="$(codesign -dv --verbose=4 "$VERIFY_TARGET" 2>&1 || true)"
    if printf '%s\n' "$CS_INFO" | grep -qE 'flags=.*runtime'; then
        pass "Hardened Runtime flag verified on $APP_PATH"
    else
        fail "Hardened Runtime flag missing on $APP_PATH (expected flags=.*runtime)"
        printf '%s\n' "$CS_INFO" >&2
    fi

    ENTITLEMENTS="$(codesign -d --entitlements :- "$VERIFY_TARGET" 2>/dev/null || true)"
    DANGEROUS_ENTITLEMENTS='com\.apple\.security\.cs\.disable-library-validation|com\.apple\.security\.cs\.allow-unsigned-executable-memory|com\.apple\.security\.cs\.allow-jit|com\.apple\.security\.cs\.allow-dyld-environment-variables|com\.apple\.security\.cs\.debugger|com\.apple\.security\.get-task-allow|com\.apple\.security\.network\.client|com\.apple\.security\.network\.server'
    if [[ -n "$ENTITLEMENTS" ]]; then
        echo "[INFO] Entitlements present on $APP_PATH:"
        printf '%s\n' "$ENTITLEMENTS"
        if BAD_ENT="$(printf '%s\n' "$ENTITLEMENTS" | grep -nE "$DANGEROUS_ENTITLEMENTS" || true)"; [[ -n "$BAD_ENT" ]]; then
            fail "Dangerous entitlement(s) detected on $APP_PATH:"
            printf '%s\n' "$BAD_ENT" >&2
        else
            pass "No dangerous entitlements found on $APP_PATH"
        fi
    else
        pass "No entitlements embedded on $APP_PATH (minimal privilege posture)"
    fi
elif [[ "$REQUIRE_APP" -eq 1 ]]; then
    fail "Required app bundle not found at $APP_PATH (--require-app specified)"
else
    echo "[INFO] $APP_PATH not present; skipping app bundle codesign checks (pass --require-app to enforce)"
fi

echo "=== Audit finished with $FAILURES failure(s) ==="
if [[ "$FAILURES" -ne 0 ]]; then
    exit 1
fi
exit 0

