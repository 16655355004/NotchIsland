#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="NotchIsland"
VERSION="1.0.0"
APP_BUNDLE="${PROJECT_DIR}/${APP_NAME}.app"
ICON_ICNS="${PROJECT_DIR}/Assets/AppIcon.icns"
DMG_FINAL="${PROJECT_DIR}/${APP_NAME}-${VERSION}.dmg"
DMG_TMP_RW="${PROJECT_DIR}/.build/${APP_NAME}-rw.dmg"
STAGING_DIR="${PROJECT_DIR}/.build/dmg_staging"

# 1. Build latest release .app with AppIcon.icns
"${PROJECT_DIR}/build_app.sh"

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "Error: ${APP_BUNDLE} not found" >&2
    exit 1
fi

echo "Staging DMG contents..."
rm -rf "${STAGING_DIR}" "${DMG_TMP_RW}" "${DMG_FINAL}"
mkdir -p "${STAGING_DIR}"

cp -R "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"

if [[ -f "${ICON_ICNS}" ]]; then
    cp "${ICON_ICNS}" "${STAGING_DIR}/.VolumeIcon.icns"
fi

echo "Creating writable DMG..."
hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDRW \
    -fs HFS+ \
    "${DMG_TMP_RW}" >/dev/null

# Attach writable DMG briefly to set custom Volume Icon attribute (if SetFile is installed)
MOUNT_POINT="/Volumes/${APP_NAME}"
if [[ -d "${MOUNT_POINT}" ]]; then
    hdiutil detach "${MOUNT_POINT}" -force >/dev/null 2>&1 || true
fi

ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "${DMG_TMP_RW}")"
DEVICE="$(echo "${ATTACH_OUT}" | awk '/^\/dev\// {print $1; exit}')"
MOUNT_DIR="$(echo "${ATTACH_OUT}" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -n "${MOUNT_DIR}" && -f "${MOUNT_DIR}/.VolumeIcon.icns" ]]; then
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a C "${MOUNT_DIR}" || true
        SetFile -a V "${MOUNT_DIR}/.VolumeIcon.icns" || true
    fi
fi

sync
if [[ -n "${DEVICE}" ]]; then
    hdiutil detach "${DEVICE}" -quiet || hdiutil detach "${DEVICE}" -force -quiet || true
fi

echo "Compressing final read-only DMG (UDZO)..."
hdiutil convert "${DMG_TMP_RW}" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -o "${DMG_FINAL}" >/dev/null

rm -rf "${STAGING_DIR}" "${DMG_TMP_RW}"

echo "Verifying DMG integrity..."
hdiutil verify "${DMG_FINAL}" >/dev/null

echo "DMG ready: ${DMG_FINAL}"
ls -lh "${DMG_FINAL}"
