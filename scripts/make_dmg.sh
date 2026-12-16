#!/bin/bash
# Packs dist/ZFight.app into dist/ZFight-<version>.dmg (drag to Applications).
# With NOTARY_PROFILE set (a `xcrun notarytool store-credentials` profile) it also notarises
# and staples the disk image. That needs full Xcode and a Developer ID signature.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
APP=dist/ZFight.app
DMG="dist/ZFight-$VERSION.dmg"
[[ -d "$APP" ]] || scripts/build_app.sh

STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "ZFight" -srcfolder "$STAGE" -fs HFS+ -format ULFO -ov "$DMG" >/dev/null
rm -rf "$STAGE"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
