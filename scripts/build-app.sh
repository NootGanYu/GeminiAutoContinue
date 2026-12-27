#!/bin/bash
# Build GeminiAutoContinue.app (universal: arm64 + x86_64), ad-hoc signed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Sources/GUI"
RES="$ROOT/Resources"
BUILD="$ROOT/build"
APP="$BUILD/GeminiAutoContinue.app"
TMP_DIR="$(mktemp -d)"
TMP_APP="$TMP_DIR/GeminiAutoContinue.app"
TMP_ARM="$TMP_DIR/GeminiAutoContinue-arm64"
TMP_X86="$TMP_DIR/GeminiAutoContinue-x86_64"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$BUILD"
rm -rf "$APP"
mkdir -p "$TMP_APP/Contents/MacOS" "$TMP_APP/Contents/Resources"

swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos13.0 \
  "$ROOT"/Sources/Mac/*.swift "$SRC/GeminiAutoContinueApp.swift" -o "$TMP_ARM" \
  -framework SwiftUI -framework AppKit -framework ApplicationServices -framework Combine

swiftc -O -swift-version 5 -parse-as-library -target x86_64-apple-macos13.0 \
  "$ROOT"/Sources/Mac/*.swift "$SRC/GeminiAutoContinueApp.swift" -o "$TMP_X86" \
  -framework SwiftUI -framework AppKit -framework ApplicationServices -framework Combine

lipo -create "$TMP_ARM" "$TMP_X86" -output "$TMP_APP/Contents/MacOS/GeminiAutoContinue"
chmod +x "$TMP_APP/Contents/MacOS/GeminiAutoContinue"
cp "$SRC/Info.plist" "$TMP_APP/Contents/Info.plist"
if [ -f "$RES/AppIcon.icns" ]; then
  cp "$RES/AppIcon.icns" "$TMP_APP/Contents/Resources/AppIcon.icns"
fi
codesign --force --deep --sign - "$TMP_APP" >/dev/null
mv "$TMP_APP" "$APP"

echo "Built: $APP"
