#!/bin/zsh
# Compila "Optimiza Imágenes.app" con las Command Line Tools (no hace falta Xcode).
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Optimiza Imágenes.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -target arm64-apple-macos14.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/OptimizaImagenes"
cp Info.plist "$APP/Contents/Info.plist"
[[ -f Icon/AppIcon.icns ]] || swift Icon/make-icon.swift Icon/AppIcon.icns
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Listo: $APP"
