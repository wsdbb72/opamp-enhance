#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/prebuilt/libOpAmpEnhance.dylib"
SDK="$(xcrun --show-sdk-path)"

mkdir -p "$ROOT/prebuilt"
clang -dynamiclib -arch x86_64 -arch arm64 -isysroot "$SDK" -mmacosx-version-min=13.0 -fobjc-arc \
  -framework AppKit \
  -framework ApplicationServices \
  -framework MediaPlayer \
  -framework QuartzCore \
  -framework WebKit \
  -framework Foundation \
  -install_name '@executable_path/../Frameworks/libOpAmpEnhance.dylib' \
  "$ROOT/src/native-enhance.m" -o "$OUT"
codesign --force --sign - "$OUT"
lipo -info "$OUT"
echo "Built universal prebuilt library: $OUT"
