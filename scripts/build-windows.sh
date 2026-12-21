#!/bin/bash
# Build the Windows executables (CLI + GUI) with the .NET Framework C# compiler.
# Run from WSL on Windows (or Git Bash / MSYS with csc.exe available).
# Output: build/windows/GeminiAutoContinue.exe, build/windows/gemini-auto-continue.exe
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Sources/Windows"
RES="$ROOT/Resources"
OUT="$ROOT/build/windows"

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
  echo "找不到 .NET Framework 编译器 csc.exe（通常位于 C:\\Windows\\Microsoft.NET\\Framework64\\v4.0.30319\\csc.exe）" >&2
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
COMMON=(-nologo -optimize+ -codepage:65001 -platform:anycpu)

mkdir -p "$OUT"
WIN_OUT="$(to_win "$OUT")"
WIN_SRC="$(to_win "$SRC")"
WIN_RES="$(to_win "$RES")"

echo "Compiling CLI..."
"$CSC" "${COMMON[@]}" -target:exe \
  "-out:${WIN_OUT}\\gemini-auto-continue.exe" \
  "${REFS[@]}" \
  "${WIN_SRC}\\Core.cs" "${WIN_SRC}\\Cli.cs"

echo "Compiling GUI..."
"$CSC" "${COMMON[@]}" -target:winexe \
  "-out:${WIN_OUT}\\GeminiAutoContinue.exe" \
  "-win32icon:${WIN_RES}\\AppIcon.ico" \
  "${REFS[@]}" \
  "${WIN_SRC}\\Core.cs" "${WIN_SRC}\\Gui.cs"

chmod +x "$OUT/gemini-auto-continue.exe" "$OUT/GeminiAutoContinue.exe"

if command -v zip >/dev/null 2>&1; then
  rm -f "$OUT/GeminiAutoContinue-Windows.zip"
  (cd "$OUT" && zip -q -j GeminiAutoContinue-Windows.zip GeminiAutoContinue.exe gemini-auto-continue.exe)
  cp "$ROOT/README.md" "$OUT/README.md"
  (cd "$OUT" && zip -q GeminiAutoContinue-Windows.zip README.md && rm -f README.md)
elif command -v python3 >/dev/null 2>&1; then
  rm -f "$OUT/GeminiAutoContinue-Windows.zip"
  python3 - "$OUT" "$ROOT/README.md" <<'PY'
import os, sys, zipfile
out, readme = sys.argv[1], sys.argv[2]
zpath = os.path.join(out, "GeminiAutoContinue-Windows.zip")
with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as z:
    for name in ("GeminiAutoContinue.exe", "gemini-auto-continue.exe"):
        z.write(os.path.join(out, name), name)
    z.write(readme, "README.md")
PY
fi

echo "Built:"
ls -la "$OUT"
