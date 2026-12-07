#!/bin/zsh
# Builds Finances.app into ./build. Usage: scripts/build-app.sh [--open | --install]
# --install copies it to /Applications (where the MCP server is connected from) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Finances 2>&1 | grep -v "ld: warning" || true
swift build -c release --product finances-mcp 2>&1 | grep -v "ld: warning" || true
BIN="$(swift build -c release --product Finances --show-bin-path)/Finances"
[[ -x "$BIN" ]] || { echo "Build failed"; exit 1; }
APP=build/Finances.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Finances"
# The MCP server for Claude travels inside the app (see docs/mcp.md).
cp "$(dirname "$BIN")/finances-mcp" "$APP/Contents/MacOS/finances-mcp"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Finances</string>
  <key>CFBundleDisplayName</key><string>Finances</string>
  <key>CFBundleIdentifier</key><string>local.finances.app</string>
  <key>CFBundleExecutable</key><string>Finances</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
if [[ "${1:-}" == "--open" ]]; then open "$APP"; fi
if [[ "${1:-}" == "--install" ]]; then
  pkill -x Finances || true
  sleep 1
  rm -rf /Applications/Finances.app
  ditto "$APP" /Applications/Finances.app
  open /Applications/Finances.app
  echo "Installed /Applications/Finances.app"
fi
