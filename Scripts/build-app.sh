#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="CursorUsageBar"
BUILD_DIR="$ROOT_DIR/.build/direct"
APP_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
SDK="$(xcrun --show-sdk-path)"

mkdir -p "$BUILD_DIR"

echo "==> Compiling $APP_NAME..."
# Prefer direct swiftc because some CLT installs have a broken SwiftPM PackageDescription.
swiftc \
  -sdk "$SDK" \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit \
  -framework WebKit \
  -framework Security \
  -o "$BUILD_DIR/$APP_NAME" \
  Sources/CursorUsageBar/*.swift

echo "==> Assembling app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BUILD_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
chmod +x "$MACOS_DIR/$APP_NAME"

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
fi

echo "==> Done: $APP_DIR"
echo "Run with: open \"$APP_DIR\""
