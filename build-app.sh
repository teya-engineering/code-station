#!/bin/bash
# Build a double-clickable app bundle from the SwiftPM executable.
set -euo pipefail

CONFIG="${1:-release}"
if [ "$#" -gt 0 ]; then shift; fi
APP_NAME="Teya Code Station"
BUNDLE_ID="com.teya.code-station"

./Scripts/swiftpm.sh build -c "$CONFIG" "$@"
BIN="$(./Scripts/swiftpm.sh build -c "$CONFIG" "$@" --show-bin-path)/MenuBarApp"

APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MenuBarApp"

# SwiftPM keeps each target's resources in their own bundle next to the binary; the app
# finds them again once they sit in its Resources folder.
cp -R "$(dirname "$BIN")/MenuBarApp_MenuBarApp.bundle" "$APP/Contents/Resources/"
cp -R "$(dirname "$BIN")/MenuBarApp_StationCore.bundle" "$APP/Contents/Resources/"

# Regenerate the icon if it is missing, so a fresh clone still gets a Dock icon.
[ -f Resources/AppIcon.icns ] || swift make-icon.swift
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>MenuBarApp</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Open a selected Code Station session on a phone connected to the same Wi-Fi.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Dictate prompts and notes. Audio stays on this Mac and is never kept.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Turn what you say into prompts and notes, on this Mac.</string>
</dict>
</plist>
PLIST

# macOS ties permissions such as Screen Recording, Accessibility and Keychain access to the
# app's signature. An ad-hoc signature changes with every build, so each build would be
# asked again. A certificate from the keychain keeps the same identity across builds.
# SIGN_IDENTITY picks one by name; otherwise the first Apple Development certificate is
# used, and a machine with none (a fresh clone, CI) falls back to ad-hoc.
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null |
        sed -n 's/^ *[0-9][0-9]*) [0-9A-F]\{40\} "\(Apple Development: .*\)"$/\1/p' |
        head -n 1)"
fi

# The hardened runtime is left off so lldb and Instruments can attach to a local build.
# Even an ad-hoc build carries the entitlements, so it asks macOS for the same things as
# the app that ships, and a re-sign that keeps them has them to keep.
sign() {
    codesign --force --deep --sign "$1" --identifier "$BUNDLE_ID" \
        --entitlements Resources/CodeStation.entitlements "$APP"
}
if [ -n "$IDENTITY" ] && sign "$IDENTITY" >/dev/null 2>&1; then
    echo "Signed with $IDENTITY"
else
    if [ -n "$IDENTITY" ]; then
        echo "warning: could not sign with \"$IDENTITY\", signing ad-hoc." >&2
        echo "warning: macOS will ask for permissions again after each build." >&2
    fi
    sign - >/dev/null 2>&1 || true
fi
echo "Built $APP"
