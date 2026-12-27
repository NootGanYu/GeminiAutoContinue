#!/bin/bash
# Build the CLI binary (universal: arm64 + x86_64) into build/gemini-auto-continue
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$BUILD"

swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  "$ROOT"/Sources/Mac/*.swift "$ROOT/Sources/main.swift" -o "$TMP_DIR/cli-arm64" \
  -framework AppKit -framework ApplicationServices

swiftc -O -swift-version 5 -target x86_64-apple-macos13.0 \
  "$ROOT"/Sources/Mac/*.swift "$ROOT/Sources/main.swift" -o "$TMP_DIR/cli-x86_64" \
  -framework AppKit -framework ApplicationServices

lipo -create "$TMP_DIR/cli-arm64" "$TMP_DIR/cli-x86_64" -output "$BUILD/gemini-auto-continue"
chmod +x "$BUILD/gemini-auto-continue"
echo "Built: $BUILD/gemini-auto-continue"
