#!/bin/bash
# Rebuilds site/scene.js after a change to web/scene.js
set -euo pipefail
cd "$(dirname "$0")"
[ -d node_modules ] || npm install --silent --no-save three esbuild
npx esbuild scene.js --bundle --minify --format=iife --target=es2021 --outfile=../site/scene.js
