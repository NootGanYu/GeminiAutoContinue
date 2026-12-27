#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

swiftc -swift-version 5 -parse-as-library \
  "$ROOT"/Sources/Mac/*.swift "$ROOT/Tests/SessionTests.swift" \
  -o "$TMP_DIR/session-tests" -framework AppKit -framework ApplicationServices
"$TMP_DIR/session-tests"
