#!/bin/bash
# Builds "Trackpad Gestures.app" into a folder.  build.sh <version> <update address> <signing identity or -> <folder>
set -euo pipefail
VERSION=$1 URL=$2 SIGN=$3 OUT=$4
cd "$(dirname "$0")/.."
APP="$OUT/Trackpad Gestures.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun clang -O2 -fobjc-arc ${EXTRA:-} -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
  -framework Cocoa -framework ApplicationServices -framework Security \
  app/main.m -o "$APP/Contents/MacOS/TrackpadGestures"
SET="$(mktemp -d)/icon.iconset"; mkdir "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s app/icon.png --out "$SET/icon_${s}x$s.png" >/dev/null
  sips -z $((s*2)) $((s*2)) app/icon.png --out "$SET/icon_${s}x$s@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/icon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.trackpad-gestures</string>
<key>CFBundleName</key><string>Trackpad Gestures</string>
<key>CFBundleExecutable</key><string>TrackpadGestures</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>LSUIElement</key><true/>
<key>UpdateURL</key><string>$URL</string>
</dict></plist>
PLIST
codesign --force --timestamp=none --sign "$SIGN" "$APP"
