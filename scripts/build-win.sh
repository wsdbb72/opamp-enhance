#!/usr/bin/env bash
set -euo pipefail

# Windows 版构建流水线：官方 NSIS 安装包 -> 提取 -> 汉化/全屏/品牌 -> 回写 PE 资源 -> 图标/版本 -> 便携 zip
# 可在 macOS 与 Linux x86_64 上运行（Linux 需要 node、7zz、zip 所需组件；图标 PNG 由仓库预置）。
# 前置：win/OpAmp_0.4.8_x64-setup.exe（官方 0.4.8 x64 安装包）
#       7zz（7-Zip 26.x，用于解 NSIS；可用 SEVENZ 环境变量指定）；node 依赖在 win/tools（png-to-ico、resedit-cli）

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIN="$ROOT/win"
BRAND="${OPAMP_BRAND:-宇宙音乐}"
OS="$(uname -s)"
OUT_ZIP="$ROOT/dist/$BRAND-0.4.8-windows-x64.zip"

[[ -f "$WIN/OpAmp_0.4.8_x64-setup.exe" ]] || { echo "缺少 win/OpAmp_0.4.8_x64-setup.exe" >&2; exit 2; }

SEVENZ="${SEVENZ:-${SEVEN_ZIP:-}}"
if [[ -z "$SEVENZ" ]]; then
  for cand in /tmp/7zdir/7zz "$WIN/tools/7zz" "$(command -v 7zz 2>/dev/null || true)" "$(command -v 7z 2>/dev/null || true)"; do
    if [[ -n "$cand" && -x "$cand" ]]; then SEVENZ="$cand"; break; fi
  done
fi
[[ -n "$SEVENZ" && -x "$SEVENZ" ]] || { echo "找不到 7zz（设 SEVENZ 环境变量或安装 7-Zip）" >&2; exit 2; }

echo "==> Extracting NSIS installer ($OS, 7z: $SEVENZ)"
/bin/rm -rf "$WIN/extracted" "$WIN/build" "$WIN/stage"
"$SEVENZ" x -y -o"$WIN/extracted" "$WIN/OpAmp_0.4.8_x64-setup.exe" >/dev/null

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

# 后端上报的客户端名：get_device_info 返回的 appName 与 x-plex-product 头改为品牌名，
# deviceName（机器名）保持主机名不变。只改 .text 代码字节，resedit 之后仍保持不变。
if [[ "$BRAND" != "0" ]]; then
  echo "==> Patching backend Plex client identity (\"$BRAND\")"
  node "$ROOT/scripts/patch-identity.cjs" "$WIN/stage/opamp.exe" "$BRAND"
fi

if [[ "$BRAND" != "0" && -f "$ROOT/brand/$BRAND.icns" ]]; then
  echo "==> Building ICO and patching PE icon/version"
  ICO_DIR="$WIN/ico"
  # 图标 PNG 输入统一取 win/ico 下已有的 6 档（缺失时才在 macOS 上用 iconset/sips 生成）。
  # 不在每次构建时覆盖已有文件：sips 不同版本生成的 48px PNG 字节可能不同，会导致
  # macOS 与 Linux 构建出的 exe 哈希不一致。
  mkdir -p "$ICO_DIR"
  if [[ "$OS" == "Darwin" ]]; then
    ISET="$ROOT/brand/$BRAND.iconset"
    [[ -f "$ICO_DIR/icon_16.png" ]]  || cp "$ISET/icon_16x16.png" "$ICO_DIR/icon_16.png"
    [[ -f "$ICO_DIR/icon_32.png" ]]  || cp "$ISET/icon_32x32.png" "$ICO_DIR/icon_32.png"
    [[ -f "$ICO_DIR/icon_128.png" ]] || cp "$ISET/icon_128x128.png" "$ICO_DIR/icon_128.png"
    [[ -f "$ICO_DIR/icon_256.png" ]] || cp "$ISET/icon_256x256.png" "$ICO_DIR/icon_256.png"
    [[ -f "$ICO_DIR/icon_48.png" ]]  || sips -s format png -z 48 48 "$ISET/icon_128x128.png" --out "$ICO_DIR/icon_48.png" >/dev/null 2>&1 || true
    [[ -f "$ICO_DIR/icon_64.png" ]]  || sips -s format png -z 64 64 "$ISET/icon_128x128.png" --out "$ICO_DIR/icon_64.png" >/dev/null 2>&1 || true
  fi
  for s in 16 32 48 64 128 256; do
    [[ -f "$ICO_DIR/icon_$s.png" ]] || { echo "缺少 $ICO_DIR/icon_$s.png（非 macOS 环境需预先准备图标 PNG）" >&2; exit 2; }
  done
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
/bin/rm -rf "$WIN/dist" "$OUT_ZIP"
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
# 统一用 7-Zip 生成标准 zip（UTF-8 文件名标志），macOS 与 Linux 产物一致，Windows 资源管理器解压中文目录名不乱码。
(cd "$WIN/dist" && "$SEVENZ" a -tzip -mx=9 "$OUT_ZIP" "$BRAND" >/dev/null)
echo "Built: $OUT_ZIP"

# 若本机有 makensis，顺便生成 NSIS 安装程序（.exe）；OPAMP_SKIP_INSTALLER=1 可跳过。
if [[ "${OPAMP_SKIP_INSTALLER:-0}" != "1" ]] && command -v "${MAKENSIS:-makensis}" >/dev/null 2>&1; then
  bash "$ROOT/scripts/build-win-installer.sh"
fi
