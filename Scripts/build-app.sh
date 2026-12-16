#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Clip Squirrel.app"
CONTENTS="$APP/Contents"

cd "$ROOT"
swift build -c release
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp ".build/release/ClipSquirrel" "$CONTENTS/MacOS/ClipSquirrel"
cp "Assets/ClipSquirrel.png" "$CONTENTS/Resources/ClipSquirrel.png"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Clip Squirrel</string>
    <key>CFBundleDisplayName</key>
    <string>Clip Squirrel</string>
    <key>CFBundleIdentifier</key>
    <string>com.localclipboardmanager.app</string>
    <key>CFBundleExecutable</key>
    <string>ClipSquirrel</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>27.0</string>
</dict>
</plist>
PLIST
echo "Created $APP"
