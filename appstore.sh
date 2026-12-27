#!/bin/zsh
# Packages LatchPDF for the Mac App Store as dist/LatchPDF <version> (App Store).pkg.
# Without a provisioning profile it makes a test package, which Apple won't accept. See docs/APPSTORE.md.
#
#   PROFILE  the profile downloaded from Apple. Default: private/LatchPDF.provisionprofile
set -euo pipefail
cd "$(dirname "$0")"

BUNDLE_ID=com.latchpdf.app
PROFILE="${PROFILE:-private/LatchPDF.provisionprofile}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
[[ -d "$DEVELOPER_DIR" ]] || { echo "App Store builds need Xcode, not just the Command Line Tools."; exit 1; }

certificate() { security find-identity -v | sed -n "s/.*\"\($1: .*\)\"/\1/p" | sort -u | head -1; }
app_certificate=$(certificate "Apple Distribution")
installer_certificate=$(certificate "3rd Party Mac Developer Installer")
[[ -n "$app_certificate" && -n "$installer_certificate" ]] || {
  echo "Two certificates are needed: Apple Distribution and Mac Installer Distribution. See docs/APPSTORE.md."; exit 1; }

version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
number=$(git rev-list --count HEAD)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
app="$work/LatchPDF.app"
rights="$work/rights.plist"
cp Resources/LatchPDF.entitlements "$rights"
mkdir -p dist

if [[ -f "$PROFILE" ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first, so the app matches the published code."; exit 1; }
  # Build numbers count commits on main, and Apple needs each upload's to be higher than the last.
  [[ "$(git branch --show-current)" == main ]] || { echo "Switch to an up-to-date main first."; exit 1; }
  security cms -D -i "$PROFILE" -o "$work/profile.plist"
  field() { /usr/libexec/PlistBuddy -c "Print $1" "$work/profile.plist"; }
  team=$(field :TeamIdentifier:0)
  id=$(field :Entitlements:com.apple.application-identifier)
  [[ "$id" == "$team.$BUNDLE_ID" ]] || { echo "This profile is for $id, not $team.$BUNDLE_ID."; exit 1; }
  if field :ProvisionedDevices >/dev/null 2>&1; then echo "This is a development profile. Create a Mac App Store Connect one."; exit 1; fi
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $id" \
    -c "Add :com.apple.developer.team-identifier string $team" "$rights"
  package="LatchPDF $version (App Store).pkg"
else
  echo "No profile at $PROFILE, so this will be a test package."
  package="LatchPDF $version (App Store test).pkg"
fi

ARCHS="arm64 x86_64" OUT="$app" ./build.sh

# Xcode normally records these. Apple uses them to check which tools built the app.
sdk=$(xcrun --sdk macosx --show-sdk-version)
set_value() { plutil -replace "$1" -string "$2" "$app/Contents/Info.plist"; }
set_value CFBundleIdentifier "$BUNDLE_ID"
set_value CFBundleVersion "$number"
set_value BuildMachineOSBuild "$(sw_vers -buildVersion)"
set_value DTCompiler com.apple.compilers.llvm.clang.1_0
set_value DTPlatformName macosx
set_value DTPlatformVersion "$sdk"
set_value DTPlatformBuild "$(xcrun --sdk macosx --show-sdk-build-version)"
set_value DTSDKName "macosx$sdk"
set_value DTSDKBuild "$(xcrun --sdk macosx --show-sdk-build-version)"
set_value DTXcode "$(plutil -extract DTXcode raw /Applications/Xcode.app/Contents/Info.plist)"
set_value DTXcodeBuild "$(xcodebuild -version | sed -n 's/^Build version //p')"
plutil -replace CFBundleSupportedPlatforms -json '["MacOSX"]' "$app/Contents/Info.plist"

[[ ! -f "$PROFILE" ]] || cp "$PROFILE" "$app/Contents/embedded.provisionprofile"
xattr -cr "$app"
codesign --force --timestamp --sign "$app_certificate" --entitlements "$rights" "$app"
codesign --verify --strict --deep "$app"
productbuild --component "$app" /Applications --sign "$installer_certificate" "$work/$package"

# Check what was packed.
pkgutil --check-signature "$work/$package" >/dev/null
pkgutil --expand-full "$work/$package" "$work/unpacked"
packed=$(find "$work/unpacked" -name LatchPDF.app -type d | head -1)
codesign --verify --strict --deep "$packed"
lipo "$packed/Contents/MacOS/LatchPDF" -verify_arch arm64 x86_64
nm "$packed/Contents/MacOS/LatchPDF" | grep MLDSA65 >/dev/null || { echo "Post-quantum signing is missing. Update Xcode."; exit 1; }
# Apple doesn't allow App Store apps to update themselves.
if [[ -e "$packed/Contents/Frameworks" ]] || plutil -extract SUFeedURL raw "$packed/Contents/Info.plist" >/dev/null 2>&1; then
  echo "The updater mustn't be in the App Store version."; exit 1; fi
found=$(codesign -d --entitlements - --xml "$packed" 2>/dev/null)
[[ "$found" == *com.apple.security.app-sandbox* && "$found" != *com.apple.security.network* ]] || {
  echo "The app isn't sandboxed, or asks for network access"; exit 1; }

mv "$work/$package" "dist/$package"
echo "Ready: $PWD/dist/$package"
echo "Version $version, build $number, $BUNDLE_ID"
