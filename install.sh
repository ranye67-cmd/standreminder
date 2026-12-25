#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT/build/StandReminder.app"
APP_DEST="/Applications/StandReminder.app"
LABEL="com.ranye.standup-reminder"
PLIST_SRC="$ROOT/launchagent/$LABEL.plist"
PLIST_DEST="$HOME/Library/LaunchAgents/$LABEL.plist"

if [ ! -d "$APP_SRC" ]; then
  echo "请先运行 ./build.sh" >&2
  exit 1
fi

if [ ! -w /Applications ]; then
  echo "没有写入 /Applications 的权限，请先确保当前用户可写入该目录。" >&2
  exit 1
fi

if pgrep -x StandReminder >/dev/null 2>&1; then
  echo "StandReminder 已在运行，请先从菜单栏退出后再安装。" >&2
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents"
ditto "$APP_SRC" "$APP_DEST"
cp "$PLIST_SRC" "$PLIST_DEST"
chmod 644 "$PLIST_DEST"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_DEST"
open -a "$APP_DEST"

echo "已安装并启动：$APP_DEST"
echo "第一次运行时，请在 macOS 通知权限提示中选择“允许”。"
