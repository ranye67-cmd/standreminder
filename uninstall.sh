#!/bin/bash
set -euo pipefail

LABEL="com.ranye.standup-reminder"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
APP="/Applications/StandReminder.app"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$PLIST"
rm -rf "$APP"
defaults delete "$LABEL" 2>/dev/null || true

echo "已卸载 StandReminder。"
echo "运行日志仍在 ~/Library/Logs/StandReminder.log，可按需手动删除。"
