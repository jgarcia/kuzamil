#!/usr/bin/env bash
# Builds build/Kuzamil.app: the SwiftPM executable wrapped as an agent app (no Dock icon).
# Usage: scripts/build-app.sh [debug|release]   (default: release)
set -euo pipefail

config="${1:-release}"
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

# The Command Line Tools toolchain can't build SwiftUI dependencies; default to Xcode's.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build -c "$config" --product Kuzamil
bin="$(swift build -c "$config" --show-bin-path)"

app="build/Kuzamil.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Kuzamil" "$app/Contents/MacOS/Kuzamil"
for bundle in "$bin"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$app/Contents/Resources/"
done

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Kuzamil</string>
  <key>CFBundleIdentifier</key><string>com.github.jgarcia.kuzamil</string>
  <key>CFBundleName</key><string>Kuzamil</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Kuzamil reads the tabs open in your browser and brings the one you pick to the front.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$app" >/dev/null
echo "Built $app"
