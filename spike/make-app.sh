#!/bin/bash
# Wraps the release build into build/tapspike.app so macOS asks for permissions on behalf of
# "tapspike" (not the terminal) — closer to how the real app will behave. Signed with the
# Apple Development identity if there is one, so a permission survives rebuilds.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release >/dev/null
BIN=.build/release/tapspike
APP=build/tapspike.app

mkdir -p "$APP/Contents/MacOS"
if ! cmp -s "$BIN" "$APP/Contents/MacOS/tapspike"; then
  /bin/cp -f "$BIN" "$APP/Contents/MacOS/tapspike"
  cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>tapspike</string>
  <key>CFBundleIdentifier</key><string>me.raddatz.tapboard.spike</string>
  <key>CFBundleName</key><string>tapspike</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
  IDENTITY=$(security find-identity -v -p codesigning | sed -nE 's/.*"(Apple Development: [^"]+)".*/\1/p' | head -1)
  codesign --force --options runtime --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1
  echo "built $APP (signed: ${IDENTITY:-ad-hoc})"
fi
