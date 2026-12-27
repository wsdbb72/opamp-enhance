#!/usr/bin/env bash
# 宇宙音乐 Windows 安装程序（.exe，NSIS）构建脚本。
#
# 前置：先运行 scripts/build-win.sh 生成 win/stage（opamp.exe / OpAmp Library.exe / models）
#       以及 win/宇宙音乐.ico；本机需有 makensis（Debian/Ubuntu: apt-get install nsis，
#       macOS: brew install makensis）。
# 用法：bash scripts/build-win-installer.sh
#       环境变量 MAKENSIS 可指定 makensis 路径；OPAMP_BRAND 可改品牌名。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIN="$ROOT/win"
BRAND="${OPAMP_BRAND:-宇宙音乐}"
VERSION="0.4.8"
VERSION4="$VERSION.0"
OUT="$ROOT/dist/$BRAND-$VERSION-windows-x64-setup.exe"
STAGE="$WIN/stage"
ICON="$WIN/$BRAND.ico"

MAKENSIS="${MAKENSIS:-$(command -v makensis 2>/dev/null || true)}"
if [[ -z "$MAKENSIS" || ! -x "$MAKENSIS" ]]; then
  echo "找不到 makensis（Debian/Ubuntu: apt-get install nsis；macOS: brew install makensis），或用 MAKENSIS 指定路径" >&2
  exit 2
fi

for f in "$STAGE/opamp.exe" "$STAGE/OpAmp Library.exe" "$STAGE/models/beat_this_small.onnx" "$STAGE/models/mel_spectrogram.onnx" "$STAGE/models/LICENSE-beat-this"; do
  [[ -f "$f" ]] || { echo "缺少 $f，请先运行 scripts/build-win.sh" >&2; exit 2; }
done
[[ -f "$ICON" ]] || { echo "缺少图标 $ICON，请先运行 scripts/build-win.sh" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/cosmos-installer.XXXXXX")"
trap '/bin/rm -rf "$TMP"' EXIT
cp "$ICON" "$TMP/app.ico"
cp "$ROOT/scripts/win-installer.nsi" "$TMP/installer.nsi"

echo "==> Compiling NSIS installer with $MAKENSIS ($("$MAKENSIS" -VERSION | head -1))"
"$MAKENSIS" -V2 -NOCD \
  -DSTAGE="$STAGE" \
  -DICON="$TMP/app.ico" \
  -DOUTFILE="$TMP/cosmos-installer-build.exe" \
  -DVERSION="$VERSION" \
  -DVERSION4="$VERSION4" \
  "$TMP/installer.nsi"

mkdir -p "$ROOT/dist"
/bin/rm -f "$OUT"
mv "$TMP/cosmos-installer-build.exe" "$OUT"
ls -lh "$OUT"
echo "Built: $OUT"
