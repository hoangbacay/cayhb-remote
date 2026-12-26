#!/bin/bash
# Builds build/cayhb-remote.app from this source. Needs only Xcode's tools and Go.
set -euo pipefail
cd "$(dirname "$0")/.."

# macOS 13 takes Apple's tools up to version 15.1, which has Swift 5.9, and may offer older ones by itself.
version=$(swift --version 2>/dev/null || true)
if ! [[ $version =~ Swift\ version\ (5\.(9|[1-9][0-9])|[6-9]) ]]; then
  echo "Cần Command Line Tools 15.1 trở lên của Apple" >&2
  exit 1
fi

app=build/cayhb-remote.app
target=(-c release --package-path mac --product cayhb-remote --triple x86_64-apple-macosx13.0)

swift build "${target[@]}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp mac/Info.plist "$app/Contents/"
cp "$(swift build "${target[@]}" --show-bin-path)/cayhb-remote" "$app/Contents/MacOS/"
GOOS=darwin GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags='-s -w' -o "$app/Contents/MacOS/cayhb-helper" ./cmd/cayhb-helper

# Signed for this Mac only. The hardened runtime keeps other programs from putting code into it.
codesign --force --options runtime --sign - "$app/Contents/MacOS/cayhb-helper"
codesign --force --options runtime --sign - "$app"
codesign --verify --strict --deep "$app"
echo "$app"
