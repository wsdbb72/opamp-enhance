#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="/Applications/OpAmp.app"
BUILD="$ROOT/build"
STAGE="$BUILD/OpAmp-enhance.app"
BACKUP_DIR="$ROOT/backups"

if [[ ! -d "$APP" ]]; then
  echo "OpAmp is not installed at $APP" >&2
  exit 2
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
mkdir -p "$BACKUP_DIR"
ORIGINAL_BACKUP="$BACKUP_DIR/OpAmp-${VERSION}-original.app"

if [[ "${OPAMP_SKIP_BUILD:-0}" != "1" ]]; then
  if [[ -d "$ORIGINAL_BACKUP" ]]; then
    echo "==> Building from clean original backup: $ORIGINAL_BACKUP"
    "$ROOT/scripts/build-app.sh" "$ORIGINAL_BACKUP"
  else
    echo "==> Building from installed app: $APP"
    "$ROOT/scripts/build-app.sh" "$APP"
  fi
fi
if [[ ! -d "$STAGE" ]]; then
  echo "Missing staged app: $STAGE. Run scripts/build-app.sh first." >&2
  exit 2
fi

if [[ ! -d "$ORIGINAL_BACKUP" ]]; then
  echo "==> Backing up current app to $ORIGINAL_BACKUP"
  ditto "$APP" "$ORIGINAL_BACKUP"
fi

echo "==> Stopping OpAmp"
osascript -e 'tell application "OpAmp" to quit' >/dev/null 2>&1 || true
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
mv "$APP" "$SWAP_DIR/OpAmp.app"
restore_previous() {
  rm -rf "$APP"
  mv "$SWAP_DIR/OpAmp.app" "$APP"
  rm -rf "$SWAP_DIR"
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

rm -rf "$SWAP_DIR"
echo "Installed OpAmp enhance into $APP"
echo "Original backup: $ORIGINAL_BACKUP"
echo "Rollback with: $ROOT/scripts/rollback.sh"
echo "Note: macOS may ask you to re-allow OpAmp access to music folders or automation after re-signing."
