#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="NotchIsland"
VERSION="$(tr -d '[:space:]' < "${PROJECT_DIR}/VERSION")"
APP_BUNDLE="${NOTCH_APP_BUNDLE_OVERRIDE:-${PROJECT_DIR}/${APP_NAME}.app}"
ICON_ICNS="${PROJECT_DIR}/Assets/AppIcon.icns"
GUIDE_SCRIPT="${PROJECT_DIR}/scripts/generate_install_guide.swift"
GUIDE_FILENAME="首次打不开请点我（图文指南）.pdf"

DMG_FINAL="${PROJECT_DIR}/${APP_NAME}-${VERSION}.dmg"
ZIP_FINAL="${PROJECT_DIR}/${APP_NAME}-${VERSION}.zip"
ZIP_SHA256="${ZIP_FINAL}.sha256"
DMG_TMP_RW="${PROJECT_DIR}/.build/${APP_NAME}-rw.dmg"
STAGING_DIR="${PROJECT_DIR}/.build/dmg_staging"
ZIP_STAGE_ROOT="${PROJECT_DIR}/.build/zip_staging"
ZIP_STAGE_FOLDER="${ZIP_STAGE_ROOT}/${APP_NAME}-${VERSION}"

# 1. Build latest release .app with AppIcon.icns and bundled hook script
"${PROJECT_DIR}/build_app.sh"

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "Error: ${APP_BUNDLE} not found" >&2
    exit 1
fi

echo "Staging DMG & ZIP contents..."
rm -rf "${STAGING_DIR}" "${ZIP_STAGE_ROOT}" "${DMG_TMP_RW}" "${DMG_FINAL}" "${ZIP_FINAL}" "${ZIP_SHA256}"
mkdir -p "${STAGING_DIR}" "${ZIP_STAGE_FOLDER}"

# Generate beginner-friendly vector PDF guide (never blocked by macOS Gatekeeper)
GUIDE_TMP="${PROJECT_DIR}/.build/${GUIDE_FILENAME}"
if [[ -f "${GUIDE_SCRIPT}" ]]; then
    swift "${GUIDE_SCRIPT}" "${GUIDE_TMP}" "${VERSION}"
fi

# Populate DMG staging folder
cp -R "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"
if [[ -f "${GUIDE_TMP}" ]]; then
    cp "${GUIDE_TMP}" "${STAGING_DIR}/${GUIDE_FILENAME}"
fi
if [[ -f "${ICON_ICNS}" ]]; then
    cp "${ICON_ICNS}" "${STAGING_DIR}/.VolumeIcon.icns"
fi

# Populate ZIP staging folder (recommended download — macOS never blocks unzipping)
cp -R "${APP_BUNDLE}" "${ZIP_STAGE_FOLDER}/${APP_NAME}.app"
ln -s /Applications "${ZIP_STAGE_FOLDER}/Applications"
if [[ -f "${GUIDE_TMP}" ]]; then
    cp "${GUIDE_TMP}" "${ZIP_STAGE_FOLDER}/${GUIDE_FILENAME}"
fi

echo "Creating beginner-friendly ZIP archive..."
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "${ZIP_STAGE_FOLDER}" "${ZIP_FINAL}"
(cd "${PROJECT_DIR}" && /usr/bin/shasum -a 256 "$(basename "${ZIP_FINAL}")" > "${ZIP_SHA256}")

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

rm -rf "${STAGING_DIR}" "${ZIP_STAGE_ROOT}" "${DMG_TMP_RW}" "${GUIDE_TMP}"

echo "Verifying DMG integrity..."
hdiutil verify "${DMG_FINAL}" >/dev/null

echo "Packages ready:"
ls -lh "${ZIP_FINAL}" "${ZIP_SHA256}" "${DMG_FINAL}"
echo "SHA-256: $(cat "${ZIP_SHA256}")"
