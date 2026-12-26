#!/usr/bin/env bash
set -euo pipefail

# Builds unmodified LibRaw (LGPL 2.1 / CDDL 1.0) as libraw_r.dylib and
# Blix's MIT-licensed C bridge libblix_libraw.dylib as macOS Universal 2 (arm64 + x86_64).
# Uses only Apple Command Line Tools (clang++) and macOS system zlib (-lz).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIBRAW_VERSION="0.22.3"
LIBRAW_SHA256="7edf96c5b70cff88980a02ab0fc8af125cb6a4a377985573c654439d9d02355c"
LIBRAW_URL="https://github.com/LibRaw/LibRaw/archive/refs/tags/${LIBRAW_VERSION}.tar.gz"

OUT_DIR="$ROOT_DIR/Vendor/libraw"
CACHE_DIR="$OUT_DIR/cache"
TARBALL="$CACHE_DIR/LibRaw-${LIBRAW_VERSION}.tar.gz"
SRC_DIR="$CACHE_DIR/LibRaw-${LIBRAW_VERSION}"
BRIDGE_SRC="$ROOT_DIR/Sources/LibRawBridge/blix_libraw_bridge.cpp"
STAMP_FILE="$OUT_DIR/.build-stamp"

LIBRAW_DYLIB="$OUT_DIR/libraw_r.dylib"
BRIDGE_DYLIB="$OUT_DIR/libblix_libraw.dylib"

BRIDGE_HASH="$(shasum -a 256 "$BRIDGE_SRC" | awk '{print $1}')"
EXPECTED_STAMP="${LIBRAW_VERSION}:${LIBRAW_SHA256}:${BRIDGE_HASH}:universal-arm64-x86_64"

has_universal_slices() {
    local bin="$1"
    [[ -f "$bin" ]] || return 1
    local archs
    archs="$(lipo -archs "$bin" 2>/dev/null || true)"
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
}

if [[ "${1:-}" != "--force" && -f "$STAMP_FILE" ]] && has_universal_slices "$LIBRAW_DYLIB" && has_universal_slices "$BRIDGE_DYLIB"; then
    if [[ "$(cat "$STAMP_FILE")" == "$EXPECTED_STAMP" ]]; then
        echo "LibRaw ${LIBRAW_VERSION} universal dylibs up to date at $OUT_DIR"
        exit 0
    fi
fi

mkdir -p "$OUT_DIR" "$CACHE_DIR"

if [[ ! -f "$TARBALL" ]]; then
    echo "Downloading LibRaw ${LIBRAW_VERSION}..."
    curl -fsSL "$LIBRAW_URL" -o "${TARBALL}.tmp"
    mv "${TARBALL}.tmp" "$TARBALL"
fi

ACTUAL_SHA256="$(shasum -a 256 "$TARBALL" | awk '{print $1}')"
if [[ "$ACTUAL_SHA256" != "$LIBRAW_SHA256" ]]; then
    echo "ERROR: LibRaw tarball SHA-256 mismatch!"
    echo "  Expected: $LIBRAW_SHA256"
    echo "  Actual:   $ACTUAL_SHA256"
    rm -f "$TARBALL"
    exit 1
fi

if [[ ! -d "$SRC_DIR" ]]; then
    echo "Extracting LibRaw ${LIBRAW_VERSION}..."
    tar -xzf "$TARBALL" -C "$CACHE_DIR"
fi

NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
COMMON_CXXFLAGS="-O3 -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fPIC -DUSE_ZLIB -I. -w"

if [[ "${1:-}" == "--force" ]] || ! has_universal_slices "$LIBRAW_DYLIB"; then
    echo "Compiling LibRaw ${LIBRAW_VERSION} (libraw_r.dylib, arm64 + x86_64, -j${NCPU})..."
    rm -rf "$SRC_DIR/object" "$SRC_DIR/lib"
    mkdir -p "$SRC_DIR/object" "$SRC_DIR/lib"
    (
        cd "$SRC_DIR"
        make -f Makefile.dist -j"$NCPU" lib/libraw_r.a \
            CC="clang" \
            CXX="clang++" \
            CFLAGS="$COMMON_CXXFLAGS" >/dev/null
        clang++ -shared -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 \
            -Wl,-install_name,@rpath/libraw_r.dylib \
            -o "$LIBRAW_DYLIB" \
            object/*.mt.o -lz
    )
    codesign --force --sign - "$LIBRAW_DYLIB" >/dev/null 2>&1 || true
fi

echo "Compiling Blix LibRaw bridge (libblix_libraw.dylib, arm64 + x86_64)..."
clang++ -std=c++17 -O3 -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 \
    -shared -fPIC -fvisibility=hidden \
    -I"$SRC_DIR" \
    -Wl,-install_name,@rpath/libblix_libraw.dylib \
    -Wl,-rpath,@loader_path \
    "$BRIDGE_SRC" \
    "$LIBRAW_DYLIB" \
    -o "$BRIDGE_DYLIB"

# Ensure bridge resolves libraw_r.dylib strictly relative to its own Frameworks directory
install_name_tool -change "@rpath/libraw_r.dylib" "@loader_path/libraw_r.dylib" "$BRIDGE_DYLIB"
codesign --force --sign - "$BRIDGE_DYLIB" >/dev/null 2>&1 || true

# Copy LibRaw license texts alongside build outputs for easy packaging/reference
cp -f "$SRC_DIR/LICENSE.LGPL" "$OUT_DIR/LICENSE.LGPL"
cp -f "$SRC_DIR/LICENSE.CDDL" "$OUT_DIR/LICENSE.CDDL"

printf "%s" "$EXPECTED_STAMP" > "$STAMP_FILE"
ls -lh "$LIBRAW_DYLIB" "$BRIDGE_DYLIB"
lipo -info "$LIBRAW_DYLIB" "$BRIDGE_DYLIB"
echo "Built Universal LibRaw ${LIBRAW_VERSION} successfully."
