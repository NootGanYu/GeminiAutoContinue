#!/bin/bash
# Build GeminiAutoContinue.app and package it into a drag-to-install DMG.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/GeminiAutoContinue.app"
DMG="$BUILD/GeminiAutoContinue-macOS.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

"$ROOT/scripts/build-app.sh"

rm -f "$DMG"
cp -R "$APP" "$STAGE/GeminiAutoContinue.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "GeminiAutoContinue" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "Built: $DMG"
