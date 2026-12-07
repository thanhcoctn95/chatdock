#!/bin/bash
# Builds build/ChatDock.app and signs it. Set CHATDOCK_SIGN_IDENTITY to override the identity.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
APP="$ROOT/build/ChatDock.app"
cd "$ROOT"

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

if [ ! -f "$ROOT/build/AppIcon.icns" ] || [ "$ROOT/scripts/make-icon.swift" -nt "$ROOT/build/AppIcon.icns" ]; then
  rm -rf "$ROOT/build/AppIcon.iconset"
  swift "$ROOT/scripts/make-icon.swift" "$ROOT/build/AppIcon.iconset"
  iconutil -c icns "$ROOT/build/AppIcon.iconset" -o "$ROOT/build/AppIcon.icns"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/ChatDock" "$APP/Contents/MacOS/ChatDock"
cp "$BIN_DIR/chatdock-mcp" "$APP/Contents/MacOS/chatdock-mcp"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT/Resources/vi.lproj" "$APP/Contents/Resources/"
cp -R "$ROOT/Resources/ServiceIcons" "$APP/Contents/Resources/"
cp "$ROOT/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/CREDITS.md" "$APP/Contents/Resources/CREDITS.md"

IDENTITY="${CHATDOCK_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
# Nested executables are signed before the bundle that seals them.
codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP/Contents/MacOS/chatdock-mcp"
codesign --force --options runtime --timestamp=none \
  --entitlements "$ROOT/Resources/ChatDock.entitlements" \
  --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signed with: $IDENTITY)"
