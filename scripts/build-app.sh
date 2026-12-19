#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="${1:-/Applications/OpAmp.app}"
BUILD="$ROOT/build"
STAGE="$BUILD/OpAmp-enhance.app"
ARCH="${OPAMP_ARCH:-x86_64}"

if [[ ! -d "$SOURCE_APP" ]]; then
  echo "Source app not found: $SOURCE_APP" >&2
  exit 2
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SOURCE_APP/Contents/Info.plist")"
# 已适配的版本：0.4.7 与 0.4.8。补丁脚本按版本自动选择压缩符号表，
# 但其他版本仍需先核对锚点，不能盲目放行。
SUPPORTED_VERSIONS=("0.4.7" "0.4.8")
if [[ ! " ${SUPPORTED_VERSIONS[*]} " =~ " ${VERSION} " && "${OPAMP_ALLOW_OTHER_VERSION:-0}" != "1" ]]; then
  echo "This project targets OpAmp ${SUPPORTED_VERSIONS[*]} (found $VERSION)." >&2
  echo "Set OPAMP_ALLOW_OTHER_VERSION=1 only when adapting the translations/offsets for another version." >&2
  exit 2
fi

echo "==> Staging $SOURCE_APP (version $VERSION)"
rm -rf "$BUILD"
mkdir -p "$BUILD"
ditto "$SOURCE_APP" "$STAGE"
mkdir -p "$STAGE/Contents/Frameworks"

echo "==> Extracting embedded JS/HTML/CSS assets"
node "$ROOT/scripts/extract-assets.cjs" "$STAGE/Contents/MacOS/opamp" "$BUILD"

echo "==> Applying Simplified Chinese translations"
node "$ROOT/scripts/build-localized.cjs" "$BUILD"

echo "==> Applying the redesigned fullscreen player panel"
node "$ROOT/scripts/patch-fullscreen.cjs" "$BUILD"

# 宇宙音乐品牌化：替换前端可见的 OpAmp 文案（OPAMP_BRAND=0 可关闭）。
BRAND="${OPAMP_BRAND:-宇宙音乐}"
if [[ "$BRAND" != "0" ]]; then
  echo "==> Applying \"$BRAND\" branding to frontend text"
  node "$ROOT/scripts/patch-brand.cjs" "$BUILD" "$BRAND"
fi

echo "==> Patching the staging executable"
node "$ROOT/scripts/patch-assets.cjs" "$STAGE/Contents/MacOS/opamp" "$BUILD"

echo "==> Preparing and injecting native Dock/menu library"
DYLIB_OUT="$STAGE/Contents/Frameworks/libOpAmpEnhance.dylib"
if [[ "${OPAMP_USE_PREBUILT_DYLIB:-0}" == "1" ]]; then
  PREBUILT="$ROOT/prebuilt/libOpAmpEnhance.dylib"
  if [[ ! -f "$PREBUILT" ]]; then
    echo "Prebuilt library not found: $PREBUILT" >&2
    echo "Run scripts/build-prebuilt.sh or build with Xcode Command Line Tools." >&2
    exit 3
  fi
  cp "$PREBUILT" "$DYLIB_OUT"
  echo "Using bundled universal prebuilt library (x86_64 + arm64)"
else
  "$ROOT/scripts/build-dylib.sh" "$DYLIB_OUT" "$ARCH"
fi
node "$ROOT/scripts/inject-dylib.cjs" "$STAGE/Contents/MacOS/opamp" '@executable_path/../Frameworks/libOpAmpEnhance.dylib'

# 品牌化打包：显示名 / 图标 / bundle 命名（标识符保持 com.itsnwa.opamp 不变，
# 以免丢失 Application Support 里的资料库、设置与 Plex 登录）。
if [[ "$BRAND" != "0" ]]; then
  PLIST="$STAGE/Contents/Info.plist"
  ICNS="$ROOT/brand/$BRAND.icns"
  echo "==> Rebranding bundle as $BRAND"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName $BRAND" "$PLIST"
  /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $BRAND" "$PLIST" 2>/dev/null ||
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $BRAND" "$PLIST"
  if [[ -f "$ICNS" ]]; then
    cp "$ICNS" "$STAGE/Contents/Resources/$BRAND.icns"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile $BRAND" "$PLIST"
  else
    echo "  (brand/$BRAND.icns missing; keeping original icon)"
  fi
  mv "$STAGE" "$BUILD/$BRAND.app"
  STAGE="$BUILD/$BRAND.app"
fi

echo "==> Codesigning"
for nested in \
  "$STAGE"/Contents/Helpers/* \
  "$STAGE"/Contents/PlugIns/*.appex
do
  [[ -e "$nested" ]] || continue
  codesign --force --sign - --options runtime \
    --entitlements "$ROOT/config/opamp-entitlements.plist" "$nested"
done
codesign --force --sign - --options runtime \
  --entitlements "$ROOT/config/opamp-entitlements.plist" \
  "$STAGE/Contents/Frameworks/libOpAmpEnhance.dylib"
codesign --force --sign - --options runtime \
  --entitlements "$ROOT/config/opamp-entitlements.plist" "$STAGE"
xattr -dr com.apple.quarantine "$STAGE" 2>/dev/null || true
codesign --verify --strict --deep "$STAGE"

echo "Built: $STAGE"
echo "Install with: $ROOT/scripts/install.sh  (or: OPAMP_SKIP_BUILD=1 $ROOT/scripts/install.sh)"
