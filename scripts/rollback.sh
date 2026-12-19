#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="/Applications/OpAmp.app"
BACKUP="${1:-}"
if [[ -z "$BACKUP" ]]; then
  # 未显式指定时，回退到与已安装版本相符的原版备份。
  INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || true)"
  if [[ -n "$INSTALLED_VERSION" && -d "$ROOT/backups/OpAmp-${INSTALLED_VERSION}-original.app" ]]; then
    BACKUP="$ROOT/backups/OpAmp-${INSTALLED_VERSION}-original.app"
  else
    BACKUP="$ROOT/backups/OpAmp-0.4.7-original.app"
  fi
fi

if [[ ! -d "$BACKUP" ]]; then
  echo "Backup not found: $BACKUP" >&2
  echo "Pass an explicit path: scripts/rollback.sh /path/to/OpAmp-original.app" >&2
  exit 2
fi

echo "==> Stopping OpAmp"
osascript -e 'tell application "OpAmp" to quit' >/dev/null 2>&1 || true
for i in {1..15}; do
  pgrep -x opamp >/dev/null 2>&1 || break
  sleep 0.2
done
if pgrep -x opamp >/dev/null 2>&1; then
  pkill -TERM -x opamp 2>/dev/null || true
  sleep 1
fi
if pgrep -x opamp >/dev/null 2>&1; then
  pkill -KILL -x opamp 2>/dev/null || true
  sleep 0.5
fi

echo "==> Restoring $BACKUP"
SWAP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/opamp-enhance-rollback.XXXXXX")"
if [[ -d "$APP" ]]; then mv "$APP" "$SWAP_DIR/OpAmp-enhanced.app"; fi
if ! ditto "$BACKUP" "$APP"; then
  if [[ -d "$SWAP_DIR/OpAmp-enhanced.app" ]]; then mv "$SWAP_DIR/OpAmp-enhanced.app" "$APP"; fi
  rm -rf "$SWAP_DIR"
  exit 3
fi
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
codesign --verify --strict --deep "$APP" || true
rm -rf "$SWAP_DIR"
open "$APP"
echo "Restored $APP from $BACKUP"
