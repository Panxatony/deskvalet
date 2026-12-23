#!/bin/bash
# Baut und signiert "Deskvalet.app" und packt sie in "Deskvalet.dmg".
#   OUT             Zielordner (Standard: dist)
#   SIGN_IDENTITY   Zertifikat (Standard: Developer ID Application)
#   NOTARY_PROFILE  Optional: notarytool-Profil, dann werden App und DMG bei Apple notarisiert
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${OUT:-dist}"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
NAME="Deskvalet"
APP="$OUT/$NAME.app"
DMG="$OUT/$NAME.dmg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Nur Apple Silicon
BUILD=(swift build -c release --arch arm64)
"${BUILD[@]}" --product Deskvalet
BIN="$("${BUILD[@]}" --show-bin-path)/Deskvalet"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp -R Resources/de.lproj Resources/en.lproj "$APP/Contents/Resources/"
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 15.0 --output-format human-readable-text --warnings --errors \
  --output-partial-info-plist "$WORK/icon.plist"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

notarize() { xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait; }

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --keepParent "$APP" "$WORK/app.zip"
  notarize "$WORK/app.zip"
  xcrun stapler staple "$APP"
fi

# Disk-Image mit App, Verweis auf den Programme-Ordner und Kurzanleitung in zwei Sprachen.
# Erst beschreibbar, weil das Hintergrundbild über den Volume-Pfad gefunden wird.
if [[ -e "/Volumes/$NAME" ]]; then
  echo "Bitte zuerst das Volume „$NAME“ auswerfen." >&2
  exit 1
fi
mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/$NAME.app"
ln -s /Applications "$WORK/dmg/Applications"
cp docs/Kurzanleitung.txt "$WORK/dmg/Kurzanleitung.txt"
cp docs/QuickGuide.txt "$WORK/dmg/Quick Guide.txt"
hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/dmg" -fs APFS -format UDRW -size 40m "$WORK/rw.dmg"
hdiutil attach -quiet -nobrowse -noautoopen "$WORK/rw.dmg"
trap 'hdiutil detach -quiet "/Volumes/$NAME" 2>/dev/null || true; rm -rf "$WORK"' EXIT
swift scripts/dmg-layout.swift "/Volumes/$NAME"
sync
hdiutil detach -quiet "/Volumes/$NAME"
trap 'rm -rf "$WORK"' EXIT
rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -o "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  notarize "$DMG"
  xcrun stapler staple "$DMG"
fi
echo "Fertig: $APP und $DMG"
