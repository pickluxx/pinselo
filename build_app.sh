#!/bin/bash
# Baut "Pinselo.app" und das DMG. Braucht nur die Xcode Command Line Tools.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
WORK="$ROOT/build-app" ; DIST="${DIST:-$ROOT/dist}"
APP="$DIST/Pinselo.app"
VERSION="1.0.1"
rm -rf "$WORK" "$APP"
mkdir -p "$DIST" "$WORK" "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Programm (Apple Silicon)"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos13.0 \
    "$ROOT"/native/Sources/*.swift -o "$APP/Contents/MacOS/Pinselo"
cp "$ROOT/native/Info.plist" "$APP/Contents/Info.plist"
for l in de en fr es it nl; do mkdir "$APP/Contents/Resources/$l.lproj"; echo '"CFBundleDisplayName" = "Pinselo";' > "$APP/Contents/Resources/$l.lproj/InfoPlist.strings"; done
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> KI-Modell und Symbol"
swiftc "$ROOT/native/Tools/compile_model.swift" -o "$WORK/compile_model"
"$WORK/compile_model" "$ROOT/native/Model/LaMa.mlpackage" "$APP/Contents/Resources/LaMa.mlmodelc"
swiftc "$ROOT/native/Tools/make_icon.swift" -o "$WORK/make_icon"
"$WORK/make_icon" "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signieren"
xattr -cr "$APP"
cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$ROOT/licenses/LaMa-LICENSE.txt" "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo "==> DMG"
mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Pinselo.app"
ln -s /Applications "$WORK/dmg/Applications"
SIZE=$(( $(du -sm "$WORK/dmg" | cut -f1) + 60 ))     # hdiutil schätzt den Platz sonst zu knapp
hdiutil create -quiet -ov -size "${SIZE}m" -fs APFS -volname "Pinselo" -srcfolder "$WORK/dmg" -format UDZO "$DIST/Pinselo-$VERSION.dmg"
rm -rf "$WORK"
du -sh "$APP" "$DIST/Pinselo-$VERSION.dmg"
