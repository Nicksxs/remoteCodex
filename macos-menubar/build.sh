#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/dist/RemoteCodex.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

mkdir -p "$MACOS"

swiftc \
  -O \
  -framework AppKit \
  -framework CoreImage \
  "$ROOT/macos-menubar/main.swift" \
  -o "$MACOS/RemoteCodex"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>RemoteCodex</string>
  <key>CFBundleIdentifier</key>
  <string>com.remotecodex.menubar</string>
  <key>CFBundleName</key>
  <string>Remote Codex</string>
  <key>CFBundleDisplayName</key>
  <string>Remote Codex</string>
  <key>CFBundleVersion</key>
  <string>0.2.0</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.0</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

echo "Built: $APP_DIR"
