#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

APP="/Applications/OpAmp.app"
TARGET_VERSION="0.4.7"
LOG_DIR="$SCRIPT_DIR/logs"
NO_PAUSE="${OPAMP_NO_PAUSE:-0}"
DRY_RUN="${OPAMP_DRY_RUN:-0}"

pause() {
  if [[ "$NO_PAUSE" == "1" ]]; then return; fi
  echo
  echo -n "按任意键关闭窗口..."
  read -r -k 1 _ || true
  echo
}

fail() {
  echo ""
  echo "✗ $1" >&2
  pause
  exit 1
}

if [[ -t 1 ]]; then clear || true; fi
echo "=============================================="
echo " OpAmp Enhance 一键安装"
echo " 汉化 + Dock 悬停正在播放面板（OpAmp 0.4.7）"
echo "=============================================="
echo

if [[ ! -d "$APP" ]]; then
  fail "没有找到 $APP，请先安装 OpAmp 0.4.7 并打开一次。"
fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
if [[ "$VERSION" != "$TARGET_VERSION" ]]; then
  fail "当前 OpAmp 版本为 $VERSION，本项目目前只支持 OpAmp $TARGET_VERSION。"
fi
echo "✓ 已找到 OpAmp $VERSION"

node_ok() {
  command -v node >/dev/null 2>&1 || return 1
  local major
  major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  [[ "$major" -ge 18 ]]
}

if ! node_ok; then
  echo ""
  echo "! 尚未检测到 Node.js 18 或更高版本。"
  echo "  汉化资源需要 Node.js 来处理；这是唯一需要一次性安装的依赖，"
  echo "  安装完成后，以后使用不需要再打开终端。"
  echo "  即将打开 Node.js 官方下载页面，安装好 Node.js 后回到这里按回车继续。"
  if [[ "$DRY_RUN" != "1" ]]; then
    open "https://nodejs.org/zh-cn/download" >/dev/null 2>&1 || true
  fi
  while ! node_ok; do
    echo
    echo -n "已在另一个窗口安装好 Node.js 后，按回车继续（Ctrl+C 可退出）..."
    read -r _ || fail "已取消安装。"
  done
fi
NODE_VERSION="$(node --version)"
echo "✓ Node.js $NODE_VERSION"

if [[ "${OPAMP_FORCE_PREBUILT:-0}" == "1" ]] || ! xcrun --find clang >/dev/null 2>&1; then
  if [[ -f "$SCRIPT_DIR/prebuilt/libOpAmpEnhance.dylib" ]]; then
    echo "! 未使用 Xcode Command Line Tools，将使用项目自带的通用预编译增强库"
    export OPAMP_USE_PREBUILT_DYLIB=1
  else
    fail "需要 Xcode Command Line Tools（用于编译原生增强库），请运行 xcode-select --install 后重试。"
  fi
else
  echo "✓ 检测到 Xcode Command Line Tools，将编译原生增强库"
  export OPAMP_USE_PREBUILT_DYLIB=0
fi

if [[ "$DRY_RUN" == "1" ]]; then
  echo ""
  echo "✓ 环境检查通过（dry-run，未修改 OpAmp）"
  pause
  exit 0
fi

if [[ ! -w "/Applications" ]]; then
  fail "当前用户无法写入 /Applications。请确认当前账户是管理员，或先修正 /Applications 权限后重试。"
fi

mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/install-$(date +%Y%m%d-%H%M%S).log"
echo ""
echo "开始构建并安装，完成后 OpAmp 会自动重新打开。"
echo "安装日志：$LOG_FILE"
echo "----------------------------------------------"

set +e
"$SCRIPT_DIR/scripts/install.sh" 2>&1 | tee "$LOG_FILE"
STATUS="${pipestatus[1]}"
set -e

if [[ "$STATUS" -ne 0 ]]; then
  echo ""
  echo "✗ 安装失败（退出码 $STATUS）。完整日志：$LOG_FILE" >&2
  echo "  如果 OpAmp 已被关闭，通常安装脚本会自动恢复旧版本。" >&2
  pause
  exit "$STATUS"
fi

echo ""
echo "=============================================="
echo " ✓ 安装完成，OpAmp 已重新启动"
echo " 现在把鼠标停在 Dock 的 OpAmp 图标上即可使用。"
echo " 原版备份与回滚脚本均保留在项目目录中。"
echo "=============================================="
pause
