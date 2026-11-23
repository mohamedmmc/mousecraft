#!/bin/zsh
# Fabrique l'installeur de MouseCraft pour une release GitHub.
#   ./release.sh            → build/MouseCraft-<version>.dmg et .zip (app universelle Apple Silicon + Intel)
#   ./release.sh --publish  → idem + crée la release GitHub v<version> avec ces fichiers
#
# La version vient de Support/Info.plist (CFBundleShortVersionString).
# L'app de release est signée « ad hoc » : aucun certificat personnel n'est embarqué.
set -euo pipefail

ROOT="${0:A:h}"
cd "$ROOT"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
OUT="$ROOT/build/release"
APP="$OUT/MouseCraft.app"
DMG="$ROOT/build/MouseCraft-$VERSION.dmg"
ZIP="$ROOT/build/MouseCraft-$VERSION.zip"

echo "▸ Tests"
swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -n 1

echo "▸ Compilation universelle (arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MouseCraft"
lipo -info "$BIN"

echo "▸ Assemblage"
rm -rf "$OUT" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MouseCraft"
cp Support/Info.plist "$APP/Contents/Info.plist"
if [[ ! -f build/AppIcon.icns ]]; then ./build.sh >/dev/null; fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo "▸ DMG"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "MouseCraft $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

echo "▸ ZIP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

shasum -a 256 "$DMG" "$ZIP"

if [[ "${1:-}" == "--publish" ]]; then
  echo "▸ Release GitHub v$VERSION"
  gh release create "v$VERSION" "$DMG" "$ZIP" \
    --title "MouseCraft $VERSION" \
    --notes-file "$ROOT/Support/release-notes.md"
fi

echo "✓ $DMG"
