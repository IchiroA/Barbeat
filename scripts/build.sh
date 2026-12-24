#!/bin/bash
# Builds "Barbeat.app" into ./build (Apple Silicon).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="build/Barbeat.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Barbeat "$APP/Contents/MacOS/Barbeat"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Pictures for the Settings and Welcome windows (smaller copies of the help site's).
cp Resources/Images/* "$APP/Contents/Resources/"
cp Resources/Licenses.txt "$APP/Contents/Resources/Licenses.txt"
# The people in the Club.
cp Resources/Bodies.bin "$APP/Contents/Resources/Bodies.bin"
# The Club's recorded dances. Licensed, not open source: only here if you have them (see DEVELOPMENT.md).
[ -f Licensed/Dances.bin ] && cp Licensed/Dances.bin "$APP/Contents/Resources/Dances.bin"

# Ad-hoc signature with the hardened runtime, so local builds behave like release builds.
# scripts/release.sh re-signs with your Developer ID.
codesign --force --options runtime --entitlements Resources/MenuBarEQ.entitlements --sign - "$APP"
echo "Built: $APP"
