#!/usr/bin/env bash
# Blix Official macOS One-Line Installer (https://blixfilm.app/install.sh)
# Usage:
#   curl -fsSL https://blixfilm.app/install.sh | bash
#   curl -fsSL https://cnb.cool/kaynw/blix/-/git/raw/main/site/install.sh | bash

set -euo pipefail

CNB_LATEST_DMG="https://cnb.cool/kaynw/blix/-/releases/latest/download/Blix-macos-universal.dmg"
GH_LATEST_DMG="https://github.com/knwgo/blix/releases/latest/download/Blix-macos-universal.dmg"
CNB_V014_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.1.4/blix-v0.1.4-macos-universal.zip"
GH_V014_ZIP="https://github.com/knwgo/blix/releases/download/v0.1.4/blix-v0.1.4-macos-universal.zip"
CNB_V013_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.1.3/blix-v0.1.3-macos-universal.zip"
GH_V013_ZIP="https://github.com/knwgo/blix/releases/download/v0.1.3/blix-v0.1.3-macos-universal.zip"
CNB_V012_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.1.2/blix-v0.1.2-macos-universal.zip"
GH_V012_ZIP="https://github.com/knwgo/blix/releases/download/v0.1.2/blix-v0.1.2-macos-universal.zip"
CNB_V011_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.1.1/blix-v0.1.1-macos-universal.zip"
GH_V011_ZIP="https://github.com/knwgo/blix/releases/download/v0.1.1/blix-v0.1.1-macos-universal.zip"
CNB_V010_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.1.0/blix-v0.1.0-macos-universal.zip"
GH_V010_ZIP="https://github.com/knwgo/blix/releases/download/v0.1.0/blix-v0.1.0-macos-universal.zip"
CNB_V009_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.0.9/blix-v0.0.9-macos-universal.zip"
GH_V009_ZIP="https://github.com/knwgo/blix/releases/download/v0.0.9/blix-v0.0.9-macos-universal.zip"
CNB_V008_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.0.8/blix-v0.0.8-macos-universal.zip"
GH_V008_ZIP="https://github.com/knwgo/blix/releases/download/v0.0.8/blix-v0.0.8-macos-universal.zip"
CNB_V007_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.0.7/blix-v0.0.7-macos-universal.zip"
GH_V007_ZIP="https://github.com/knwgo/blix/releases/download/v0.0.7/blix-v0.0.7-macos-universal.zip"
CNB_V006_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.0.6/blix-v0.0.6-macos-universal.zip"
GH_V006_ZIP="https://github.com/knwgo/blix/releases/download/v0.0.6/blix-v0.0.6-macos-universal.zip"
CNB_LEGACY_ARM64_ZIP="https://cnb.cool/kaynw/blix/-/releases/download/v0.0.5/blix-v0.0.5-macos-arm64.zip"
GH_LEGACY_ARM64_ZIP="https://github.com/knwgo/blix/releases/download/v0.0.5/blix-v0.0.5-macos-arm64.zip"

TMP_DIR=""
MOUNT_DIR=""

if [[ -t 1 ]]; then
  C_AMBER=$'\033[38;5;179m'
  C_GREEN=$'\033[38;5;71m'
  C_RED=$'\033[38;5;167m'
  C_DIM=$'\033[38;5;245m'
  C_BOLD=$'\033[1m'
  C_RESET=$'\033[0m'
else
  C_AMBER=""
  C_GREEN=""
  C_RED=""
  C_DIM=""
  C_BOLD=""
  C_RESET=""
fi

info() { printf "%s==>%s %s\n" "${C_AMBER}" "${C_RESET}" "$1"; }
ok()   { printf "%s✓%s %s\n" "${C_GREEN}" "${C_RESET}" "$1"; }
err()  { printf "%s✕ %s%s\n" "${C_RED}" "$1" "${C_RESET}" >&2; }

cleanup() {
  if [[ -n "${MOUNT_DIR:-}" && -d "${MOUNT_DIR}" ]]; then
    hdiutil detach "${MOUNT_DIR}" -quiet -force >/dev/null 2>&1 || true
    MOUNT_DIR=""
  fi
  if [[ -n "${TMP_DIR:-}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}" >/dev/null 2>&1 || true
    TMP_DIR=""
  fi
}

trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

printf "\n%s%sBLIX%s %s— 原生 macOS 胶片暗房自动安装程序 (macOS Installer)%s\n\n" \
  "${C_BOLD}" "${C_AMBER}" "${C_RESET}" "${C_DIM}" "${C_RESET}"

# 1. Check OS == Darwin
OS_NAME="$(uname -s)"
if [[ "${OS_NAME}" != "Darwin" ]]; then
  err "当前系统不是 macOS (${OS_NAME}) / Unsupported OS: ${OS_NAME}"
  printf "  Blix 是基于 Swift 与 Metal 构建的原生 macOS 暗房应用，支持 macOS 14.0+（Apple 芯片与 Intel）。\n" >&2
  printf "  Blix is a native Swift & Metal app requiring macOS 14.0+ (Apple silicon & Intel).\n" >&2
  exit 1
fi

# 2. Check supported macOS architecture (Apple Silicon arm64 or Intel x86_64)
ARCH_NAME="$(uname -m)"
IS_APPLE_SILICON=0
CHIP_LABEL=""
if [[ "${ARCH_NAME}" == "arm64" || "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" == "1" ]]; then
  IS_APPLE_SILICON=1
  CHIP_LABEL="Apple Silicon"
elif [[ "${ARCH_NAME}" == "x86_64" ]]; then
  CHIP_LABEL="Intel"
else
  err "不支持的处理器架构 (${ARCH_NAME}) / Unsupported architecture: ${ARCH_NAME}"
  printf "  Blix 支持配备 Apple 芯片或 Intel 处理器的 Mac（macOS 14.0+）。\n" >&2
  printf "  Blix supports Macs with Apple silicon or an Intel processor (macOS 14.0+).\n" >&2
  exit 1
fi

# 3. Check macOS 14.0+
MACOS_VER="$(sw_vers -productVersion 2>/dev/null || echo "0.0")"
MACOS_MAJOR="${MACOS_VER%%.*}"
if [[ ! "${MACOS_MAJOR}" =~ ^[0-9]+$ ]] || (( MACOS_MAJOR < 14 )); then
  err "系统版本过低 (macOS ${MACOS_VER}) / macOS 14.0 Sonoma or newer is required"
  printf "  请先将 macOS 升级至 14.0 或更高版本后再安装 Blix。\n" >&2
  exit 1
fi

ok "环境检测通过：macOS ${MACOS_VER} (${CHIP_LABEL})"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/blix-install.XXXXXX")"
DMG_FILE="${TMP_DIR}/Blix-macos-universal.dmg"
ZIP_FILE="${TMP_DIR}/blix-macos-universal.zip"
PKG_TYPE=""
PKG_PATH=""

CURL_PROGRESS=("-sS")
if [[ -t 2 ]]; then
  CURL_PROGRESS=("-#")
fi

try_download() {
  local label="$1"
  local url="$2"
  local out="$3"
  rm -f "${out}"
  info "正在从 ${label} 下载安装包..."
  if curl -fL --connect-timeout 8 --retry 2 "${CURL_PROGRESS[@]}" -o "${out}" "${url}"; then
    if [[ -s "${out}" ]]; then
      return 0
    fi
  fi
  rm -f "${out}"
  return 1
}

# 4. Download latest Universal DMG (CNB -> GitHub), with v0.1.4 / v0.1.3 / v0.1.2 / v0.1.1 / v0.1.0 / v0.0.9 / v0.0.8 / v0.0.7 / v0.0.6 Universal ZIP fallback
#    (and legacy v0.0.5 arm64-only ZIP fallback strictly gated to Apple Silicon Macs)
if try_download "国内高速源 (CNB .dmg)" "${CNB_LATEST_DMG}" "${DMG_FILE}"; then
  PKG_TYPE="dmg"
  PKG_PATH="${DMG_FILE}"
elif try_download "海外源 (GitHub .dmg)" "${GH_LATEST_DMG}" "${DMG_FILE}"; then
  PKG_TYPE="dmg"
  PKG_PATH="${DMG_FILE}"
elif try_download "国内高速源 (CNB v0.1.4 .zip)" "${CNB_V014_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.1.4 .zip)" "${GH_V014_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.1.3 .zip)" "${CNB_V013_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.1.3 .zip)" "${GH_V013_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.1.2 .zip)" "${CNB_V012_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.1.2 .zip)" "${GH_V012_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.1.1 .zip)" "${CNB_V011_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.1.1 .zip)" "${GH_V011_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.1.0 .zip)" "${CNB_V010_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.1.0 .zip)" "${GH_V010_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.0.9 .zip)" "${CNB_V009_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.0.9 .zip)" "${GH_V009_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.0.8 .zip)" "${CNB_V008_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.0.8 .zip)" "${GH_V008_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.0.7 .zip)" "${CNB_V007_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.0.7 .zip)" "${GH_V007_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "国内高速源 (CNB v0.0.6 .zip)" "${CNB_V006_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif try_download "海外源 (GitHub v0.0.6 .zip)" "${GH_V006_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif [[ "${IS_APPLE_SILICON}" == "1" ]] && try_download "国内高速源 (CNB v0.0.5 .zip)" "${CNB_LEGACY_ARM64_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
elif [[ "${IS_APPLE_SILICON}" == "1" ]] && try_download "海外源 (GitHub v0.0.5 .zip)" "${GH_LEGACY_ARM64_ZIP}" "${ZIP_FILE}"; then
  PKG_TYPE="zip"
  PKG_PATH="${ZIP_FILE}"
else
  err "下载失败，请检查网络连接 / Download failed from both CNB and GitHub mirrors."
  printf "  你也可以在浏览器中手动下载：https://blixfilm.app\n" >&2
  exit 1
fi

# 5. Extract Blix.app from DMG or ZIP
SRC_APP=""
if [[ "${PKG_TYPE}" == "dmg" ]]; then
  info "正在挂载安装包 (Mounting DMG)..."
  MOUNT_DIR="${TMP_DIR}/mnt"
  mkdir -p "${MOUNT_DIR}"
  hdiutil attach "${PKG_PATH}" -nobrowse -readonly -quiet -mountpoint "${MOUNT_DIR}"
  SRC_APP="${MOUNT_DIR}/Blix.app"
else
  info "正在解压安装包 (Extracting archive)..."
  UNZIP_DIR="${TMP_DIR}/unzip"
  mkdir -p "${UNZIP_DIR}"
  ditto -x -k "${PKG_PATH}" "${UNZIP_DIR}"
  SRC_APP="${UNZIP_DIR}/Blix.app"
fi

if [[ ! -d "${SRC_APP}" ]]; then
  err "安装包内未找到 Blix.app / Blix.app not found inside downloaded package."
  exit 1
fi

# 6. Determine install target (/Applications -> ~/Applications fallback)
DEST_DIR="/Applications"
if [[ ! -w "/Applications" ]] || { [[ -e "/Applications/Blix.app" ]] && [[ ! -w "/Applications/Blix.app" ]]; }; then
  DEST_DIR="${HOME}/Applications"
  mkdir -p "${DEST_DIR}"
fi
DEST_APP="${DEST_DIR}/Blix.app"

# Gently close running Blix instance before replacing bundle
if pgrep -f "Blix.app/Contents/MacOS/" >/dev/null 2>&1; then
  info "检测到 Blix 正在运行，正在安全退出以完成更新..."
  osascript -e 'tell application "Blix" to quit' >/dev/null 2>&1 || true
  sleep 1
fi

info "正在安装至 ${DEST_APP}..."
rm -rf "${DEST_APP}"
ditto "${SRC_APP}" "${DEST_APP}"

# 7. Clear Gatekeeper quarantine attribute so first launch never triggers "damaged" alert
xattr -cr "${DEST_APP}" 2>/dev/null || true

# Detach DMG before launching app
if [[ -n "${MOUNT_DIR:-}" && -d "${MOUNT_DIR}" ]]; then
  hdiutil detach "${MOUNT_DIR}" -quiet -force >/dev/null 2>&1 || true
  MOUNT_DIR=""
fi

printf "\n"
ok "Blix 已安装完成并解除首次打开限制！(${DEST_APP})"
ok "Blix installed and ready to launch! (${DEST_APP})"
info "正在启动 Blix..."
open "${DEST_APP}" || true
