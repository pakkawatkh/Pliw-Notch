#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${PROJECT_DIR}"

if [ -z "${DEVELOPER_DIR}" ] && [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

echo "🔨 Building pliw-notch (Release mode)..."
swift build -c release -Xswiftc -cross-module-optimization

RELEASE_BIN="${PROJECT_DIR}/.build/release/pliw-notch"
# Build inside .build/ so LaunchServices & macOS never see a duplicate .app in the repo root
APP_DIR="${PROJECT_DIR}/.build/Pliw Notch.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "📦 Assembling Pliw Notch.app bundle..."
rm -rf "${PROJECT_DIR}/Pliw Notch.app" "${APP_DIR}"
mkdir -p "${MACOS_DIR}"
mkdir -p "${RESOURCES_DIR}"

cp "${RELEASE_BIN}" "${MACOS_DIR}/pliw-notch"
strip "${MACOS_DIR}/pliw-notch"
chmod +x "${MACOS_DIR}/pliw-notch"

if [ -f "${PROJECT_DIR}/Resources/AppIcon.icns" ]; then
    cp "${PROJECT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat << 'EOF' > "${CONTENTS_DIR}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>pliw-notch</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.pliw-notch</string>
    <key>CFBundleName</key>
    <string>Pliw Notch</string>
    <key>CFBundleDisplayName</key>
    <string>Pliw Notch</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.3</string>
    <key>CFBundleVersion</key>
    <string>1.2.3</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>Pliw Notch needs access to your Photos library so you can browse, drag photos out, and drop images directly into Photos.</string>
    <key>NSPhotoLibraryAddUsageDescription</key>
    <string>Pliw Notch needs permission to save dropped images and videos into your Photos library.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Pliw Notch needs permission to ask Finder to move selected files and folders to the Trash.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CADisableMinimumFrameDuration</key>
    <true/>
    <key>CADisableMinimumFrameDurationOnPhone</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "🔏 Code signing app bundle with persistent PliwDeveloper certificate..."
SIGN_CERT="PliwDeveloper"
if ! security find-identity -v -p codesigning | grep -q "\"${SIGN_CERT}\""; then
    if security find-identity -v -p codesigning | grep -q "\"MonkeyToolsDeveloper\""; then
        SIGN_CERT="MonkeyToolsDeveloper"
    else
        echo "❌ No persistent PliwDeveloper codesigning identity found!"
        exit 1
    fi
fi

codesign --force --deep --sign "${SIGN_CERT}" "${APP_DIR}"
codesign --verify --deep --strict "${APP_DIR}"

echo "✅ Successfully built & signed: ${APP_DIR}"

if [ -z "${SKIP_INSTALL}" ]; then
    echo "📲 Updating /Applications/Pliw Notch.app..."
    pkill -9 -x "pliw-notch" || true
    rm -rf "/Applications/Pliw Notch.app"
    ditto "${APP_DIR}" "/Applications/Pliw Notch.app"
    touch "/Applications/Pliw Notch.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Pliw Notch.app" >/dev/null 2>&1 || true
    echo "🎉 Updated /Applications/Pliw Notch.app"
else
    echo "⏭️ Skipping install to /Applications because SKIP_INSTALL is set."
fi
