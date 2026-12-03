#!/bin/zsh
# Builds TouchBridge.app (menu bar only, ad-hoc signed) into ./build.
# --install also copies it to ~/Applications (the copy Launch at Login runs),
# quitting any running copy first and reopening it afterwards.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/TouchBridge.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/TouchBridge "$APP/Contents/MacOS/TouchBridge"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.touchbridge</string>
  <key>CFBundleName</key><string>TouchBridge</string>
  <key>CFBundleExecutable</key><string>TouchBridge</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/TouchBridge.app"
  pkill -x TouchBridge 2>/dev/null && sleep 1 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and opened $DEST"
fi
