#!/bin/zsh
# Builds Financy.app for both Apple silicon and Intel Macs and packs it into build/Financy-<version>.dmg,
# the file attached to a GitHub release. Usage: scripts/make-dmg.sh
# The app is signed ad hoc, not with an Apple Developer ID, so macOS asks before opening a downloaded copy
# (System Settings › Privacy & Security › Open Anyway).
set -euo pipefail
cd "$(dirname "$0")/.."

# Both builds land in the same folder, so the other Mac's binaries are built first and set aside.
HOST="$(uname -m)"
if [[ "$HOST" == "arm64" ]]; then OTHER=x86_64; else OTHER=arm64; fi
SIDE="$(mktemp -d)"
trap 'rm -rf "$SIDE"' EXIT
for PRODUCT in Financy financy-mcp; do
  swift build -c release --product "$PRODUCT" --triple "$OTHER-apple-macosx15.0" 2>&1 | grep -v "ld: warning" || true
done
BIN="$(swift build -c release --triple "$OTHER-apple-macosx15.0" --show-bin-path)"
for PRODUCT in Financy financy-mcp; do
  [[ "$(lipo -archs "$BIN/$PRODUCT")" == "$OTHER" ]] || { echo "No $OTHER build of $PRODUCT"; exit 1; }
  cp "$BIN/$PRODUCT" "$SIDE/$PRODUCT"
done

scripts/build-app.sh
APP=build/Financy.app
for PRODUCT in Financy financy-mcp; do
  [[ "$(lipo -archs "$APP/Contents/MacOS/$PRODUCT")" == "$HOST" ]] || { echo "No $HOST build of $PRODUCT"; exit 1; }
  lipo -create "$APP/Contents/MacOS/$PRODUCT" "$SIDE/$PRODUCT" -output "$SIDE/$PRODUCT.universal"
  mv "$SIDE/$PRODUCT.universal" "$APP/Contents/MacOS/$PRODUCT"
done
codesign --force --sign - "$APP/Contents/MacOS/financy-mcp"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

# The disk image shows the app beside a shortcut to Applications, to drag one onto the other.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="build/Financy-$VERSION.dmg"
STAGE="$SIDE/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Financy.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Financy $VERSION" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
echo "Built $DMG ($(lipo -archs "$APP/Contents/MacOS/Financy"))"
