#!/bin/sh
# Builds a Mac release signed with Developer ID, notarized by Apple and stapled, so it opens on
# any Mac without a Gatekeeper warning.
#
#   scripts/release-mac.sh                  full release
#   scripts/release-mac.sh --skip-notarize  sign only (for trying out the export)
#
# Output in build/release/: NanoKVM-<version>.dmg and NanoKVM-<version>.zip
#
# One-time setup:
#   1. scripts/setup-signing.sh (team ID in Config/Local.xcconfig)
#   2. Store notarization credentials in the Keychain (app-specific password from
#      account.apple.com → Sign-In and Security → App-Specific Passwords):
#        xcrun notarytool store-credentials nanokvm-notary --apple-id <APPLE_ID> --team-id <TEAM_ID>
#      Another profile name can be passed via NOTARY_PROFILE.
# The "Developer ID Application" certificate is created by Xcode on the first export if missing.
set -eu
cd "$(dirname "$0")/.."

notarize=1
case "${1:-}" in
    --skip-notarize) notarize=0 ;;
    "") ;;
    *) echo "Usage: $0 [--skip-notarize]" >&2; exit 2 ;;
esac
profile="${NOTARY_PROFILE:-nanokvm-notary}"

team=$(sed -n 's/^DEVELOPMENT_TEAM *= *\([A-Z0-9]*\).*/\1/p' Config/Local.xcconfig 2>/dev/null || true)
if [ -z "$team" ]; then
    echo "No team ID in Config/Local.xcconfig – run scripts/setup-signing.sh first." >&2
    exit 1
fi

if [ "$notarize" -eq 1 ] && ! xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
    echo "No notarization credentials under the Keychain profile \"$profile\". Store them once with:" >&2
    echo "  xcrun notarytool store-credentials $profile --apple-id <APPLE_ID> --team-id $team" >&2
    echo "(or use --skip-notarize)" >&2
    exit 1
fi

out=build/release
archive="$out/NanoKVM.xcarchive"
export_dir="$out/export"
rm -rf "$out"
mkdir -p "$out"

step() { printf '\n==> %s\n' "$*"; }

step "Generating the project"
xcodegen generate --quiet

step "Archiving (Release)"
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$archive" \
    -allowProvisioningUpdates -quiet archive

step "Exporting with Developer ID"
cat > "$out/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>teamID</key>
    <string>$team</string>
    <key>signingStyle</key>
    <string>automatic</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" \
    -exportOptionsPlist "$out/ExportOptions.plist" -allowProvisioningUpdates -quiet

app="$export_dir/NanoKVM.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")
name="NanoKVM-$version"

step "Checking the signature of NanoKVM $version ($build)"
codesign --verify --deep --strict "$app"
authority=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)
echo "$authority"
case "$authority" in
    "Developer ID Application:"*) ;;
    *) echo "Not signed with Developer ID." >&2; exit 1 ;;
esac
# Xcode may sign with a cloud-managed certificate, then there is no local key for the disk image.
# That is fine: notarization covers the app inside, and the stapled image opens without warning.
identity=""
if security find-identity -v -p codesigning | grep -qF "\"${authority#Authority=}\""; then
    identity="$authority"
fi

step "Building the disk image"
staging="$out/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/NanoKVM.app"
ln -s /Applications "$staging/Applications"
dmg="$out/$name.dmg"
hdiutil create -quiet -volname "NanoKVM $version" -srcfolder "$staging" -fs HFS+ -format UDZO "$dmg"
rm -rf "$staging"
if [ -n "$identity" ]; then
    codesign --sign "$identity" --timestamp "$dmg"
else
    echo "No local Developer ID key – disk image stays unsigned (the app inside is signed)."
fi

if [ "$notarize" -eq 1 ]; then
    # One upload covers the image and the app inside; both tickets can be stapled afterwards.
    step "Notarizing (takes a few minutes)"
    result="$out/notarization.json"
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait --output-format json > "$result" || true
    status=$(/usr/bin/plutil -extract status raw -o - "$result" 2>/dev/null || echo "unknown")
    if [ "$status" != "Accepted" ]; then
        echo "Notarization failed: $status" >&2
        id=$(/usr/bin/plutil -extract id raw -o - "$result" 2>/dev/null || true)
        [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$profile" >&2
        exit 1
    fi

    step "Stapling"
    xcrun stapler staple -q "$dmg"
    xcrun stapler staple -q "$app"

    step "Gatekeeper check"
    spctl --assess --type execute --verbose "$app"
    xcrun stapler validate -q "$dmg" && echo "$dmg: ticket stapled"
fi

step "Zipping"
ditto -c -k --keepParent "$app" "$out/$name.zip"

step "Done"
ls -lh "$dmg" "$out/$name.zip"
[ "$notarize" -eq 1 ] || echo "Not notarized (--skip-notarize): other Macs will show a Gatekeeper warning."
