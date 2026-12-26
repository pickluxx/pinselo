#!/bin/bash
# Baut das Photoshop-Plugin und installiert es. Braucht cmake und das Adobe-SDK.
# Aufruf: scripts/install_plugin.sh /pfad/zum/adobe_photoshop_sdk
set -euo pipefail
SDK="${1:?Bitte den Pfad zum Adobe Photoshop SDK angeben}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="/Library/Application Support/Adobe/Plug-Ins/CC"
TARGET="$DIR/PinseloPlugin.plugin"
cmake -S "$ROOT" -B "$ROOT/build" -DCMAKE_BUILD_TYPE=Release -DPHOTOSHOP_SDK_ROOT="$SDK"
cmake --build "$ROOT/build"
sudo mkdir -p "$DIR"
sudo rm -rf "$TARGET"
sudo ditto "$ROOT/build/PinseloPlugin.plugin" "$TARGET"
sudo xattr -cr "$TARGET"
sudo codesign --force --deep --sign - "$TARGET"
codesign --verify --strict "$TARGET"
echo "Fertig. Photoshop neu starten: Filter > Pinselo > Pinselo..."
