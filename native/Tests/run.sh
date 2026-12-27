#!/bin/bash
# Prüft den Swift-Kern und die Oberfläche. Vorher ./build_app.sh ausführen (liefert das Modell).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PINSELO_MODEL="${DIST:-$ROOT/dist}/Pinselo.app/Contents/Resources/LaMa.mlmodelc"
# Eigenes Porträt für den Praxistest. Es liegt außerhalb des Repositorys und wird nie eingecheckt.
export PINSELO_PHOTO="${PINSELO_PHOTO:-$ROOT/../testfotos/portraet.webp}"
export PINSELO_BLEMISHES="${PINSELO_BLEMISHES:-$ROOT/../testfotos/ki}"
export PINSELO_PORTRAITS="${PINSELO_PORTRAITS:-$ROOT/../testfotos/netz}"
BIN="$(mktemp -d)/tests"
SOURCES=() ; for f in "$ROOT"/native/Sources/*.swift; do [ "$(basename "$f")" = App.swift ] || SOURCES+=("$f"); done
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos13.0 "${SOURCES[@]}" "$ROOT/native/Tests/tests.swift" -o "$BIN"
"$BIN"
