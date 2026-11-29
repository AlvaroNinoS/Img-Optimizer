#!/bin/zsh
# Compila "Optimiza Imágenes.app" con las Command Line Tools (no hace falta Xcode).
set -euo pipefail
cd "$(dirname "$0")"

# libwebp (brew install webp) solo hace falta para compilar: se enlaza estática dentro de la app.
WEBP="$(brew --prefix webp 2>/dev/null || true)"
if [[ ! -f "$WEBP/lib/libwebp.a" ]]; then
  echo "Falta libwebp. Instálala con: brew install webp" >&2
  exit 1
fi

APP="build/Optimiza Imágenes.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -target arm64-apple-macos26.0 \
  -import-objc-header Sources/WebP.h -Xcc -I"$WEBP/include" \
  Sources/*.swift "$WEBP/lib/libwebp.a" "$WEBP/lib/libsharpyuv.a" \
  -o "$APP/Contents/MacOS/OptimizaImagenes"
cp Info.plist "$APP/Contents/Info.plist"
[[ -f Icon/AppIcon.icns ]] || swift Icon/make-icon.swift Icon/AppIcon.icns
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Listo: $APP"
