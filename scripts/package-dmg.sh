#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    echo "Usage: ./scripts/package-dmg.sh [APP_PATH] [OUTPUT_DMG]"
    echo "  APP_PATH    Path to Blix.app bundle (default: ./Blix.app)"
    echo "  OUTPUT_DMG  Destination .dmg file   (default: ./Blix-macos-universal.dmg)"
    exit 0
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PATH="${1:-./Blix.app}"
OUTPUT_DMG="${2:-./Blix-macos-universal.dmg}"
GUIDE_HTML="$ROOT_DIR/scripts/dmg-guide.html"
GUIDE_FILENAME="首次打不开点我.html"
VOL_NAME="Blix"

if [[ ! -d "$APP_PATH" ]]; then
    echo "Error: App bundle not found at '$APP_PATH'. Run ./scripts/build-app.sh first." >&2
    exit 1
fi

if [[ ! -f "$GUIDE_HTML" ]]; then
    echo "Error: Offline DMG guide not found at '$GUIDE_HTML'." >&2
    exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/blix-dmg.XXXXXX")"
STAGE_DIR="$WORK_DIR/$VOL_NAME"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$STAGE_DIR"

echo "Staging Blix.app into temporary DMG root..."
ditto "$APP_PATH" "$STAGE_DIR/Blix.app"

# Verify ad-hoc signature integrity before creating the disk image
codesign --verify --deep --strict "$STAGE_DIR/Blix.app"

# Standard drag-to-Applications symlink and offline Gatekeeper HTML guide
ln -s /Applications "$STAGE_DIR/Applications"
cp "$GUIDE_HTML" "$STAGE_DIR/$GUIDE_FILENAME"
chmod 0644 "$STAGE_DIR/$GUIDE_FILENAME"

# Optional custom volume icon when SetFile is available (graceful no-op otherwise)
ICON_SOURCE="$ROOT_DIR/Sources/blix/Resources/AppIcon.icns"
if [[ ! -f "$ICON_SOURCE" && -f "$STAGE_DIR/Blix.app/Contents/Resources/AppIcon.icns" ]]; then
    ICON_SOURCE="$STAGE_DIR/Blix.app/Contents/Resources/AppIcon.icns"
fi

if [[ -f "$ICON_SOURCE" ]]; then
    SETFILE_BIN=""
    if [[ -x "/usr/bin/SetFile" ]]; then
        SETFILE_BIN="/usr/bin/SetFile"
    elif command -v SetFile >/dev/null 2>&1; then
        SETFILE_BIN="$(command -v SetFile)"
    elif xcrun -f SetFile >/dev/null 2>&1; then
        SETFILE_BIN="$(xcrun -f SetFile)"
    fi

    if [[ -n "$SETFILE_BIN" ]]; then
        cp "$ICON_SOURCE" "$STAGE_DIR/.VolumeIcon.icns"
        if "$SETFILE_BIN" -a C "$STAGE_DIR" >/dev/null 2>&1; then
            "$SETFILE_BIN" -a V "$STAGE_DIR/.VolumeIcon.icns" >/dev/null 2>&1 || true
        else
            rm -f "$STAGE_DIR/.VolumeIcon.icns"
        fi
    fi
fi

OUTPUT_DIR="$(dirname "$OUTPUT_DMG")"
mkdir -p "$OUTPUT_DIR"
rm -f "$OUTPUT_DMG"

echo "Creating compressed UDZO disk image: $OUTPUT_DMG"
hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$OUTPUT_DMG" >/dev/null

DMG_SIZE="$(du -h "$OUTPUT_DMG" | awk '{print $1}')"
echo "Packaged DMG successfully: $OUTPUT_DMG ($DMG_SIZE)"
