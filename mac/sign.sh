#!/bin/bash
# sign.sh <app>: signs the app and its network part, for this Mac only.
set -euo pipefail
helper=$1/Contents/MacOS/cayhb-helper

# The hardened runtime keeps other programs from putting code into it.
codesign --force --options runtime --sign - "$helper"
# The app runs no other network part than the one with this hash. Its own signature covers that.
hash=$(codesign --display --verbose=4 "$helper" 2>&1 | sed -n 's/^CDHash=//p')
plutil -replace CayhbHelper -string "$hash" "$1/Contents/Info.plist"
codesign --force --options runtime --sign - "$1"
codesign --verify --strict --deep "$1"
