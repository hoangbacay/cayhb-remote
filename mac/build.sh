#!/bin/bash
# Builds build/cayhb-remote.app from this source. Needs only Xcode's tools and Go.
set -euo pipefail
cd "$(dirname "$0")/.."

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
