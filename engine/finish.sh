#!/usr/bin/env bash
set -euo pipefail

# Puts the finished engine into the private store. The source with the pieces of the build stays until
# that has worked, so that a mistake here costs minutes and not the whole part. Only when the drive has
# too little room for the parcel does the source go first.
#   finish.sh <source> <engine> <parcel> <name>       needs GH_TOKEN
HERE="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$1" ENGINE="$2" PARCEL="$3" NAME="$4"
SPARE="${SPARE:-3}" # GB that have to stay free

free() { df -Pk "$1" | awk 'NR == 2 { print int($4 / 1048576) }'; }

# Unreal leaves helpers running that sit in its folder, and Windows deletes no folder that is in use.
# What cannot be deleted is no reason to lose the engine.
clear_source() {
  if [[ "$(uname)" == MINGW* ]]; then
    pwsh -NoProfile -Command "Get-Process | Where-Object { \$_.Path -and \$_.Path.StartsWith('$(cygpath -w "$SOURCE")\\', 'OrdinalIgnoreCase') } | Stop-Process -Force -ErrorAction SilentlyContinue" || true
    sleep 2
  fi
  rm -rf "$SOURCE" 2>/dev/null || echo "Some files of the source are still in use and stay."
}

[[ -d "$ENGINE/Engine" ]] || { echo "::error::There is no engine in $ENGINE."; exit 1; }
# Only for looking into a crash of the engine itself, and half of its size.
find "$ENGINE" -name '*.pdb' -delete || true
rm -rf "$PARCEL"
mkdir -p "$PARCEL"
size=$(($(du -sm "$ENGINE" | cut -f1) / 1024))
echo "The engine has $size GB, and there are $(free "$PARCEL") GB free."
if (( $(free "$PARCEL") < size + SPARE )); then
  clear_source
  echo "Without the source there are $(free "$PARCEL") GB free."
fi
bash "$HERE/keep.sh" pack "$ENGINE" "$PARCEL"
bash "$HERE/keep.sh" send "$PARCEL" "$NAME"
bash "$HERE/keep.sh" has "$NAME" || { echo "::error::$NAME did not arrive."; exit 1; }
