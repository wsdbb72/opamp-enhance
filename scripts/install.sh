#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
BACKUP_DIR="$ROOT/backups"

# 产物可能是品牌化命名（宇宙音乐.app）或 OpAmp-enhance.app。
STAGE="$(ls -d "$BUILD"/*.app 2>/dev/null | head -1 || true)"
if [[ -z "$STAGE" ]]; then
  echo "No staged app found in $BUILD. Run scripts/build-app.sh first." >&2
  exit 2
fi
# 安装目标始终与产物同名；旧安装（宇宙音乐.app 或遗留的 OpAmp.app）在成功后被移除。
APP="/Applications/$(basename "$STAGE")"
LEGACY_APP="/Applications/OpAmp.app"
OLD_APP=""
[[ -d "$APP" ]] && OLD_APP="$APP"
[[ -z "$OLD_APP" && -d "$LEGACY_APP" ]] && OLD_APP="$LEGACY_APP"
if [[ -z "$OLD_APP" ]]; then
  echo "OpAmp is not installed at $LEGACY_APP" >&2
  exit 2
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$OLD_APP/Contents/Info.plist")"
mkdir -p "$BACKUP_DIR"
ORIGINAL_BACKUP="$BACKUP_DIR/OpAmp-${VERSION}-original.app"

if [[ "${OPAMP_SKIP_BUILD:-0}" != "1" ]]; then
  if [[ -d "$ORIGINAL_BACKUP" ]]; then
    echo "==> Building from clean original backup: $ORIGINAL_BACKUP"
    "$ROOT/scripts/build-app.sh" "$ORIGINAL_BACKUP"
  else
    echo "==> Building from installed app: $OLD_APP"
    "$ROOT/scripts/build-app.sh" "$OLD_APP"
  fi
  # 构建可能改变了产物命名（品牌化），重新解析。
  STAGE="$(ls -d "$BUILD"/*.app 2>/dev/null | head -1 || true)"
  APP="/Applications/$(basename "$STAGE")"
fi
if [[ ! -d "$STAGE" ]]; then
  echo "Missing staged app: $STAGE. Run scripts/build-app.sh first." >&2
  exit 2
fi

if [[ ! -d "$ORIGINAL_BACKUP" ]]; then
  echo "==> Backing up current app to $ORIGINAL_BACKUP"
  ditto "$OLD_APP" "$ORIGINAL_BACKUP"
fi

echo "==> Stopping OpAmp"
osascript -e 'tell application id "com.itsnwa.opamp" to quit' >/dev/null 2>&1 || true
for i in {1..20}; do
  pgrep -x opamp >/dev/null 2>&1 || break
  sleep 0.2
done
if pgrep -x opamp >/dev/null 2>&1; then
  pkill -TERM -x opamp 2>/dev/null || true
  for i in {1..30}; do
    pgrep -x opamp >/dev/null 2>&1 || break
    sleep 0.2
  done
fi
if pgrep -x opamp >/dev/null 2>&1; then
  pkill -KILL -x opamp 2>/dev/null || true
  sleep 0.5
fi
if pgrep -x opamp >/dev/null 2>&1; then
  echo "Unable to stop the running OpAmp process." >&2
  exit 3
fi

echo "==> Installing $STAGE"
SWAP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/opamp-enhance-swap.XXXXXX")"
mv "$OLD_APP" "$SWAP_DIR/installed.app"
# 品牌化换名时，把旧的 OpAmp.app 一并收进 swap（成功安装后随 swap 删除；
# 原始包始终保留在 backups/，可随时回滚）。
LEGACY_MOVED=0
if [[ "$OLD_APP" != "$LEGACY_APP" && -d "$LEGACY_APP" ]]; then
  mv "$LEGACY_APP" "$SWAP_DIR/OpAmp-legacy.app"
  LEGACY_MOVED=1
fi
restore_previous() {
  mv "$SWAP_DIR/installed.app" "$OLD_APP"
  [[ "$LEGACY_MOVED" == "1" ]] && mv "$SWAP_DIR/OpAmp-legacy.app" "$LEGACY_APP"
  /bin/rm -rf "$SWAP_DIR"
}
if ! ditto "$STAGE" "$APP"; then
  restore_previous
  exit 4
fi
if ! codesign --verify --strict --deep "$APP"; then
  restore_previous
  exit 5
fi
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
if ! open "$APP"; then
  restore_previous
  open "$APP" || true
  exit 6
fi
sleep 3
if ! pgrep -x opamp >/dev/null 2>&1; then
  echo "The enhanced app did not stay running; restoring the previous app." >&2
  restore_previous
  open "$APP" || true
  exit 7
fi

# 旧安装包可能带有官方公证票据，直接删除而不是移入废纸篓（否则会被 lsd 重新
# 索引并触发票据注册，卡住 LaunchServices）。
/bin/rm -rf "$SWAP_DIR"
echo "Installed OpAmp enhance into $APP"
echo "Original backup: $ORIGINAL_BACKUP"
echo "Rollback with: $ROOT/scripts/rollback.sh"
echo "Note: macOS may ask you to re-allow OpAmp access to music folders or automation after re-signing."
