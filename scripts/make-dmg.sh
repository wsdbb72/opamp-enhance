#!/bin/zsh
# Build the drag-to-install DMG for 宇宙音乐 from an already built app bundle.
#   usage: make-dmg.sh <app-path> <x64|arm64> <output-dmg>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?app path required}"
ARCH="${2:?arch label required (x64|arm64)}"
OUT="${3:?output dmg required}"

if [[ ! -d "$APP" ]]; then
  echo "App bundle not found: $APP" >&2
  exit 1
fi
case "$ARCH" in
  x64)   ARCH_LINE="本包已包含完整应用与增强组件，独立运行。适用于 Intel Mac；Apple Silicon 请用 arm64 版。" ;;
  arm64) ARCH_LINE="本包已包含完整应用与增强组件，独立运行。仅适用于 Apple Silicon（M 系列）Mac。" ;;
  *) echo "Unknown arch label: $ARCH" >&2; exit 1 ;;
esac

VOLNAME="宇宙音乐 0.4.8 ${ARCH}"
STAGE="$(mktemp -d /tmp/cosmos-dmg-stage.XXXXXX)"
chmod 755 "$STAGE"
RW="$(mktemp -u /tmp/cosmos-dmg-rw.XXXXXX).dmg"
trap 'hdiutil detach "/Volumes/${VOLNAME}" >/dev/null 2>&1 || true; /bin/rm -rf "$STAGE" "$RW"' EXIT

echo "==> Staging $APP"
ditto "$APP" "$STAGE/宇宙音乐.app"
if [[ -e "$STAGE/宇宙音乐.app/Contents/CodeResources" ]]; then
  echo "Refusing to package: stale notarization ticket found in $APP" >&2
  exit 4
fi
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/brand/宇宙音乐.icns" "$STAGE/.VolumeIcon.icns"

cat > "$STAGE/安装说明.txt" <<EOF
宇宙音乐 0.4.8（OpAmp 增强版 · macOS ${ARCH}）

安装：把「宇宙音乐.app」拖到右侧 Applications 文件夹即可，无需先安装官方 OpAmp。
      ${ARCH_LINE}

首次打开提示「无法验证开发者」时：在应用上右键 → 打开 → 再点「打开」；
或终端执行：xattr -cr /Applications/宇宙音乐.app

$( [[ "$ARCH" == "arm64" ]] && echo "Intel Mac 请使用 x64 版 DMG。"$'\n' )
数据说明：沿用官方 OpAmp 的数据目录（Application Support/com.itsnwa.opamp），
          如本机装过官方版，曲库、设置与 Plex 登录会自动沿用。

功能：简体中文界面、新版全屏播放面板、强制深色主题、Dock 悬停播放悬浮窗、宇宙音乐品牌与图标。
EOF

echo "==> Creating read-write image"
hdiutil create -quiet -volname "$VOLNAME" -srcfolder "$STAGE" -ov -format UDRW -fs HFS+ "$RW"
MOUNT_DIR="$(hdiutil attach -nobrowse "$RW" | awk -F'\t' '/\/Volumes\// {print $NF}' | tail -1)"
echo "==> Mounted at $MOUNT_DIR"
# Custom volume icon flag (Finder shows .VolumeIcon.icns only with the C bit set).
SetFile -a C "$MOUNT_DIR"
sync
hdiutil detach -quiet "$MOUNT_DIR"

echo "==> Compressing to UDZO: $OUT"
mkdir -p "$(dirname "$OUT")"
hdiutil convert -quiet "$RW" -format UDZO -o "$OUT" -ov
ls -lh "$OUT"
