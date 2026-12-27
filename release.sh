#!/bin/zsh
# Packages PDF Desk as a .dmg in dist/, for both Apple silicon and Intel Macs.
# With a "Developer ID Application" certificate it's signed and approved by Apple, so it opens without
# warnings. Without one it makes a test copy, which macOS blocks on other Macs. See docs/RELEASING.md.
#
#   BUNDLE_ID       the download's permanent ID. Changing it hides people's saved signatures
#   SIGN_AS         certificate to use, if you have more than one
#   NOTARY_PROFILE  name given to "notarytool store-credentials"
set -euo pipefail
cd "$(dirname "$0")"

BUNDLE_ID="${BUNDLE_ID:-io.github.srikary12.pdfdesk}"
NOTARY_PROFILE="${NOTARY_PROFILE:-pdf-desk}"
SIGN_AS="${SIGN_AS:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | sort -u)}"
[[ "$SIGN_AS" != *$'\n'* ]] || { echo "You have several certificates. Choose one with SIGN_AS:"; echo "$SIGN_AS"; exit 1; }

version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
number=$(git rev-list --count HEAD)
work=$(mktemp -d); mount="$work/mount"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$work"' EXIT
app="$work/disk/PDF Desk.app"
mkdir -p "$work/disk" dist

if [[ -n "$SIGN_AS" ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first, so the download matches the published code."; exit 1; }
  # Check these before spending time on a build.
  xcrun --find stapler >/dev/null 2>&1 || export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  xcrun --find stapler >/dev/null 2>&1 || { echo "Approving a download needs Xcode, not just the Command Line Tools."; exit 1; }
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 || {
    echo "Can't sign in to Apple's approval service as \"$NOTARY_PROFILE\". See docs/RELEASING.md."; exit 1; }
  sign=(--sign "$SIGN_AS" --timestamp)
  name="PDF Desk $version.dmg"
else
  echo "No Developer ID certificate found, so this will be a test copy."
  sign=(--sign -)
  name="PDF Desk $version (test copy).dmg"
fi
dmg="$work/$name"   # moved to dist/ only once everything has passed
rm -f "dist/$name"

approve() {   # Sends a file to Apple and stops, with the reasons, unless it's accepted.
  local result id state
  result=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json) || true
  id=$(plutil -extract id raw - <<<"$result" 2>/dev/null) || id=""
  state=$(plutil -extract status raw - <<<"$result" 2>/dev/null) || state=""
  [[ "$state" == Accepted ]] && return
  echo "Apple didn't approve it: ${state:-$result}"
  [[ -z "$id" ]] || xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE"
  exit 1
}

ARCHS="arm64 x86_64" OUT="$app" ./build.sh
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$number" "$app/Contents/Info.plist"
codesign --force --options runtime "${sign[@]}" --entitlements Resources/PDFDesk.entitlements "$app"
codesign --verify --strict "$app"
# Tools older than Xcode 26 leave post-quantum signing out without saying so.
nm "$app/Contents/MacOS/PDFDesk" | grep MLDSA65 >/dev/null || { echo "These tools can't build post-quantum signing. Update Xcode or the Command Line Tools."; exit 1; }

if [[ -n "$SIGN_AS" ]]; then
  echo "Sending the app to Apple. This usually takes a few minutes."
  ditto -c -k --keepParent "$app" "$work/app.zip"
  approve "$work/app.zip"
  # Attaching the approval lets the app open for the first time without internet.
  xcrun stapler staple -q "$app"
fi

ln -s /Applications "$work/disk/Applications"
hdiutil create -quiet -volname "PDF Desk" -srcfolder "$work/disk" -fs HFS+ -format UDZO "$dmg"

if [[ -n "$SIGN_AS" ]]; then
  codesign "${sign[@]}" "$dmg"
  echo "Sending the download to Apple."
  approve "$dmg"
  xcrun stapler staple -q "$dmg"
  spctl --assess --type open --context context:primary-signature "$dmg"
fi

# Check what people will actually get, not what we think we packed.
hdiutil verify -quiet "$dmg"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$dmg"
packed="$mount/PDF Desk.app"
codesign --verify --strict --deep "$packed"
lipo "$packed/Contents/MacOS/PDFDesk" -verify_arch arm64 x86_64
[[ "$(plutil -extract CFBundleIdentifier raw "$packed/Contents/Info.plist")" == "$BUNDLE_ID" ]]
rights=$(codesign -d --entitlements - --xml "$packed" 2>/dev/null)
[[ "$rights" == *com.apple.security.app-sandbox* && "$rights" != *com.apple.security.network* ]] || { echo "The app isn't sandboxed, or asks for network access"; exit 1; }
[[ -z "$SIGN_AS" ]] || spctl --assess --type execute "$packed"

hash=$(shasum -a 256 "$dmg" | cut -d' ' -f1)
mv "$dmg" "dist/$name"
echo "Ready: $PWD/dist/$name"
echo "Version $version ($number), $BUNDLE_ID"
echo "SHA-256 $hash"
