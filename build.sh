#!/bin/bash
# Builds HoldAutoRepeater.app from main.swift using Apple's free Command Line Tools.
# Usage:  chmod +x build.sh && ./build.sh
set -e
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "swiftc not found. Install Apple's Command Line Tools first:"
    echo "    xcode-select --install"
    echo "Then run ./build.sh again."
    exit 1
fi

APP="HoldAutoRepeater.app"
ARCH="$(uname -m)"          # arm64 (Apple silicon) or x86_64 (Intel)

echo "Compiling for $ARCH..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -target "$ARCH-apple-macos11.0" main.swift -o "$APP/Contents/MacOS/HoldAutoRepeater"

cat > "$APP/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Hold Auto Repeater</string>
    <key>CFBundleDisplayName</key><string>Hold Auto Repeater</string>
    <key>CFBundleExecutable</key><string>HoldAutoRepeater</string>
    <key>CFBundleIdentifier</key><string>com.local.holdautorepeater</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc sign so macOS has a stable identity for the permission entries.
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "(codesign skipped)"

echo
echo "Done! Created: $(pwd)/$APP"
echo "Open it with:  open \"$APP\""
echo "Then grant Accessibility + Input Monitoring when prompted."
