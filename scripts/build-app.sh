#!/bin/zsh
# Builds Financy.app into ./build. Usage: scripts/build-app.sh [--open | --install]
# --install copies it to /Applications (where the MCP server is connected from) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Financy 2>&1 | grep -v "ld: warning" || true
swift build -c release --product financy-mcp 2>&1 | grep -v "ld: warning" || true
BIN="$(swift build -c release --product Financy --show-bin-path)/Financy"
[[ -x "$BIN" ]] || { echo "Build failed"; exit 1; }
APP=build/Financy.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Financy"
# The MCP server for Claude travels inside the app (see docs/mcp.md).
cp "$(dirname "$BIN")/financy-mcp" "$APP/Contents/MacOS/financy-mcp"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Financy</string>
  <key>CFBundleDisplayName</key><string>Financy</string>
  <key>CFBundleIdentifier</key><string>local.finances.app</string>
  <key>CFBundleExecutable</key><string>Financy</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.7</string>
  <key>CFBundleVersion</key><string>9</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
  <key>UTExportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>local.finances.app.sidebar-row</string>
    <key>UTTypeDescription</key><string>Financy sidebar row</string>
    <key>UTTypeConformsTo</key><array><string>public.data</string></array>
  </dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
if [[ "${1:-}" == "--open" ]]; then open "$APP"; fi
if [[ "${1:-}" == "--install" ]]; then
  # The app was called Finances before; that copy would open the same data, so it goes.
  pkill -x Financy || true
  pkill -x Finances || true
  sleep 1
  rm -rf /Applications/Financy.app
  if [[ -d /Applications/Finances.app ]]; then
    rm -rf /Applications/Finances.app
    echo "Removed /Applications/Finances.app. A connector set up under the old name needs its path changed (docs/mcp.md)."
  fi
  ditto "$APP" /Applications/Financy.app
  open /Applications/Financy.app
  echo "Installed /Applications/Financy.app"
fi
