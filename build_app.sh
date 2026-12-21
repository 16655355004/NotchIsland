#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="NotchIsland"
APP_VERSION="$(tr -d '[:space:]' < "${PROJECT_DIR}/VERSION")"
APP_BUNDLE="${NOTCH_APP_BUNDLE_OVERRIDE:-${PROJECT_DIR}/${APP_NAME}.app}"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICON_ICNS="${PROJECT_DIR}/Assets/AppIcon.icns"

echo "Building ${APP_NAME} (release)..."
cd "${PROJECT_DIR}"
swift build -c release

BIN_PATH="${PROJECT_DIR}/.build/release/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: compiled binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

if [[ -f "${ICON_ICNS}" ]]; then
    cp "${ICON_ICNS}" "${RESOURCES_DIR}/AppIcon.icns"
fi

for logo in logo-gemini.png logo-claude.png logo-openai.png; do
    if [[ -f "${PROJECT_DIR}/Assets/${logo}" ]]; then
        cp "${PROJECT_DIR}/Assets/${logo}" "${RESOURCES_DIR}/${logo}"
    fi
done

for hook_script in agy_status_hook.py chatgpt_status_hook.py; do
    if [[ -f "${PROJECT_DIR}/hooks/${hook_script}" ]]; then
        cp "${PROJECT_DIR}/hooks/${hook_script}" "${RESOURCES_DIR}/${hook_script}"
        chmod +x "${RESOURCES_DIR}/${hook_script}"
    fi
done

cat > "${CONTENTS_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>NotchIsland</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.dwh.NotchIsland</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NotchIsland</string>
    <key>CFBundleDisplayName</key>
    <string>NotchIsland</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>25</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Prefer a stable code-signing certificate so macOS TCC permissions (e.g. Accessibility for
# the text selection assistant) persist automatically across app updates instead of breaking
# on every rebuild due to ad-hoc CDHash changes.
resolve_signing_identity() {
    if [[ -n "${NOTCH_CODESIGN_IDENTITY:-}" ]]; then
        echo "${NOTCH_CODESIGN_IDENTITY}"
        return
    fi

    local identities
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

    local hash=""
    hash="$(echo "${identities}" | awk '/"Developer ID Application:/ {print $2; exit}')"
    if [[ -n "${hash}" ]]; then
        echo "${hash}"
        return
    fi

    hash="$(echo "${identities}" | awk '/"Apple Development:/ {print $2; exit}')"
    if [[ -n "${hash}" ]]; then
        echo "${hash}"
        return
    fi

    hash="$(echo "${identities}" | awk '/"NotchIsland/ {print $2; exit}')"
    if [[ -n "${hash}" ]]; then
        echo "${hash}"
        return
    fi

    echo "-"
}

SIGN_IDENTITY="$(resolve_signing_identity)"
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    echo "Warning: No code-signing certificate found; falling back to ad-hoc signing (TCC permissions will reset on updates)."
    codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
else
    echo "Signing ${APP_BUNDLE} with stable certificate (${SIGN_IDENTITY})..."
    if ! codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"; then
        echo "Warning: Stable certificate signing failed; falling back to ad-hoc signing." >&2
        codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
    fi
fi

codesign -dr - "${APP_BUNDLE}" 2>&1 | sed 's/^/  [codesign] /' || true

# Refresh Finder icon cache for the bundle
touch "${APP_BUNDLE}"

echo "Done! App bundle ready at: ${APP_BUNDLE}"
