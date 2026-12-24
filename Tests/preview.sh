#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .impeccable/review build
swiftc -D PREVIEW -swift-version 5 Sources/{Panel,Controller,Link,Server,Frames,Capture}.swift Tests/Preview.swift -o build/Preview
build/Preview "$PWD/.impeccable/review"
