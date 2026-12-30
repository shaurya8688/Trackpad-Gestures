#!/bin/bash
# Puts the zip and latest.json into a folder.  package.sh <folder with the app> <version> <notes> <folder>
set -euo pipefail
mkdir -p "$4"
ditto -c -k --keepParent "$1/Trackpad Gestures.app" "$4/Trackpad-Gestures-$2.zip"
python3 - "$2" "$3" > "$4/latest.json" <<'P'
import json, sys
print(json.dumps({"version": sys.argv[1], "file": f"Trackpad-Gestures-{sys.argv[1]}.zip", "notes": sys.argv[2]}, indent=1))
P
