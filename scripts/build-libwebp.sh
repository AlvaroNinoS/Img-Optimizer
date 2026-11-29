#!/bin/zsh
# Descarga y compila libwebp como biblioteca estática para el mínimo de macOS de la app.
# (La libwebp de Homebrew está compilada para la versión de macOS de cada máquina.)
# Resultado: build/vendor/libwebp/{include,lib}. Solo se recompila si falta.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="1.6.0"
SHA256="e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564"
URL="https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$VERSION.tar.gz"
MIN_MACOS="${MIN_MACOS:-14.0}"
OUT="build/vendor/libwebp"

if [[ -f "$OUT/lib/libwebp.a" && -f "$OUT/COPYING" && -f "$OUT/.version" && "$(cat "$OUT/.version")" == "$VERSION-$MIN_MACOS" ]]; then
  exit 0
fi

WORK="build/vendor/src"
rm -rf "$WORK" "$OUT"
mkdir -p "$WORK" "$OUT/lib" "$OUT/include/webp"
curl -fsSL "$URL" -o "$WORK/libwebp.tar.gz"
echo "$SHA256  $WORK/libwebp.tar.gz" | shasum -a 256 -c - >/dev/null || { echo "Checksum de libwebp incorrecto" >&2; exit 1; }
tar -xzf "$WORK/libwebp.tar.gz" -C "$WORK"

SRC="$WORK/libwebp-$VERSION"
make -C "$SRC" -f makefile.unix -j"$(sysctl -n hw.ncpu)" \
  CC="clang" \
  EXTRA_FLAGS="-arch arm64 -mmacosx-version-min=$MIN_MACOS -DWEBP_USE_THREAD" \
  src/libwebp.a sharpyuv/libsharpyuv.a >/dev/null

cp "$SRC/src/libwebp.a" "$SRC/sharpyuv/libsharpyuv.a" "$OUT/lib/"
cp "$SRC/src/webp/encode.h" "$SRC/src/webp/types.h" "$OUT/include/webp/"
# La licencia BSD de libwebp exige incluir su aviso al distribuir la app.
cp "$SRC/COPYING" "$SRC/PATENTS" "$OUT/"
echo "$VERSION-$MIN_MACOS" > "$OUT/.version"
echo "libwebp $VERSION compilada para macOS $MIN_MACOS"
