#!/bin/bash
# Prüft den Swift-Kern und die Oberfläche. Vorher ./build_app.sh ausführen (liefert das Modell).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PINSELO_MODEL="${DIST:-$ROOT/dist}/Pinselo.app/Contents/Resources/LaMa.mlmodelc"
BIN="$(mktemp -d)/tests"
SOURCES=() ; for f in "$ROOT"/native/Sources/*.swift; do [ "$(basename "$f")" = App.swift ] || SOURCES+=("$f"); done
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos13.0 "${SOURCES[@]}" "$ROOT/native/Tests/tests.swift" -o "$BIN"
"$BIN"
