#!/bin/bash
# Build and run the Windows UI Automation self-test (fixture WinForms windows).
# Run from WSL on Windows (or Git Bash / MSYS with csc.exe available).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Sources/Windows"
OUT="$ROOT/build/windows/test"

find_csc() {
  if [ -n "${CSC:-}" ] && [ -f "$CSC" ]; then echo "$CSC"; return; fi
  for c in \
    "/mnt/c/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe" \
    "/c/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe" \
    "C:/Windows/Microsoft.NET/Framework64/v4.0.30319/csc.exe"; do
    if [ -f "$c" ]; then echo "$c"; return; fi
  done
  command -v csc.exe || command -v csc || true
}

CSC="$(find_csc)"
if [ -z "$CSC" ]; then
  echo "找不到 .NET Framework 编译器 csc.exe" >&2
  exit 1
fi

to_win() {
  if command -v wslpath >/dev/null 2>&1; then
    wslpath -w "$1"
  elif command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  else
    echo "$1"
  fi
}

FX_WIN='C:\Windows\Microsoft.NET\Framework64\v4.0.30319'
REFS=(
  "-r:${FX_WIN}\\System.Windows.Forms.dll"
  "-r:${FX_WIN}\\System.Drawing.dll"
  "-r:${FX_WIN}\\System.Core.dll"
  "-r:${FX_WIN}\\WPF\\UIAutomationClient.dll"
  "-r:${FX_WIN}\\WPF\\UIAutomationTypes.dll"
  "-r:${FX_WIN}\\WPF\\WindowsBase.dll"
)

mkdir -p "$OUT"
WIN_OUT="$(to_win "$OUT")"
WIN_SRC="$(to_win "$SRC")"

echo "Compiling self-test..."
"$CSC" -nologo -optimize+ -codepage:65001 -platform:anycpu -target:exe \
  "-out:${WIN_OUT}\\GeminiSelfTest.exe" \
  "${REFS[@]}" \
  "${WIN_SRC}\\Core.cs" "${WIN_SRC}\\SelfTest.cs"

chmod +x "$OUT/GeminiSelfTest.exe"
echo "Running self-test..."
"$OUT/GeminiSelfTest.exe"
