#!/usr/bin/env bash
set -uo pipefail

# Starts the tools of a Mac engine that are needed to pack a game, and notes where one that crashes
# was at that moment. Usage: try-tools.sh <engine> <output folder>
# The public log only gets whether each tool works. The rest goes to the output folder.
ROOT="$1"; mkdir -p "$2"; OUT="$(cd "$2" && pwd)"; BIN="$ROOT/Engine/Binaries/Mac"
REPORTS="$HOME/Library/Logs/DiagnosticReports"
bad=0

limited() { # limited <seconds> <command...>: a Mac has no timeout
  local seconds="$1" pid watch code; shift
  "$@" & pid=$!
  ( sleep "$seconds"; kill -9 "$pid" ) >/dev/null 2>&1 & watch=$!
  wait "$pid"; code=$?
  kill "$watch" >/dev/null 2>&1
  return "$code"
}

try() { # try <name> <highest good exit code> <seconds> <tool> <arguments...>
  local name="$1" good="$2" seconds="$3" code; shift 3
  if [[ ! -x "$1" ]]; then echo "$name: is not there"; bad=1; return; fi
  { file "$1"; ls -lT "$1"; otool -L "$1"; codesign -dv "$1"; } > "$OUT/$name.about.txt" 2>&1
  limited "$seconds" "$@" > "$OUT/$name.txt" 2>&1; code=$?
  if (( code <= good )); then echo "$name: works ($code)"; return; fi
  echo "$name: failed ($code)"; bad=1
  # Killed by a signal: once more, inside of the debugger.
  (( code > 128 )) || return
  limited 300 sudo lldb -b -o run -k "bt all" -k "register read" -k "disassemble --pc" -k "image list" -k quit -- "$@" > "$OUT/$name.lldb.txt" 2>&1
}

try UnrealPak 0 120 "$BIN/UnrealPak" "$OUT/pack.upack" "-create=$ROOT/Templates/TP_HandheldARBP/contents.txt"
try UnrealPak-list 0 120 "$BIN/UnrealPak" "$OUT/pack.upack" -list
try ShaderCompileWorker 9 60 "$BIN/ShaderCompileWorker"
# It knows no such command and says so, but only after it has started completely.
try UnrealEditor-Cmd 1 900 "$BIN/UnrealEditor-Cmd" "$ROOT/Templates/TP_Blank/TP_Blank.uproject" -run=ThereIsNoSuchThing -unattended -nullrhi -nosplash -stdout

sleep 20 # crash reports are written a little later
cp "$REPORTS"/*.ips "$OUT/" 2>/dev/null
sudo cp /Library/Logs/DiagnosticReports/*.ips "$OUT/" 2>/dev/null; sudo chown -R "$(id -u)" "$OUT"
cp -R "$ROOT/Templates/TP_Blank/Saved/Logs" "$OUT/editor-logs" 2>/dev/null
exit "$bad"
