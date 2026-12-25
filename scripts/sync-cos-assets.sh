#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ASSETS_DIR="${ROOT_DIR}/site/assets"
COS_ALIAS="${COS_ALIAS:-kaynw}"
COS_PREFIX="${COS_PREFIX:-blix}"
CACHE_CONTROL="${CACHE_CONTROL:-public, max-age=604800}"

if ! command -v coscli >/dev/null 2>&1; then
    echo "Error: coscli is not installed or not in PATH." >&2
    exit 1
fi

if [[ ! -d "$ASSETS_DIR" ]]; then
    echo "Error: assets directory not found: $ASSETS_DIR" >&2
    exit 1
fi

shopt -s nullglob
FILES=("$ASSETS_DIR"/*.webp "$ASSETS_DIR"/*.png)
if [[ ${#FILES[@]} -eq 0 ]]; then
    echo "No .webp or .png files found in $ASSETS_DIR" >&2
    exit 1
fi

echo "Syncing ${#FILES[@]} website assets to cos://${COS_ALIAS}/${COS_PREFIX}/ ..."
for FILE in "${FILES[@]}"; do
    BASE="$(basename "$FILE")"
    case "$BASE" in
        *.webp) MIME="image/webp" ;;
        *.png)  MIME="image/png" ;;
        *)      MIME="application/octet-stream" ;;
    esac
    echo "  -> ${BASE} (${MIME})"
    coscli cp "$FILE" "cos://${COS_ALIAS}/${COS_PREFIX}/${BASE}" \
        --process-log=false \
        --fail-output=false \
        --disable-log \
        --meta "Cache-Control:${CACHE_CONTROL}#Content-Type:${MIME}"
done

echo "Done syncing website assets to cos://${COS_ALIAS}/${COS_PREFIX}/."
