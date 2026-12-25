#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

export TMPDIR="/tmp/magictrack-tmp"
export CLANG_MODULE_CACHE_PATH="/tmp/magictrack-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="/tmp/magictrack-module-cache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"

APP_NAME="MagicTrack"
DIST_DIR="${REPO_ROOT}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
UNIVERSAL_SCRATCH="${REPO_ROOT}/.build.nosync/release-universal"
ARM64_SCRATCH="${REPO_ROOT}/.build.nosync/release-arm64"
X86_64_SCRATCH="${REPO_ROOT}/.build.nosync/release-x86_64"

echo "==> Building ${APP_NAME} release universal binary (arm64 + x86_64)..."

UNIVERSAL_BIN=""
if swift build \
    --package-path "$REPO_ROOT" \
    -c release \
    --arch arm64 --arch x86_64 \
    --scratch-path "$UNIVERSAL_SCRATCH" \
    --disable-sandbox \
    --product "$APP_NAME"
then
    CANDIDATE="${UNIVERSAL_SCRATCH}/apple/Products/Release/${APP_NAME}"
    if [[ -f "$CANDIDATE" ]]; then
        UNIVERSAL_BIN="$CANDIDATE"
    fi
fi

if [[ -z "$UNIVERSAL_BIN" ]]; then
    echo "==> Dual --arch build unavailable or output not found; building arm64 and x86_64 separately and combining with lipo..."

    swift build \
        --package-path "$REPO_ROOT" \
        -c release \
        --arch arm64 \
        --scratch-path "$ARM64_SCRATCH" \
        --disable-sandbox \
        --product "$APP_NAME"

    swift build \
        --package-path "$REPO_ROOT" \
        -c release \
        --arch x86_64 \
        --scratch-path "$X86_64_SCRATCH" \
        --disable-sandbox \
        --product "$APP_NAME"

    ARM64_BIN="$(swift build --package-path "$REPO_ROOT" -c release --arch arm64 --scratch-path "$ARM64_SCRATCH" --disable-sandbox --show-bin-path)/${APP_NAME}"
    X86_64_BIN="$(swift build --package-path "$REPO_ROOT" -c release --arch x86_64 --scratch-path "$X86_64_SCRATCH" --disable-sandbox --show-bin-path)/${APP_NAME}"

    if [[ ! -f "$ARM64_BIN" ]]; then
        echo "ERROR: arm64 binary missing at ${ARM64_BIN}" >&2
        exit 1
    fi
    if [[ ! -f "$X86_64_BIN" ]]; then
        echo "ERROR: x86_64 binary missing at ${X86_64_BIN}" >&2
        exit 1
    fi

    mkdir -p "$UNIVERSAL_SCRATCH"
    UNIVERSAL_BIN="${UNIVERSAL_SCRATCH}/${APP_NAME}"
    lipo -create "$ARM64_BIN" "$X86_64_BIN" -output "$UNIVERSAL_BIN"
fi

echo "==> Verifying universal binary architectures..."
lipo -info "$UNIVERSAL_BIN"

echo "==> Staging ${APP_NAME}.app outside iCloud Drive to avoid FPFS FinderInfo xattrs during signing..."
STAGE_DIR="${TMPDIR}/stage"
STAGED_APP="${STAGE_DIR}/${APP_NAME}.app"
STAGED_CONTENTS="${STAGED_APP}/Contents"
STAGED_MACOS="${STAGED_CONTENTS}/MacOS"
STAGED_RESOURCES="${STAGED_CONTENTS}/Resources"

rm -rf "$STAGED_APP"
mkdir -p "$STAGED_MACOS" "$STAGED_RESOURCES"
cp "$UNIVERSAL_BIN" "${STAGED_MACOS}/${APP_NAME}"
chmod 755 "${STAGED_MACOS}/${APP_NAME}"

if [[ -f "${REPO_ROOT}/Resources/AppIcon.icns" ]]; then
    cp "${REPO_ROOT}/Resources/AppIcon.icns" "${STAGED_RESOURCES}/AppIcon.icns"
fi

cat > "${STAGED_CONTENTS}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MagicTrack</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.magictrack.MagicTrack</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MagicTrack</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAccessibilityUsageDescription</key>
    <string>MagicTrack uses Accessibility permission for window management actions and modifier-gated pointer suppression while you use trackpad zones.</string>
</dict>
</plist>
PLIST

xattr -cr "$STAGED_APP"

SIGN_IDENTITY="${MAGICTRACK_SIGN_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "==> Ad-hoc signing ${APP_NAME}.app with hardened runtime..."
else
    echo "==> Signing ${APP_NAME}.app with identity '${SIGN_IDENTITY}' and hardened runtime..."
fi
codesign --force --options runtime -s "$SIGN_IDENTITY" "$STAGED_APP"

echo "==> Verifying code signature..."
codesign --verify --deep --strict "$STAGED_APP"

if [[ -x "${SCRIPT_DIR}/security_audit.sh" ]]; then
    echo "==> Running security audit against built app bundle..."
    "${SCRIPT_DIR}/security_audit.sh" --require-app --app="$STAGED_APP"
fi

echo "==> Installing signed bundle to ${APP_BUNDLE}..."
mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE"
ditto --noextattr --norsrc "$STAGED_APP" "$APP_BUNDLE"
xattr -cr "$APP_BUNDLE" 2>/dev/null || true

if [[ "$REPO_ROOT" == *"Mobile Documents/com~apple~CloudDocs"* ]]; then
    echo "NOTE: Workspace is inside iCloud Drive; macOS FileProvider may re-attach com.apple.FinderInfo to ${APP_BUNDLE}."
    echo "      A clean non-CloudDocs copy is also available at ${STAGED_APP} (or copy to /Applications and run 'xattr -cr')."
fi

echo "==> Successfully built and signed: ${APP_BUNDLE}"
