#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

echo "→ Building release binary..."
swift build -c release

APP="blackboard.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"

cp ".build/release/blackboard" "$APP/Contents/MacOS/blackboard"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>blackboard</string>
    <key>CFBundleDisplayName</key><string>blackboard</string>
    <key>CFBundleIdentifier</key><string>com.local.blackboard</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleExecutable</key><string>blackboard</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo "→ Ad-hoc signing..."
codesign --force --deep --sign - "$APP"

echo "✓ Built $APP"
echo "  Run: open $APP"
echo "  Toggle: tap the 🌐/fn key"
