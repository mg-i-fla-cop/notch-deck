#!/bin/bash
# Builds "NotchDeck.app" in build/. Needs the Apple Command Line Tools: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"
VERSION="0.3"
APP="build/NotchDeck.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>it.rocco.notchdeck</string>
  <key>CFBundleName</key><string>NotchDeck</string>
  <key>CFBundleExecutable</key><string>NotchDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>NotchDeck shows your next meetings.</string>
  <key>NSAppleEventsUsageDescription</key><string>NotchDeck connects your VPN and brings your terminal windows to the front.</string>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/NotchDeck"
codesign --force --sign - "$APP"
echo "Built: $PWD/$APP"
