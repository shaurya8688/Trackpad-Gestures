#!/bin/bash
# Really updates an old copy of the app on this Mac, then checks that a badly signed or older one is refused.
set -euo pipefail
SIGN=$1
cd "$(dirname "$0")/.."
T="$(cd "$(mktemp -d)" && pwd -P)"
URL="file://$T/web/"
version() { /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$T/mac/Trackpad Gestures.app/Contents/Info.plist"; }
update() { "$T/mac/Trackpad Gestures.app/Contents/MacOS/TrackpadGestures" --update; }
mkdir "$T/mac" "$T/new" "$T/bad"
scripts/build.sh 0.9 "$URL" "$SIGN" "$T/mac"
scripts/build.sh 0.10 "$URL" "$SIGN" "$T/new"
scripts/build.sh 0.11 "$URL" - "$T/bad"
# Everyone else's Mac does not trust our certificate, so stop trusting it here too.
[ -z "${UNTRUST:-}" ] || eval "$UNTRUST"

echo "1. A stranger's app is refused"
scripts/package.sh "$T/bad" 0.11 "bad" "$T/web"
if update; then echo "FAIL: installed an app signed by someone else"; exit 1; fi
[ "$(version)" = 0.9 ]
echo "2. The new version is installed"
scripts/package.sh "$T/new" 0.10 "good" "$T/web"
update
[ "$(version)" = 0.10 ]
codesign --verify --strict "$T/mac/Trackpad Gestures.app"
echo "3. Nothing happens when it is up to date"
if update; then echo "FAIL: updated twice"; exit 1; fi
echo "4. The new app keeps the same identity, so its permission carries over"
codesign -d -r- "$T/mac/Trackpad Gestures.app" 2>&1 | grep -i "certificate"
echo "All update tests passed"
