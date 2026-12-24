#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build dist
temp=$(mktemp -d "$PWD/build/app.XXXXXX")
app="$temp/MiniUSB.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res" "$temp/MiniUSB.iconset"
swift Tools/Icon.swift "$temp/MiniUSB.iconset"
iconutil -c icns "$temp/MiniUSB.iconset" -o "$res/MiniUSB.icns"
cp Resources/Info.plist "$app/Contents/"
cp Resources/index.html "$res/"
cp ThirdParty/vfb/LICENSE "$res/vfb-LICENSE.txt"
plutil -lint "$app/Contents/Info.plist"
clang -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -arch arm64 -mmacosx-version-min=14.0 -framework AppKit -framework CoreGraphics ThirdParty/vfb/vfb.m -o "$bin/vfb"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O Sources/*.swift -o "$bin/MiniUSB"
codesign -s - -f --timestamp=none "$bin/vfb"
codesign -s - -f --timestamp=none "$app"
codesign --verify --strict --deep --verbose=2 "$app"
if [ -e dist/MiniUSB.app ]; then mv dist/MiniUSB.app "$temp/previous.bundle"; fi
ditto "$app" dist/MiniUSB.app
codesign --verify --strict --deep dist/MiniUSB.app
ditto -c -k --keepParent dist/MiniUSB.app dist/MiniUSB.zip
echo "Built $PWD/dist/MiniUSB.app"
