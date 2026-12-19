#!/bin/zsh
set -euo pipefail

# Windows 版构建流水线：官方 NSIS 安装包 -> 提取 -> 汉化/全屏/品牌 -> 回写 PE 资源 -> 图标/版本 -> 便携 zip
# 前置：win/OpAmp_0.4.8_x64-setup.exe（官方 0.4.8 x64 安装包）
#       7zz（7-Zip 26.x，用于解 NSIS）；node 依赖在 win/tools（png-to-ico、resedit-cli）

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIN="$ROOT/win"
7Z="${7ZZ:-/tmp/7zdir/7zz}"
BRAND="${OPAMP_BRAND:-宇宙音乐}"

[[ -f "$WIN/OpAmp_0.4.8_x64-setup.exe" ]] || { echo "缺少 win/OpAmp_0.4.8_x64-setup.exe" >&2; exit 2; }
command -v "$7Z" >/dev/null || { echo "找不到 7zz（设 7ZZ 环境变量或安装 7-Zip）" >&2; exit 2; }

echo "==> Extracting NSIS installer"
rm -rf "$WIN/extracted" "$WIN/build" "$WIN/stage"
"$7Z" x -y -o"$WIN/extracted" "$WIN/OpAmp_0.4.8_x64-setup.exe" >/dev/null

echo "==> Extracting embedded assets (PE)"
node "$ROOT/scripts/extract-assets-pe.cjs" "$WIN/extracted/opamp.exe" "$WIN/build"

echo "==> Applying Simplified Chinese translations"
node "$ROOT/scripts/build-localized.cjs" "$WIN/build"

echo "==> Applying the redesigned fullscreen player panel"
node "$ROOT/scripts/patch-fullscreen.cjs" "$WIN/build"

if [[ "$BRAND" != "0" ]]; then
  echo "==> Applying \"$BRAND\" branding to frontend text"
  node "$ROOT/scripts/patch-brand.cjs" "$WIN/build" "$BRAND"
fi

echo "==> Staging"
mkdir -p "$WIN/stage"
cp -R "$WIN/extracted/opamp.exe" "$WIN/extracted/OpAmp Library.exe" "$WIN/extracted/models" "$WIN/stage/"

echo "==> Patching embedded assets back into opamp.exe"
node "$ROOT/scripts/patch-assets.cjs" "$WIN/stage/opamp.exe" "$WIN/build"

if [[ "$BRAND" != "0" && -f "$ROOT/brand/$BRAND.icns" ]]; then
  echo "==> Building ICO and patching PE icon/version"
  ICO_DIR="$WIN/ico"
  rm -rf "$ICO_DIR"; mkdir -p "$ICO_DIR"
  for s in 16 32 48 64 128 256; do
    sips -s format png -z $s $s "$ROOT/brand/$BRAND.iconset/icon_128x128.png" --out "$ICO_DIR/icon_$s.png" >/dev/null 2>&1 || true
  done
  # iconset 自带 16/32/128/256 及 @2x，逐档取最合适的源
  cp "$ROOT/brand/$BRAND.iconset/icon_16x16.png" "$ICO_DIR/icon_16.png" 2>/dev/null || true
  cp "$ROOT/brand/$BRAND.iconset/icon_32x32.png" "$ICO_DIR/icon_32.png" 2>/dev/null || true
  sips -s format png -z 48 48 "$ROOT/brand/$BRAND.iconset/icon_128x128.png" --out "$ICO_DIR/icon_48.png" >/dev/null 2>&1 || true
  sips -s format png -z 64 64 "$ROOT/brand/$BRAND.iconset/icon_128x128.png" --out "$ICO_DIR/icon_64.png" >/dev/null 2>&1 || true
  cp "$ROOT/brand/$BRAND.iconset/icon_128x128.png" "$ICO_DIR/icon_128.png" 2>/dev/null || true
  cp "$ROOT/brand/$BRAND.iconset/icon_256x256.png" "$ICO_DIR/icon_256.png" 2>/dev/null || true
  node -e "
    const pngToIco = require('$WIN/tools/node_modules/png-to-ico');
    const fs = require('fs');
    const files = [16,32,48,64,128,256].map(s => '$ICO_DIR/icon_'+s+'.png');
    pngToIco.default(files).then(b => fs.writeFileSync('$WIN/$BRAND.ico', b));
  "
  (cd "$WIN" && tools/node_modules/.bin/resedit \
    --in stage/opamp.exe --out stage/opamp-final.exe \
    --icon "$BRAND.ico" \
    --product-name "$BRAND" --file-description "$BRAND" \
    --file-version "0.4.8.0" --product-version "0.4.8.0" \
    --delete-group-icon 32512 \
    --delete-icon 1 --delete-icon 2 --delete-icon 3 \
    --delete-icon 4 --delete-icon 5 --delete-icon 6)
  mv "$WIN/stage/opamp-final.exe" "$WIN/stage/opamp.exe"
fi

echo "==> Packaging portable zip"
rm -rf "$WIN/dist" "$ROOT/dist/宇宙音乐-0.4.8-windows-x64.zip"
mkdir -p "$WIN/dist/$BRAND"
cp "$WIN/stage/opamp.exe" "$WIN/dist/$BRAND/$BRAND.exe"
cp "$WIN/stage/OpAmp Library.exe" "$WIN/dist/$BRAND/"
cp -R "$WIN/stage/models" "$WIN/dist/$BRAND/"
cat > "$WIN/dist/$BRAND/使用说明.txt" <<EOF
$BRAND (OpAmp 增强版) 0.4.8 - Windows x64 便携版

1. 需要已安装 Microsoft Edge WebView2 运行时（Windows 10/11 一般自带；
   如缺失请到 https://developer.microsoft.com/microsoft-edge/webview2 下载安装）。
2. 解压到任意目录后运行 $BRAND.exe。
3. 首次运行如提示 SmartScreen，点"更多信息"→"仍要运行"。
4. 配置文件保存在 %APPDATA%\com.itsnwa.opamp，与官方版共用数据。

功能：简体中文界面、新版全屏播放面板、强制深色主题、品牌图标。
EOF
mkdir -p "$ROOT/dist"
ditto -ck --keepParent "$WIN/dist/$BRAND" "$ROOT/dist/宇宙音乐-0.4.8-windows-x64.zip"
echo "Built: $ROOT/dist/宇宙音乐-0.4.8-windows-x64.zip"
