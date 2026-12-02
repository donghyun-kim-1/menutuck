#!/usr/bin/env bash
# Builds MenuTuck.app from the Swift package.
#
#   Scripts/build-app.sh                 # release build, ad-hoc signed, ./build/MenuTuck.app
#   UNIVERSAL=1 Scripts/build-app.sh     # arm64 + x86_64
#   SIGN_IDENTITY="Developer ID Application: …" Scripts/build-app.sh
#
# Ad-hoc signatures change on every build, and macOS ties Accessibility / Screen Recording
# grants to the signature, so permissions may need re-granting after each ad-hoc rebuild.
# Signing with a real identity keeps the grants.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
OUT="${OUT:-$ROOT/build}"
# Default identity, in order of preference:
#   1. "Apple Development" (free personal team in Xcode › Settings › Accounts). Stable across rebuilds.
#   2. "MenuTuck Local Signing" (see create-local-signing-identity.sh): stable, self-signed.
#   3. ad-hoc.
# The SHA-1 hash is used so several certificates with the same name are not ambiguous.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  APPLE_DEV="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development/ {print $2; exit}')"
  if [[ -n "$APPLE_DEV" ]]; then
    SIGN_IDENTITY="$APPLE_DEV"
  elif security find-certificate -c "MenuTuck Local Signing" >/dev/null 2>&1; then
    SIGN_IDENTITY="MenuTuck Local Signing"
  else
    SIGN_IDENTITY="-"
  fi
fi
VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"

ARCH_ARGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_ARGS=(--arch arm64 --arch x86_64)
fi

echo "==> swift build -c $CONFIG ${ARCH_ARGS[*]-}"
swift build --package-path "$ROOT" -c "$CONFIG" ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"}
BIN_DIR="$(swift build --package-path "$ROOT" -c "$CONFIG" ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"} --show-bin-path)"

APP="$OUT/MenuTuck.app"
echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MenuTuck" "$APP/Contents/MacOS/MenuTuck"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
  "$ROOT/Packaging/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
cp "$ROOT/Packaging/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "==> signing ($SIGN_IDENTITY)"
codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --deep --verbose=1 "$APP"

# INSTALL=1 copies the app to /Applications. On macOS 27 this matters: while items are hidden,
# the system also hides the menu bar items of apps run from anywhere else, MenuTuck's toggle included.
if [[ "${INSTALL:-0}" == "1" ]]; then
  echo "==> installing to /Applications"
  osascript -e 'tell application id "dev.menutuck.MenuTuck" to quit' >/dev/null 2>&1 || true
  sleep 1
  ditto "$APP" /Applications/MenuTuck.app
  codesign --verify --strict /Applications/MenuTuck.app
  APP=/Applications/MenuTuck.app
fi

echo "$APP"
