#!/bin/zsh
# Fetches Sparkle, which updates the website's download, and prints the folder it's in.
# To move to a newer version, change both lines. GitHub shows the checksum next to each file.
set -euo pipefail
version=2.11.1
checksum=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98

folder="$(cd "$(dirname "$0")" && pwd)/.sparkle/$version"
if [[ ! -d "$folder" ]]; then
  work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
  curl --fail --silent --show-error --location --retry 3 --output "$work/sparkle.tar.xz" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
  echo "$checksum  $work/sparkle.tar.xz" | shasum -a 256 --check --status || { echo "Sparkle's checksum is wrong, so it won't be used." >&2; exit 1; }
  mkdir "$work/files"
  tar -xf "$work/sparkle.tar.xz" -C "$work/files"
  mkdir -p "$(dirname "$folder")"
  mv "$work/files" "$folder"
fi
echo "$folder"
