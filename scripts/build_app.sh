#!/bin/bash
# Builds dist/ZFight.app (Apple Silicon, release) and signs it.
#
#   scripts/build_app.sh                 ad-hoc signature (runs on this Mac)
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build_app.sh
#                                        Developer ID + hardened runtime, ready for notarisation
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP=dist/ZFight.app

swift build -c release --arch arm64 --product ZFight
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ZFight" "$APP/Contents/MacOS/ZFight"
cp Sources/ZFight/Resources/theme.json Sources/ZFight/Resources/models.json "$APP/Contents/Resources/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

ICONSET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make_icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

strip -x "$APP/Contents/MacOS/ZFight" 2>/dev/null || true

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --entitlements Packaging/ZFight.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
