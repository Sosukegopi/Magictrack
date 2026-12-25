#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

export TMPDIR="/tmp/magictrack-tmp"
mkdir -p "$TMPDIR"

APP_NAME="MagicTrack"
DIST_DIR="${REPO_ROOT}/dist"
DMG_OUT="${DIST_DIR}/${APP_NAME}.dmg"
STAGED_APP="${TMPDIR}/stage/${APP_NAME}.app"
DMG_STAGE="${TMPDIR}/dmg-stage"
TMP_DMG="${TMPDIR}/${APP_NAME}.dmg"

SKIP_BUILD=0
if [[ "${1:-}" == "--skip-build" ]]; then
    SKIP_BUILD=1
fi

if [[ "$SKIP_BUILD" -eq 0 || ! -d "$STAGED_APP" ]]; then
    "${SCRIPT_DIR}/build_app.sh"
fi

if [[ ! -d "$STAGED_APP" ]]; then
    echo "ERROR: Clean staged app not found at ${STAGED_APP}" >&2
    exit 1
fi

echo "==> Preparing DMG staging layout..."
rm -rf "$DMG_STAGE" "$TMP_DMG"
mkdir -p "$DMG_STAGE"

ditto --noextattr --norsrc "$STAGED_APP" "${DMG_STAGE}/${APP_NAME}.app"
xattr -cr "${DMG_STAGE}/${APP_NAME}.app" 2>/dev/null || true
codesign --verify --deep --strict "${DMG_STAGE}/${APP_NAME}.app"

ln -s /Applications "${DMG_STAGE}/Applications"

if [[ -f "${REPO_ROOT}/Resources/AppIcon.icns" ]]; then
    cp "${REPO_ROOT}/Resources/AppIcon.icns" "${DMG_STAGE}/.VolumeIcon.icns"
fi

echo "==> Creating compressed read-only DMG (${APP_NAME}.dmg)..."
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$TMP_DMG"

echo "==> Verifying DMG integrity..."
hdiutil verify "$TMP_DMG"

mkdir -p "$DIST_DIR"
cp -f "$TMP_DMG" "$DMG_OUT"
rm -rf "$DMG_STAGE" "$TMP_DMG"

echo "==> Successfully created: ${DMG_OUT} ($(du -h "$DMG_OUT" | awk '{print $1}'))"
