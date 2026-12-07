#!/usr/bin/env bash
set -euo pipefail

# NotchIsland One-Line Installer / Updater (Zero Gatekeeper Quarantine)
# Usage: curl -fsSL https://raw.githubusercontent.com/16655355004/NotchIsland/main/install.sh | bash

REPO="16655355004/NotchIsland"
APP_NAME="NotchIsland.app"
API_URL="https://api.github.com/repos/${REPO}/releases/latest"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: NotchIsland only supports macOS 14.0+." >&2
    exit 1
fi

echo "==> 正在查询 NotchIsland 最新版本..."
RELEASE_JSON="$(curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: NotchIsland-Installer" "${API_URL}")"

read -r TAG_NAME ZIP_URL SHA_URL < <(
    python3 -c '
import json, sys
data = json.loads(sys.stdin.read())
tag = data.get("tag_name", "")
zip_url = ""
sha_url = ""
for asset in data.get("assets", []):
    name = asset.get("name", "")
    url = asset.get("browser_download_url", "")
    if name.endswith(".zip") and "NotchIsland" in name:
        zip_url = url
    elif name.endswith(".zip.sha256") and "NotchIsland" in name:
        sha_url = url
print(tag, zip_url, sha_url)
' <<< "${RELEASE_JSON}"
)

if [[ -z "${ZIP_URL}" ]]; then
    echo "Error: 未在最新 Release 中找到 NotchIsland ZIP 安装包。" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d -t notchisland-install)"
cleanup() {
    rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

ZIP_FILE="${TMP_DIR}/NotchIsland-${TAG_NAME}.zip"
echo "==> 正在下载 NotchIsland ${TAG_NAME}..."
curl -fL --progress-bar "${ZIP_URL}" -o "${ZIP_FILE}"

if [[ -n "${SHA_URL}" ]]; then
    echo "==> 正在校验 SHA-256..."
    EXPECTED_SHA="$(curl -fsSL "${SHA_URL}" | awk '{print $1}')"
    ACTUAL_SHA="$(/usr/bin/shasum -a 256 "${ZIP_FILE}" | awk '{print $1}')"
    if [[ -n "${EXPECTED_SHA}" && "${EXPECTED_SHA}" != "${ACTUAL_SHA}" ]]; then
        echo "Error: SHA-256 校验失败（期望 ${EXPECTED_SHA}，实际 ${ACTUAL_SHA}）。" >&2
        exit 1
    fi
    echo "    SHA-256 校验通过 ✓"
fi

echo "==> 正在解压安装包..."
EXTRACT_DIR="${TMP_DIR}/extracted"
mkdir -p "${EXTRACT_DIR}"
/usr/bin/ditto -x -k "${ZIP_FILE}" "${EXTRACT_DIR}"

FOUND_APP="$(find "${EXTRACT_DIR}" -maxdepth 3 -name "${APP_NAME}" -type d | head -n 1)"
if [[ -z "${FOUND_APP}" || ! -d "${FOUND_APP}" ]]; then
    echo "Error: 解压包内未找到 ${APP_NAME}。" >&2
    exit 1
fi

if [[ -w "/Applications" ]]; then
    TARGET_DIR="/Applications"
else
    TARGET_DIR="${HOME}/Applications"
    mkdir -p "${TARGET_DIR}"
fi
TARGET_APP="${TARGET_DIR}/${APP_NAME}"

# Gracefully close existing instance if running
if pgrep -x "NotchIsland" >/dev/null 2>&1; then
    echo "==> 正在关闭旧版 NotchIsland..."
    pkill -x "NotchIsland" || true
    sleep 0.5
fi

echo "==> 正在安装到 ${TARGET_APP}..."
BACKUP_APP="${TMP_DIR}/NotchIsland-backup.app"
if [[ -d "${TARGET_APP}" ]]; then
    mv "${TARGET_APP}" "${BACKUP_APP}"
fi

if mv "${FOUND_APP}" "${TARGET_APP}"; then
    /usr/bin/xattr -dr com.apple.quarantine "${TARGET_APP}" 2>/dev/null || true
    echo "==> 安装完成！正在启动 NotchIsland ${TAG_NAME}..."
    /usr/bin/open -a "${TARGET_APP}"
    echo "✅ NotchIsland ${TAG_NAME} 已启动（后续可在应用内一键自动更新）。"
else
    if [[ -d "${BACKUP_APP}" ]]; then
        mv "${BACKUP_APP}" "${TARGET_APP}" || true
    fi
    echo "Error: 安装失败，已自动恢复旧版本。" >&2
    exit 1
fi
