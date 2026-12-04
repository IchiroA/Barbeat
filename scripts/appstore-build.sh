#!/bin/bash
# Builds Barbeat for the Mac App Store: an Xcode archive of the App Store build (Swift flag APP_STORE: no GitHub
# updater, a StoreKit tip jar instead of the Support link, App Sandbox), exported as a .pkg that's ready to upload.
# The app is signed with "Apple Distribution", the .pkg with "3rd Party Mac Developer Installer".
# scripts/build.sh and scripts/release.sh (the Developer ID build) don't use any of this.
#
#   ./scripts/appstore-build.sh              archive, export and check build/appstore/Barbeat-<version>-<build>.pkg
#   ./scripts/appstore-build.sh --unsigned   archive without signing (to check that it builds; makes no .pkg)
#   ./scripts/appstore-build.sh --test-tips  run the tip jar against StoreKit's local testing (scripts/appstore/Barbeat.storekit)
#
# The Xcode project is scripts/appstore/Barbeat.xcodeproj. It compiles Sources/MenuBarEQ as it is, so new source
# files show up in it on their own. Its Debug build has its own bundle ID (com.ia.MenuBarEQ.appstoredebug), so running
# it from Xcode never mixes with an installed Barbeat; in Xcode, the scheme's StoreKit configuration lets you try
# the tip jar with made-up money.
#
# ONE-TIME SETUP
#   0. Xcode at /Applications/Xcode.app, license accepted once:
#        sudo /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -license accept
#      xcode-select can keep pointing at the Command Line Tools: this script sets DEVELOPER_DIR itself.
#   1. Two certificates, at developer.apple.com › Account › Certificates, Identifiers & Profiles › Certificates › +
#      (or Xcode › Settings › Accounts › your team › Manage Certificates… › +):
#        - Apple Distribution          signs the app
#        - Mac Installer Distribution  signs the .pkg (in Keychain Access it's "3rd Party Mac Developer Installer: …")
#      The website asks for a certificate signing request: Keychain Access › Certificate Assistant › Request a
#      Certificate From a Certificate Authority… › your email, "Saved to disk". Download each .cer and double-click it.
#   2. An App ID (Identifiers › + › App IDs › App): Explicit Bundle ID com.ia.MenuBarEQ, platform macOS.
#      Capabilities: none to tick. In-App Purchase is on for every App ID. The App Sandbox, network, camera, audio
#      input and user-selected files are entitlements in Resources/Sandbox.entitlements, not portal capabilities.
#   3. A provisioning profile (Profiles › + › Distribution › Mac App Store Connect): the App ID above and the Apple
#      Distribution certificate; name it "Barbeat Mac App Store". Download it and double-click it, or run this script
#      with APPSTORE_PROFILE=~/Downloads/Barbeat_Mac_App_Store.provisionprofile (it gets installed for Xcode).
#   4. In App Store Connect: the app record (bundle ID com.ia.MenuBarEQ) and the three tip products whose IDs are in
#      Sources/MenuBarEQ/TipJar.swift (TipProducts), each a Consumable.
#
# UPLOADING THE .pkg (this script never uploads anything)
#   - Transporter (free, on the Mac App Store): sign in with your developer Apple ID, drag the .pkg in, click Deliver.
#   - Or the command line, with an app-specific password (account.apple.com › Sign-In and Security › App-Specific
#     Passwords) saved once in your keychain:
#       xcrun altool --store-password-in-keychain-item BARBEAT_UPLOAD -u YOUR_APPLE_ID -p <app-specific password>
#       xcrun altool --validate-app -f build/appstore/Barbeat-2.2-31.pkg -t macos -u YOUR_APPLE_ID -p @keychain:BARBEAT_UPLOAD
#       xcrun altool --upload-app   -f build/appstore/Barbeat-2.2-31.pkg -t macos -u YOUR_APPLE_ID -p @keychain:BARBEAT_UPLOAD
#     (run xcrun with DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer in front, like this script does.)
#   The build shows up in App Store Connect › your app › TestFlight after Apple processes it (a few minutes to an hour).
#   Each upload needs a new build number: raise CFBundleVersion in Resources/Info.plist first.
set -euo pipefail
cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUNDLE_ID="com.ia.MenuBarEQ"
PROJECT="scripts/appstore/Barbeat.xcodeproj"
OUT="build/appstore"
DERIVED="$OUT/DerivedData"
PROFILE_NAME="${APPSTORE_PROFILE_NAME:-Barbeat Mac App Store}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" Resources/Info.plist)
# The Xcode project's generated Info.plist keys would otherwise use its own copy of the version.
VERSIONS=(MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD")
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

fail() { echo >&2; echo "✗ $*" >&2; exit 1; }
step() { echo; echo "▸ $*"; }

[ -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ] || fail "Xcode isn't at $DEVELOPER_DIR. Install Xcode, or set DEVELOPER_DIR to its Contents/Developer folder."
xcodebuild -license check >/dev/null 2>&1 \
    || fail "Accept Xcode's license once (asks for your Mac password):  sudo $DEVELOPER_DIR/usr/bin/xcodebuild -license accept"
mkdir -p "$OUT"

# Shows the lines that matter from an xcodebuild log; the whole log stays in build/appstore.
summarize() { grep -E "error:|warning: .*(TipJar|APP_STORE)|Test Case .*(passed|failed)|Executed [0-9]+ test|\*\* [A-Z ]+ \*\*" "$1" | grep -v -E "^ld: warning|^[0-9]{4}-[0-9]{2}-[0-9]{2} " | awk '!seen[$0]++' | head -60 || true; }

# What's inside an app: version, bundle ID, entitlements, and that the GitHub updater isn't in it.
check_app() {
    local app="$1" plist="$1/Contents/Info.plist"
    echo "  $(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$plist") $(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$plist") (build $(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$plist")), category $(/usr/libexec/PlistBuddy -c "Print LSApplicationCategoryType" "$plist"), built with Xcode $(/usr/libexec/PlistBuddy -c "Print DTXcode" "$plist")"
    lipo -archs "$app/Contents/MacOS/Barbeat" | sed 's/^/  architectures: /'
    if strings "$app/Contents/MacOS/Barbeat" | grep -q -E "api\.github\.com|Check for updates automatically"; then
        fail "The GitHub updater is still in this build: is APP_STORE missing from SWIFT_ACTIVE_COMPILATION_CONDITIONS?"
    fi
    echo "  GitHub updater: not included"
    strings "$app/Contents/MacOS/Barbeat" | grep -q "com.ia.MenuBarEQ.tip.small" && echo "  tip jar: included"
}

if [ "${1:-}" = "--test-tips" ]; then
    step "Testing the tip jar against StoreKit's local testing (Barbeat.storekit)"
    echo "  The tests run inside the Debug build (bundle ID $BUNDLE_ID.appstoredebug), which stays idle: no menu bar"
    echo "  icon, no listening, no permission requests."
    LOG="$OUT/test-tips.log"
    rm -rf "$OUT/TipJarTests.xcresult"
    set +e
    xcodebuild test -project "$PROJECT" -scheme Barbeat -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$DERIVED" -resultBundlePath "$OUT/TipJarTests.xcresult" "${VERSIONS[@]}" >"$LOG" 2>&1
    STATUS=$?
    set -e
    summarize "$LOG"
    # The test copy registers barbeat:// links too; leave those to the real Barbeat.
    "$LSREGISTER" -u "$DERIVED/Build/Products/Debug/Barbeat.app" 2>/dev/null || true
    [ $STATUS -eq 0 ] || fail "Tip jar tests failed (full log: $LOG)"
    echo; echo "✓ Tip jar tests passed (log: $LOG)"
    exit 0
fi

ARCHIVE="$OUT/Barbeat.xcarchive"

if [ "${1:-}" = "--unsigned" ]; then
    step "Archiving Barbeat $VERSION ($BUILD) for the App Store, unsigned"
    rm -rf "$ARCHIVE"
    xcodebuild archive -project "$PROJECT" -scheme Barbeat -configuration Release -destination 'generic/platform=macOS' \
        -archivePath "$ARCHIVE" -derivedDataPath "$DERIVED" "${VERSIONS[@]}" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" >"$OUT/archive.log" 2>&1 \
        || { summarize "$OUT/archive.log"; fail "Archive failed (full log: $OUT/archive.log)"; }
    check_app "$ARCHIVE/Products/Applications/Barbeat.app"
    echo; echo "✓ Builds. Unsigned archive: $ARCHIVE (not uploadable; run without --unsigned for the .pkg)"
    exit 0
fi
[ -z "${1:-}" ] || fail "Unknown option $1 (use --unsigned, --test-tips, or nothing)"

step "Looking for the certificates and the provisioning profile"
DIST=$(security find-identity -v -p codesigning | grep -m1 '"Apple Distribution: ' | sed -E 's/.*"(.*)"/\1/' || true)
[ -n "$DIST" ] || fail 'No "Apple Distribution" certificate in your keychain.
  Make one at developer.apple.com › Certificates › + › Apple Distribution (see ONE-TIME SETUP at the top of
  scripts/appstore-build.sh), download it and double-click it. (Your "Developer ID Application" certificate is
  only for the GitHub download.)'
TEAM=$(sed -E 's/.*\(([A-Z0-9]{10})\)$/\1/' <<<"$DIST")
DIST_SHA=$(security find-identity -v -p codesigning | grep -m1 "\"$DIST\"" | awk '{print $2}')
INSTALLER=$(security find-identity -v | grep -E '"(3rd Party Mac Developer Installer|Mac Installer Distribution): ' \
    | grep -m1 "($TEAM)\"" | sed -E 's/.*"(.*)"/\1/' || true)
[ -n "$INSTALLER" ] || fail 'No "Mac Installer Distribution" certificate in your keychain (it shows up as
  "3rd Party Mac Developer Installer: …"). Make one at developer.apple.com › Certificates › + ›
  Mac Installer Distribution, download it and double-click it.'
echo "  app:       $DIST"
echo "  installer: $INSTALLER"

PROFILES_DIR="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
if [ -n "${APPSTORE_PROFILE:-}" ]; then
    [ -f "$APPSTORE_PROFILE" ] || fail "APPSTORE_PROFILE points at $APPSTORE_PROFILE, which doesn't exist."
    UUID=$(security cms -D -i "$APPSTORE_PROFILE" 2>/dev/null | plutil -extract UUID raw -o - - )
    mkdir -p "$PROFILES_DIR"
    cp "$APPSTORE_PROFILE" "$PROFILES_DIR/$UUID.provisionprofile"
    echo "  installed the profile for Xcode ($UUID)"
fi
# A Mac App Store profile for this bundle ID and team that includes the Apple Distribution certificate above.
PROFILE=$(/usr/bin/python3 -I - "$TEAM.$BUNDLE_ID" "$DIST_SHA" "$PROFILES_DIR" "$HOME/Library/MobileDevice/Provisioning Profiles" <<'PY'
import glob, hashlib, os, plistlib, subprocess, sys, datetime
app_id, cert_sha, *dirs = sys.argv[1:]
found = []
for d in dirs:
    for path in glob.glob(os.path.join(d, "*.provisionprofile")):
        try:
            raw = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True, check=True).stdout
            p = plistlib.loads(raw)
        except Exception:
            continue
        if p.get("Entitlements", {}).get("com.apple.application-identifier") != app_id: continue
        if "ProvisionedDevices" in p or p.get("ProvisionsAllDevices"): continue   # development or Developer ID
        if p.get("ExpirationDate") and p["ExpirationDate"].replace(tzinfo=None) < datetime.datetime.utcnow(): continue
        shas = {hashlib.sha1(c).hexdigest().upper() for c in p.get("DeveloperCertificates", [])}
        if cert_sha.upper() not in shas: continue
        found.append((p.get("CreationDate"), p["UUID"], p.get("Name", "")))
if found:
    found.sort()
    print(found[-1][1] + "\t" + found[-1][2])
PY
)
[ -n "$PROFILE" ] || fail "No Mac App Store provisioning profile for $BUNDLE_ID that includes your Apple Distribution certificate.
  Make one at developer.apple.com › Profiles › + › Distribution › Mac App Store Connect (App ID $BUNDLE_ID, the
  Apple Distribution certificate), name it \"$PROFILE_NAME\", download it and double-click it, or run
  APPSTORE_PROFILE=/path/to/it.provisionprofile ./scripts/appstore-build.sh"
PROFILE_UUID=${PROFILE%%$'\t'*}
echo "  profile:   ${PROFILE#*$'\t'} ($PROFILE_UUID)"

step "Archiving Barbeat $VERSION ($BUILD) for the App Store"
rm -rf "$ARCHIVE" "$OUT/export"
xcodebuild archive -project "$PROJECT" -scheme Barbeat -configuration Release -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE" -derivedDataPath "$DERIVED" "${VERSIONS[@]}" \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_IDENTITY="$DIST" \
    PROVISIONING_PROFILE_SPECIFIER="$PROFILE_UUID" >"$OUT/archive.log" 2>&1 \
    || { summarize "$OUT/archive.log"; fail "Archive failed (full log: $OUT/archive.log)"; }

step "Exporting the .pkg"
cat >"$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>export</string>
    <key>signingStyle</key><string>manual</string>
    <key>teamID</key><string>$TEAM</string>
    <key>signingCertificate</key><string>$DIST</string>
    <key>installerSigningCertificate</key><string>$INSTALLER</string>
    <key>provisioningProfiles</key>
    <dict><key>$BUNDLE_ID</key><string>$PROFILE_UUID</string></dict>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" >"$OUT/export.log" 2>&1 \
    || { summarize "$OUT/export.log"; fail "Export failed (full log: $OUT/export.log)"; }
PKG="$OUT/Barbeat-$VERSION-$BUILD.pkg"
mv "$OUT/export/Barbeat.pkg" "$PKG"

step "Checking the .pkg"
pkgutil --check-signature "$PKG" | sed -n '1,4p' | sed 's/^/  /'
CHECK="$OUT/pkg-check"
rm -rf "$CHECK"
pkgutil --expand-full "$PKG" "$CHECK"
APP=$(find "$CHECK" -name Barbeat.app -maxdepth 4 | head -1)
[ -n "$APP" ] || fail "The .pkg has no Barbeat.app in it."
check_app "$APP"
codesign --verify --strict --deep "$APP" || fail "The app's signature doesn't verify."
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q "com.apple.security.app-sandbox" || fail "The app isn't sandboxed."
[ -f "$APP/Contents/embedded.provisionprofile" ] || fail "The app has no embedded provisioning profile."
echo "  signed by: $(codesign -dvv "$APP" 2>&1 | grep -m1 '^Authority=' | cut -d= -f2), sandboxed, profile embedded"
rm -rf "$CHECK"

echo
echo "✓ Ready to upload: $PKG"
echo "  Upload it with Transporter, or see UPLOADING at the top of scripts/appstore-build.sh."
