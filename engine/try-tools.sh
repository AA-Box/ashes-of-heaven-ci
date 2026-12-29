#!/usr/bin/env bash
set -uo pipefail

# Starts the tools of a Mac engine that are needed to pack a game, and notes where one that crashes
# was at that moment. Usage: try-tools.sh <engine or its source folder> <output folder>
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
  # What a tool does that takes long, for the case that it stands still.
  ( for i in 1 2 3; do sleep $((seconds / 4)); sudo sample "$(basename "$1")" 3 -file "$OUT/$name.sample$i.txt"; done ) >/dev/null 2>&1 & local watch=$!
  limited "$seconds" "$@" > "$OUT/$name.txt" 2>&1; code=$?
  kill "$watch" >/dev/null 2>&1
  if (( code <= good && (code <= 128 || code >= 192) )); then echo "$name: works ($code)"; return; fi
  echo "$name: failed ($code)"; bad=1
  # Killed by a signal, and not because its time was over: once more, inside of the debugger.
  (( code > 128 && code != 137 )) || return
  limited 300 sudo lldb -b -o run -k "bt all" -k "register read" -k "disassemble --pc" -k "image list" -k quit -- "$@" > "$OUT/$name.lldb.txt" 2>&1
}

echo "\"$ROOT/Engine/Build/Build.version\" \"../../../Engine/Build/Build.version\"" > "$OUT/contents.txt"
try UnrealPak 0 120 "$BIN/UnrealPak" "$OUT/pack.pak" "-create=$OUT/contents.txt"
try UnrealPak-list 0 120 "$BIN/UnrealPak" "$OUT/pack.pak" -list
try ShaderCompileWorker 255 60 "$BIN/ShaderCompileWorker"
# It knows no such command and says so, but only after it has started completely. Without the last
# switch it asks with a window whether to run on such a weak Mac, and nobody answers.
try UnrealEditor-Cmd 1 480 "$BIN/UnrealEditor-Cmd" "$ROOT/Templates/TP_Blank/TP_Blank.uproject" -run=ThereIsNoSuchThing -unattended -nullrhi -nosplash -stdout -FullStdOutLogOutput -skipminspeccheck

sleep 20 # crash reports are written a little later
cp "$REPORTS"/*.ips "$OUT/" 2>/dev/null
sudo cp /Library/Logs/DiagnosticReports/*.ips "$OUT/" 2>/dev/null; sudo chown -R "$(id -u)" "$OUT"
cp -R "$HOME/Library/Logs/Unreal Engine" "$OUT/editor-logs" 2>/dev/null
cp -R "$ROOT/Templates/TP_Blank/Saved/Logs" "$OUT/project-logs" 2>/dev/null
ioreg -l -w0 -r -c IOPCIDevice | grep -E '"(model|class-code|MetalPluginName|vendor-id|device-id)"' > "$OUT/graphics-card.txt"
exit "$bad"
