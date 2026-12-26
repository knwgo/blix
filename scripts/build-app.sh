#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="release"
if [[ "${1:-}" == "--debug" ]]; then
    CONFIG="debug"
fi

APP_VERSION="${APP_VERSION:-0.0.6}"

# Ensure Universal (arm64 + x86_64) LibRaw fallback dynamic libraries are built
"$ROOT_DIR/scripts/build-libraw.sh"

APP_DIR="$ROOT_DIR/Blix.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RES_DIR"

if [[ "$CONFIG" == "release" ]]; then
    echo "Building Blix Universal (arm64 + x86_64, $CONFIG, v$APP_VERSION)..."
    swift build --package-path "$ROOT_DIR" -c "$CONFIG" --triple arm64-apple-macosx14.0 --product blix
    swift build --package-path "$ROOT_DIR" -c "$CONFIG" --triple x86_64-apple-macosx14.0 --product blix

    ARM_BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c "$CONFIG" --triple arm64-apple-macosx14.0 --show-bin-path)"
    X86_BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c "$CONFIG" --triple x86_64-apple-macosx14.0 --show-bin-path)"
    BIN_DIR="$ARM_BIN_DIR"

    lipo -create "$ARM_BIN_DIR/blix" "$X86_BIN_DIR/blix" -output "$MACOS_DIR/blix"
    chmod +x "$MACOS_DIR/blix"
else
    echo "Building Blix ($CONFIG native debug, v$APP_VERSION)..."
    swift build --package-path "$ROOT_DIR" -c "$CONFIG" --product blix
    BIN_DIR="$(swift build --package-path "$ROOT_DIR" -c "$CONFIG" --show-bin-path)"
    cp "$BIN_DIR/blix" "$MACOS_DIR/blix"
fi

cp "$ROOT_DIR/Sources/blix/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"

# Bundle unmodified LibRaw dynamic library (LGPL 2.1 / CDDL 1.0) and Blix's MIT C bridge
cp "$ROOT_DIR/Vendor/libraw/libraw_r.dylib" "$FRAMEWORKS_DIR/libraw_r.dylib"
cp "$ROOT_DIR/Vendor/libraw/libblix_libraw.dylib" "$FRAMEWORKS_DIR/libblix_libraw.dylib"
mkdir -p "$RES_DIR/Licenses/LibRaw"
cp -f "$ROOT_DIR/Vendor/libraw/LICENSE.LGPL" "$RES_DIR/Licenses/LibRaw/LICENSE.LGPL"
cp -f "$ROOT_DIR/Vendor/libraw/LICENSE.CDDL" "$RES_DIR/Licenses/LibRaw/LICENSE.CDDL"

if [[ "$CONFIG" == "release" ]]; then
    for UBIN in "$MACOS_DIR/blix" "$FRAMEWORKS_DIR/libraw_r.dylib" "$FRAMEWORKS_DIR/libblix_libraw.dylib"; do
        ARCHS="$(lipo -archs "$UBIN" 2>/dev/null || true)"
        if [[ " $ARCHS " != *" arm64 "* || " $ARCHS " != *" x86_64 "* ]]; then
            echo "ERROR: Expected Universal (arm64 + x86_64) binary at $UBIN, got: $ARCHS" >&2
            exit 1
        fi
    done
    lipo -info "$MACOS_DIR/blix" "$FRAMEWORKS_DIR/libraw_r.dylib" "$FRAMEWORKS_DIR/libblix_libraw.dylib"
fi

# Copy SwiftPM resource bundles into Contents/Resources (standard macOS .app layout)
for BUNDLE_NAME in blix_blix.bundle blix_BlixCore.bundle; do
    if [[ -d "$BIN_DIR/$BUNDLE_NAME" ]]; then
        cp -R "$BIN_DIR/$BUNDLE_NAME" "$RES_DIR/"
    fi
done

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Blix</string>
    <key>CFBundleExecutable</key>
    <string>blix</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.blix.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Blix</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$FRAMEWORKS_DIR/libraw_r.dylib" >/dev/null 2>&1 || true
codesign --force --sign - "$FRAMEWORKS_DIR/libblix_libraw.dylib" >/dev/null 2>&1 || true
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
touch "$APP_DIR"
echo "Packaged $APP_DIR successfully."

# On local macOS machines (outside CI), also install release builds directly into /Applications
if [[ -z "${CI:-}" && "$CONFIG" == "release" && -w "/Applications" ]]; then
    INSTALL_DIR="/Applications/Blix.app"
    rm -rf "$INSTALL_DIR"
    cp -R "$APP_DIR" "$INSTALL_DIR"
    touch "$INSTALL_DIR"
    echo "Installed $INSTALL_DIR successfully."
fi
