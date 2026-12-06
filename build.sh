#!/bin/bash
# Builds MacRepeat.app from main.swift using Apple's free Command Line Tools.
# Usage:  chmod +x build.sh && ./build.sh
set -e
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "swiftc not found. Install Apple's Command Line Tools first:"
    echo "    xcode-select --install"
    echo "Then run ./build.sh again."
    exit 1
fi

APP="MacRepeat.app"
ARCH="$(uname -m)"          # arm64 (Apple silicon) or x86_64 (Intel)

echo "Compiling for $ARCH..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -target "$ARCH-apple-macos11.0" main.swift -o "$APP/Contents/MacOS/MacRepeat"

# App icon: build AppIcon.icns from icon.png using tools that ship with macOS (sips + iconutil).
make_icon() {
    [ -f icon.png ] || { echo "(icon.png not found - skipping icon)"; return 0; }
    local ICONSET
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET" "$APP/Contents/Resources"
    for s in 16 32 128 256 512; do
        sips -z "$s" "$s" icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z "$((s * 2))" "$((s * 2))" icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
}
make_icon || echo "(icon skipped)"

cat > "$APP/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>MacRepeat</string>
    <key>CFBundleDisplayName</key><string>MacRepeat</string>
    <key>CFBundleExecutable</key><string>MacRepeat</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.local.macrepeat</string>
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
