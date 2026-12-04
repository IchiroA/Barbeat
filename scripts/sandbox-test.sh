#!/bin/bash
# Builds "Barbeat Sandbox Test.app": the Mac App Store build (Swift flag APP_STORE: no GitHub updater, tip jar)
# running in the App Sandbox with Resources/Sandbox.entitlements, signed with your Developer ID so it runs here.
# Needs only the Command Line Tools (scripts/appstore-build.sh makes the real App Store package with Xcode).
#
#   ./scripts/sandbox-test.sh             bundle ID com.ia.MenuBarEQ.sandboxtest: its own settings and permissions,
#                                         so macOS asks again for system audio, Screen Recording and the camera.
#   ./scripts/sandbox-test.sh --same-id   bundle ID com.ia.MenuBarEQ: shares the installed Barbeat's permissions, so a
#                                         live test asks nothing. Only once the sandbox container already exists (see below).
#
# CAREFUL WITH --same-id. The first time a sandboxed app with a bundle ID starts, macOS creates its container and
# MOVES ~/Library/Preferences/<bundle ID>.plist into it: the installed (unsandboxed) Barbeat would lose its settings.
# This script refuses --same-id until ~/Library/Containers/com.ia.MenuBarEQ exists. Once it does, the test copy reads
# the container's copy of your settings, lights included, so:
#   - pass --demo (a test run: scenes never switch on their own) and never -lights.enabled YES;
#   - pass --hue-keys-file /nonexistent so it never reads the Hue keys from the Keychain;
#   - afterwards, unregister and delete the copy (it has Barbeat's bundle ID and barbeat:// links):
#       /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
#           -u "build/sandbox-test/Barbeat Sandbox Test.app" && rm -rf build/sandbox-test
# Note: once that container exists, `defaults read com.ia.MenuBarEQ` reads the CONTAINER, not the installed app's
# settings. For those, give the file path: defaults export ~/Library/Preferences/com.ia.MenuBarEQ out.plist
#
# Then run it with test flags and read what it prints, for example (the installed Barbeat can keep running):
#   open -n --stdout /tmp/sb.log --stderr /tmp/sb.log "build/sandbox-test/Barbeat Sandbox Test.app" --args \
#       --demo --verbose --quit-after 8 --hue-keys-file /nonexistent -welcome.shown YES -screenColors YES
# A sandboxed app can't write outside its container, so use --verbose output rather than --snapshot files.
set -euo pipefail
cd "$(dirname "$0")/.."

ID="com.ia.MenuBarEQ.sandboxtest"
if [ "${1:-}" = "--same-id" ]; then
    ID="com.ia.MenuBarEQ"
    if [ ! -d "$HOME/Library/Containers/$ID" ] && [ -f "$HOME/Library/Preferences/$ID.plist" ]; then
        echo "Refusing --same-id: there's no sandbox container for $ID yet, so starting the test copy would move the" >&2
        echo "installed Barbeat's settings (~/Library/Preferences/$ID.plist) into one. Use the default bundle ID." >&2
        exit 1
    fi
fi

swift build -c release --scratch-path build/appstore-swiftpm -Xswiftc -DAPP_STORE 2>&1 | grep -E "error|Build complete"
APP="build/sandbox-test/Barbeat Sandbox Test.app"
rm -rf build/sandbox-test && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/appstore-swiftpm/release/Barbeat "$APP/Contents/MacOS/Barbeat"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/Images/* "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" -c "Set :CFBundleName Barbeat Sandbox Test" \
    -c "Set :CFBundleDisplayName Barbeat Sandbox Test" "$APP/Contents/Info.plist"

IDENTITY=$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" | sed -E 's/.*"(.*)"/\1/' || true)
codesign --force --options runtime --entitlements Resources/Sandbox.entitlements --sign "${IDENTITY:--}" "$APP"
echo "Entitlements:"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -p - | sed 's/^/  /'
echo "Built: $APP (bundle ID $ID, container: ~/Library/Containers/$ID)"
