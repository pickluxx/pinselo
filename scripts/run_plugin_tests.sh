#!/bin/bash
# Prüft das Photoshop-Plugin ohne Photoshop gegen einen nachgebauten Host. Braucht nur die Command Line Tools.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$(mktemp -d)"
FAKE="$BUILD/fake_apps/Pinselo.app/Contents/MacOS"
FLAGS=(-std=c++17 -O2 -Wall -Wextra -Wno-four-char-constants -Wno-deprecated-declarations -D__PIMac__=1 -DMacintosh=1
       -I"$ROOT/plugin" -I"$ROOT/tests/sdk_stub" -framework CoreFoundation -framework CoreGraphics -framework ImageIO)
mkdir -p "$FAKE"
clang++ "${FLAGS[@]}" -bundle "$ROOT"/plugin/*.cpp -o "$BUILD/PinseloPlugin"
clang++ "${FLAGS[@]}" "$ROOT/tests/mock_host.cpp" "$ROOT/plugin/ImageIOBridge.cpp" -o "$BUILD/mock_host"
Rez -useDF -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -F Carbon -d __PIMac__=1 -d Macintosh=1 \
    -i "$ROOT/plugin" -i "$ROOT/tests/sdk_stub" -o "$BUILD/PinseloPlugin.rsrc" "$ROOT/plugin/PinseloPlugin.r"
swiftc -O -swift-version 5 -parse-as-library "$ROOT/native/Sources/PixelImage.swift" "$ROOT/native/Sources/Strings.swift" \
    "$ROOT/tests/fake_app/FakeApp.swift" -o "$FAKE/Pinselo"
"$BUILD/mock_host" "$BUILD/PinseloPlugin" "$BUILD/fake_apps"
