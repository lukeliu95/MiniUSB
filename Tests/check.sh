#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash Tests/compile.sh
swiftc -swift-version 5 Sources/{Controller,Link,Server,Frames,Capture}.swift Tests/Guard.swift -o build/Guard
build/Guard
swiftc -parse-as-library -swift-version 5 Tests/WebKitCheck.swift -o build/WebKitCheck
python3 -u Tests/verify.py
python3 Tests/webkit.py
python3 Tests/verify-meter.py
if [ -x dist/MiniUSB.app/Contents/MacOS/MiniUSB ]; then
  codesign --verify --deep --strict dist/MiniUSB.app
  dist/MiniUSB.app/Contents/MacOS/MiniUSB --diagnose
  VFB_DRYRUN=1 dist/MiniUSB.app/Contents/MacOS/vfb -screen 0 1024x768x24 -name 'MiniUSB Retina' -refresh 60 -scale 2 -gamut srgb -eofexit -displayfd 1
fi
