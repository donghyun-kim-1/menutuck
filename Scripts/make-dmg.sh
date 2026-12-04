#!/usr/bin/env bash
# Builds a universal (arm64 + x86_64) MenuTuck.app and packs it into a drag-to-install disk image.
#
#   Scripts/make-dmg.sh                    # ./build/MenuTuck-<version>.dmg
#   VERSION=0.2.0 Scripts/make-dmg.sh
#   NOTARY_PROFILE=<keychain profile> SIGN_IDENTITY="Developer ID Application: …" Scripts/make-dmg.sh
#
# Without a Developer ID identity and notarization, Gatekeeper on other Macs blocks the first
# launch: right-click › Open, or allow it under System Settings › Privacy & Security.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$ROOT/build}"
VERSION="${VERSION:-0.1.0}"
export VERSION OUT
UNIVERSAL=1 INSTALL=0 "$ROOT/Scripts/build-app.sh" >/dev/null
APP="$OUT/MenuTuck.app"

echo "==> architectures: $(lipo -archs "$APP/Contents/MacOS/MenuTuck")"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/MenuTuck.app"
ln -s /Applications "$STAGE/Applications"

DMG="$OUT/MenuTuck-$VERSION.dmg"
rm -f "$DMG"
echo "==> creating $DMG"
hdiutil create -quiet -volname "MenuTuck $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

# Sign the image with the same identity as the app.
IDENTITY="$(codesign -dvv "$APP" 2>&1 | awk -F= '/^Authority=/ && !found {print $2; found = 1}')"
if [[ -n "$IDENTITY" ]]; then
  codesign --force --timestamp=none --sign "$IDENTITY" "$DMG"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> notarizing"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

hdiutil verify -quiet "$DMG"
# File name only, so the checksum file can be published without the local path.
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")") | tee "$DMG.sha256"
echo "$DMG"
