#!/bin/zsh
# Builds the iPhone app for the simulator. Needs Xcode with its iOS platform installed.
#   ./iphone.sh          build it, and open it in the simulator
#   ./iphone.sh build    only build it
#   ./iphone.sh test     run the engine's tests on a simulated iPhone
# Set DEVICE to a simulator's name to choose one. Otherwise it uses one that's on, or the first iPhone.
set -euo pipefail
cd "$(dirname "$0")"
xcode=${DEVELOPER_DIR:-$(xcode-select -p)}
[[ "$xcode" == *.app/* ]] || xcode=/Applications/Xcode.app/Contents/Developer
[[ -d "$xcode/Platforms/iPhoneSimulator.platform" ]] || { echo "The iPhone app needs Xcode, not just the Command Line Tools."; exit 1; }
export DEVELOPER_DIR=$xcode
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

simulator() {
  local list on id
  list=$(xcrun simctl list devices available | grep -E "^ +${DEVICE:-iPhone}" || true)
  on=$(grep Booted <<<"$list" || true)
  id=$(grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' <<<"$on"$'\n'"$list" | sed -n 1p || true)
  [[ -n "$id" ]] || { echo "No iPhone simulator found. In Xcode, open Settings, then Components, and get iOS." >&2; exit 1; }
  xcrun simctl bootstatus "$id" -b >&2
  echo "$id"
}

if [[ "${1:-}" == test ]]; then
  xcrun --sdk iphonesimulator swiftc -swift-version 5 -target "$(uname -m)-apple-ios18.0-simulator" \
    Sources/{Platform,Models,Engine,Signature,DER,PDFFile,DigitalSigning,DigitalVerifier,Identities,Compressor}.swift Tests/*.swift -o "$work/tests"
  id=$(simulator)
  xcrun simctl spawn "$id" "$work/tests" "$work"
  exit
fi

xcodebuild -quiet -project iPhone/LatchPDF.xcodeproj -scheme LatchPDF -configuration Debug -sdk iphonesimulator \
  -destination "generic/platform=iOS Simulator" -derivedDataPath iPhone/build CODE_SIGNING_ALLOWED=NO
app=iPhone/build/Build/Products/Debug-iphonesimulator/LatchPDF.app
echo "Built: $PWD/$app"
[[ "${1:-}" != build ]] || exit 0
id=$(simulator)
xcrun simctl install "$id" "$app"
xcrun simctl launch "$id" com.latchpdf.app
open "$xcode/Applications/Simulator.app"
