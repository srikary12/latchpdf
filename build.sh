#!/bin/zsh
# Builds "LatchPDF.app" next to this script. Needs only Apple's Command Line Tools.
#   ./build.sh         build the app
#   ./build.sh test    run the tests
# release.sh sets ARCHS to build for both kinds of Mac, OUT to put the app elsewhere, and SPARKLE to the folder with
# Sparkle in it, to build an app that can update itself.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

if [[ "${1:-}" == test ]]; then
  swiftc -swift-version 5 Sources/{Platform,Models,Engine,Signature,DER,PDFFile,DigitalSigning,DigitalVerifier,Identities,Compressor}.swift Tests/*.swift -o "$work/tests"
  "$work/tests" "$work"
  exit
fi

app="$work/LatchPDF.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
extra=()
if [[ -n "${SPARKLE:-}" ]]; then
  extra=(-D SPARKLE -F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
  mkdir "$app/Contents/Frameworks"
  ditto "$SPARKLE/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
  cp "$SPARKLE/LICENSE" "$app/Contents/Resources/Sparkle licence.txt"
fi
archs=(${=ARCHS:-$(uname -m)}); jobs=()
for a in $archs; do
  swiftc -swift-version 5 -O -target "$a-apple-macosx14.0" "${extra[@]}" Sources/*.swift -o "$work/LatchPDF-$a" & jobs+=($!)
done
swiftc -swift-version 5 Resources/make-icon.swift -o "$work/icon" && "$work/icon" "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
for j in $jobs; do wait $j; done
lipo -create $work/LatchPDF-* -output "$app/Contents/MacOS/LatchPDF"
cp Resources/Info.plist "$app/Contents/Info.plist"
# The sandbox has no network permission, so macOS blocks the app from going online.
codesign --force --sign - --entitlements Resources/LatchPDF.entitlements "$app"
out="${OUT:-$PWD/LatchPDF.app}"
rm -rf "$out"
ditto "$app" "$out"
echo "Built: $out"
