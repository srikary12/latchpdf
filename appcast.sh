#!/bin/zsh
# Writes and signs dist/appcast.xml, which tells copies already out there about a new download.
#   ./appcast.sh <download.dmg> <LatchPDF.app> <what's new.md>
# release.sh runs this. SPARKLE_KEY_FILE signs with a key from a file instead of the keychain, for tests.
set -euo pipefail
cd "$(dirname "$0")"
dmg=$1 app=$2 notes=$3
base="${DOWNLOADS:-https://github.com/srikary12/latchpdf/releases/download}"
out="${APPCAST:-dist/appcast.xml}"

key=(--account latchpdf)
[[ -z "${SPARKLE_KEY_FILE:-}" ]] || key=(--ed-key-file "$SPARKLE_KEY_FILE")
sign="$(./sparkle.sh)/bin/sign_update"
info() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }
version=$(info CFBundleShortVersionString)
! grep -q ']]>' "$notes" || { echo "$notes can't contain ]]>"; exit 1; }

cat > "$out" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>LatchPDF</title>
    <sparkle:bundleIdentifier>$(info CFBundleIdentifier)</sparkle:bundleIdentifier>
    <item>
      <title>LatchPDF $version</title>
      <link>https://latchpdf.com/updates</link>
      <sparkle:version>$(info CFBundleVersion)</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(info LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <description sparkle:format="markdown"><![CDATA[$(<"$notes")]]></description>
      <enclosure url="$base/v$version/LatchPDF.dmg" type="application/octet-stream" $("$sign" "${key[@]}" "$dmg") />
    </item>
  </channel>
</rss>
XML
"$sign" "${key[@]}" "$out" >/dev/null
xmllint --noout "$out"
"$sign" "${key[@]}" --verify "$out" >/dev/null
