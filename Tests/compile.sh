#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -O Sources/{Link,Server,Frames,Capture}.swift Tests/Fixture.swift -o build/Fixture
