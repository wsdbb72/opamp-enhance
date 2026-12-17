#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/libOpAmpEnhance.dylib}"
ARCH="${2:-${OPAMP_ARCH:-x86_64}}"
SDK="$(xcrun --show-sdk-path)"

mkdir -p "$(dirname "$OUT")"
clang -dynamiclib -arch "$ARCH" -isysroot "$SDK" -mmacosx-version-min=13.0 -fobjc-arc \
  -framework AppKit \
  -framework ApplicationServices \
  -framework MediaPlayer \
  -framework QuartzCore \
  -framework WebKit \
  -framework Foundation \
  -install_name '@executable_path/../Frameworks/libOpAmpEnhance.dylib' \
  "$ROOT/src/native-enhance.m" -o "$OUT"

echo "Built $OUT ($ARCH)"
