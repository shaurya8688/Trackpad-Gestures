#!/bin/bash
# Sends a new version to everyone:  ./release.sh 1.6 "What is new, in one line"
set -euo pipefail
cd "$(dirname "$0")"
[ $# = 2 ] || { echo 'Use it like this:  ./release.sh 1.6 "What is new"'; exit 1; }
[[ $1 =~ ^[0-9]+(\.[0-9]+)+$ ]] || { echo "The version must look like 1.6"; exit 1; }
OLD=$(cat VERSION)
[ "$1" != "$OLD" ] && [ "$(printf '%s\n%s\n' "$OLD" "$1" | sort -V | tail -1)" = "$1" ] || { echo "The new version must be higher than $OLD"; exit 1; }
echo "$1" > VERSION; echo "$2" > NOTES.txt
git add -A; git commit -m "Version $1: $2"; git push
echo "Sent. In about 5 minutes the website has $1 and the Update button appears in everyone's app."
