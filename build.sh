#!/bin/zsh
# Compila "Img–Optimizer.app" con las Command Line Tools (no hace falta Xcode).
#   ./build.sh            compila en build/
#   ./build.sh --install  además la copia a /Applications e instala la Acción rápida de Finder
set -euo pipefail
cd "$(dirname "$0")"

# Mínimo de macOS. libwebp se compila desde su código para este mismo mínimo y se enlaza
# estática dentro de la app (ver scripts/build-libwebp.sh).
MIN_MACOS="14.0"
MIN_MACOS="$MIN_MACOS" ./scripts/build-libwebp.sh
WEBP="build/vendor/libwebp"

NAME="Img–Optimizer"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library -target "arm64-apple-macos$MIN_MACOS" \
  -import-objc-header Sources/WebP.h -Xcc -I"$WEBP/include" \
  Sources/*.swift "$WEBP/lib/libwebp.a" "$WEBP/lib/libsharpyuv.a" \
  -o "$APP/Contents/MacOS/ImgOptimizer"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/Licenses"
cp LICENSE "$APP/Contents/Resources/Licenses/Img-Optimizer-LICENSE.txt"
cp "$WEBP/COPYING" "$APP/Contents/Resources/Licenses/libwebp-COPYING.txt"
cp "$WEBP/PATENTS" "$APP/Contents/Resources/Licenses/libwebp-PATENTS.txt"
[[ -f Icon/AppIcon.icns ]] || swift Icon/make-icon.swift Icon/AppIcon.icns
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Listo: $APP"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e "quit app \"$NAME\"" 2>/dev/null || true
  rm -rf "/Applications/$NAME.app"
  ditto "$APP" "/Applications/$NAME.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$NAME.app"

  # Acción rápida "Optimize with Img–Optimizer" (en español: "Optimizar con Img–Optimizer") para el clic derecho de Finder.
  WORKFLOW="Optimize with $NAME.workflow"
  rm -rf ~/Library/Services/"Optimizar con $NAME.workflow"  # nombre anterior
  mkdir -p ~/Library/Services
  rm -rf ~/Library/Services/"$WORKFLOW"
  ditto "Finder/$WORKFLOW" ~/Library/Services/"$WORKFLOW"
  /System/Library/CoreServices/pbs -update
  echo "Instalada en /Applications y Acción rápida en ~/Library/Services"
fi
