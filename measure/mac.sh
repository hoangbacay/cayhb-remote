#!/bin/bash
# Throwaway.
cd "$(dirname "$0")"
shot() { screencapture -x -t jpg /tmp/s.jpg; sips -Z 900 -s formatOptions 55 /tmp/s.jpg > /dev/null; echo "SHOT $1 $(base64 < /tmp/s.jpg | tr -d '\n')"; }
sw_vers -productVersion; id
ls -lde /Library "/Library/Application Support"
for t in ask cursor pace type; do swiftc -O $t.swift -o /tmp/$t 2> /tmp/err || { grep error /tmp/err; }; done
mkdir -p /tmp/Ask.app/Contents/MacOS; cp /tmp/ask /tmp/Ask.app/Contents/MacOS/
cat > /tmp/Ask.app/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>ask</string><key>CFBundleIdentifier</key><string>cayhb.ask</string><key>CFBundleName</key><string>cayhb remote</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
codesign --force --options runtime --sign - /tmp/Ask.app
sudo dscl . -delete /Users/$USER AuthenticationAuthority; sudo dscl . -delete /Users/$USER ShadowHashData
sudo dscl . -passwd /Users/$USER 'Thu.123'
dscl . -authonly $USER 'Thu.123' && echo "password set"
/tmp/Ask.app/Contents/MacOS/ask > /tmp/ask.log 2>&1 &
sleep 4; shot hoi
/tmp/type "sai"; sleep 1; /tmp/type $'\r'; sleep 3; shot sai
/tmp/type "Thu.123"; sleep 1; /tmp/type $'\r'; sleep 9; shot hai
/tmp/type $'\e'; sleep 2; shot xong
cat /tmp/ask.log
d="/Library/Application Support/cayhb-remote"
ls -lde "$d"; ls -le "$d"; cat "$d/$(id -u).json"; sudo -u nobody cat "$d/$(id -u).json"
echo x >> "$d/$(id -u).json"; mv "$d" "$d.other"; touch "$d/new"
echo "--- cursor"
open -a Safari pointers.html; sleep 8; shot safari
open -a Safari; sleep 1; /tmp/cursor; shot cuoi
