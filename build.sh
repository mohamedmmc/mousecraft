#!/bin/zsh
# Construit build/MouseCraft.app
#   ./build.sh            → compile, assemble et signe l'app
#   ./build.sh --install  → idem + copie dans /Applications et relance
set -euo pipefail

ROOT="${0:A:h}"
cd "$ROOT"
APP="$ROOT/build/MouseCraft.app"

echo "▸ Tests"
swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -n 1

echo "▸ Compilation (release)"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/MouseCraft"

echo "▸ Assemblage de $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MouseCraft"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"

ICONSET="$ROOT/build/AppIcon.iconset"
if [[ ! -f "$ROOT/build/AppIcon.icns" ]]; then
  echo "▸ Icône"
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  swift "$ROOT/Support/make_icon.swift" "$ROOT/build/icon_1024.png"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ROOT/build/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$ROOT/build/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$ROOT/build/AppIcon.icns"
fi
cp "$ROOT/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Une identité de signature stable évite de redonner l'autorisation Accessibilité à chaque build.
# On essaie chaque certificat « Apple Development » et on écarte ceux que macOS déclare révoqués
# (un certificat révoqué empêche l'app de se lancer).
if [[ -n "${MOUSECRAFT_SIGN_IDENTITY:-}" ]]; then
  CANDIDATES=("$MOUSECRAFT_SIGN_IDENTITY")
else
  CANDIDATES=($(security find-identity -v -p codesigning 2>/dev/null \
    | grep "Apple Development" | grep -v REVOKED | awk '{print $2}'))
fi
SIGNED=""
CERT_TMP="$(mktemp -d)"
for IDENTITY in "${CANDIDATES[@]}"; do
  # Vérification OCSP obligatoire : sans elle, un certificat révoqué passe pour valide.
  security find-certificate -a -Z -p 2>/dev/null \
    | awk -v h="$IDENTITY" '/^SHA-1 hash:/{keep=($3==h)} keep' \
    | sed -n '/BEGIN CERT/,/END CERT/p' > "$CERT_TMP/cert.pem"
  if [[ -s "$CERT_TMP/cert.pem" ]] && \
     ! security verify-cert -c "$CERT_TMP/cert.pem" -p codeSign -R ocsp -R require >/dev/null 2>&1; then
    echo "  certificat $IDENTITY révoqué ou invalide, suivant…"
    continue
  fi
  codesign --force --sign "$IDENTITY" --timestamp=none "$APP" 2>/dev/null || continue
  SIGNED="$IDENTITY"
  break
done
rm -rf "$CERT_TMP"
if [[ -n "$SIGNED" ]]; then
  echo "▸ Signé avec le certificat Apple Development $SIGNED"
else
  echo "▸ Signature ad hoc (l'autorisation Accessibilité sera à redonner après chaque build)"
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

if [[ "${1:-}" == "--install" ]]; then
  echo "▸ Installation dans /Applications"
  pkill -x MouseCraft 2>/dev/null || true
  rm -rf /Applications/MouseCraft.app
  cp -R "$APP" /Applications/
  open /Applications/MouseCraft.app
fi

echo "✓ Terminé : $APP"
