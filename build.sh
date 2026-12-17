#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="DisplayResBar"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx13.0"
MODULE_CACHE="$BUILD_DIR/.module-cache"

SDK_PATH=""
DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ -n "$DEV_DIR" && -d "$DEV_DIR/SDKs/MacOSX.sdk" ]]; then
  SDK_PATH="$DEV_DIR/SDKs/MacOSX.sdk"
else
  SDK_PATH="$(xcrun --show-sdk-path)"
fi

echo "Building $APP_NAME for $TARGET using SDK $SDK_PATH..."

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$MODULE_CACHE"

swiftc \
  -O \
  -target "$TARGET" \
  -sdk "$SDK_PATH" \
  -module-cache-path "$MODULE_CACHE" \
  -framework AppKit \
  -framework CoreGraphics \
  "$SCRIPT_DIR/Sources/DisplayManager.swift" \
  "$SCRIPT_DIR/Sources/AppDelegate.swift" \
  "$SCRIPT_DIR/Sources/main.swift" \
  -o "$MACOS_DIR/$APP_NAME"

cp "$SCRIPT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "Built successfully: $APP_BUNDLE"
