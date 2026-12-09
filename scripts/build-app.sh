#!/bin/bash
# Builds S3 Backup.app into ./build using SwiftPM and ad-hoc signs it.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/S3 Backup.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/S3Backup" "$APP/Contents/MacOS/S3Backup"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# App icon. The source is Icon/AppIcon.icon (Icon Composer, Liquid Glass). With Xcode installed,
# tools/make_icon.sh compiles it to Resources/Assets.car + AppIcon.icns. Without Xcode, the flat
# design/icon/AppIcon-flat.svg is rendered to Resources/AppIcon.icns instead.
if xcrun --find actool >/dev/null 2>&1; then
    CAR="Resources/Assets.car"
    if [[ ! -f "$CAR" || -n "$(find Icon/AppIcon.icon -newer "$CAR" | head -1)" ]]; then
        tools/make_icon.sh
    fi
    cp "$CAR" "$APP/Contents/Resources/"
elif [[ ! -f Resources/AppIcon.icns || design/icon/AppIcon-flat.svg -nt Resources/AppIcon.icns ]]; then
    swift tools/svg_to_icns.swift design/icon/AppIcon-flat.svg Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Sign with a stable identity when available (see create-signing-identity.sh), else ad-hoc.
IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && security find-identity -p codesigning 2>/dev/null | grep -q "S3 Backup Local Signing"; then
    IDENTITY="S3 Backup Local Signing"
fi
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Signed with: ${IDENTITY:-ad-hoc}"

echo "Built $APP"
echo "Run it with: open \"$APP\""
