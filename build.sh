#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/StandReminder.app"
ARCH="${ARCH:-$(uname -m)}"

cd "$ROOT"
mkdir -p "$BUILD/.cache" "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -swift-version 5 -O \
  -target "${ARCH}-apple-macosx15.0" \
  -module-cache-path "$BUILD/.cache" \
  -framework AppKit -framework CoreGraphics -framework UserNotifications \
  src/Engine.swift src/AppDelegate.swift src/main.swift \
  -o "$BUILD/StandReminder"

cp "$BUILD/StandReminder" "$APP/Contents/MacOS/StandReminder"
cp src/Info.plist "$APP/Contents/Info.plist"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP" >/dev/null
echo "Built: $APP"
