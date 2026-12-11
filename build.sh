#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KindleComicTranslator"
APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$ROOT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

echo "正在编译 $APP_NAME (arm64, macOS 14.0+) ..."
swiftc -O -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -module-cache-path /tmp/swift-module-cache \
  -framework Cocoa \
  -framework ScreenCaptureKit \
  -framework Vision \
  -framework Carbon \
  -framework CoreGraphics \
  -framework ServiceManagement \
  "$ROOT_DIR/Sources/Config.swift" \
  "$ROOT_DIR/Sources/SingleInstance.swift" \
  "$ROOT_DIR/Sources/CaptureAndOCR.swift" \
  "$ROOT_DIR/Sources/Translator.swift" \
  "$ROOT_DIR/Sources/OverlayWindow.swift" \
  "$ROOT_DIR/Sources/HotKeyManager.swift" \
  "$ROOT_DIR/Sources/SettingsWindow.swift" \
  "$ROOT_DIR/Sources/main.swift" \
  -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "正在进行本地签名..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ 构建完成: $APP_BUNDLE"
