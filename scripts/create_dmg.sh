#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PORTAL_DIR="${PROJECT_DIR}/../public/public/pliw-notch"

cd "${PROJECT_DIR}"

./scripts/build_app.sh

APP_DIR="${PROJECT_DIR}/.build/Pliw Notch.app"
DMG_NAME="pliw-notch-Installer.dmg"
ZIP_NAME="pliw-notch.zip"
STAGING_DIR="${PROJECT_DIR}/.build/dmg-staging"

echo "💿 Creating ${DMG_NAME}..."
rm -rf "${STAGING_DIR}" "${PROJECT_DIR}/${DMG_NAME}" "${PROJECT_DIR}/${ZIP_NAME}"
mkdir -p "${STAGING_DIR}"
ditto "${APP_DIR}" "${STAGING_DIR}/Pliw Notch.app"
ln -s /Applications "${STAGING_DIR}/Applications"

hdiutil create \
    -volname "Pliw Notch" \
    -srcfolder "${STAGING_DIR}" \
    -ov -format UDZO \
    "${PROJECT_DIR}/${DMG_NAME}"

echo "🗜️ Creating ${ZIP_NAME}..."
ditto -c -k --sequesterRsrc --keepParent "${APP_DIR}" "${PROJECT_DIR}/${ZIP_NAME}"

rm -rf "${STAGING_DIR}"

if [ -d "${PROJECT_DIR}/../public/public" ]; then
    mkdir -p "${PORTAL_DIR}"
    cp -f "${PROJECT_DIR}/${DMG_NAME}" "${PORTAL_DIR}/${DMG_NAME}"
    cp -f "${PROJECT_DIR}/${ZIP_NAME}" "${PORTAL_DIR}/${ZIP_NAME}"
    echo "🚀 Synced installers to ${PORTAL_DIR}"
fi

ls -lh "${PROJECT_DIR}/${DMG_NAME}" "${PROJECT_DIR}/${ZIP_NAME}"
