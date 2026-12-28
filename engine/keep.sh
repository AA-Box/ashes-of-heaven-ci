#!/usr/bin/env bash
set -euo pipefail

# Keeps the pieces of an unfinished build between two machines, and the finished engine.
#   keep.sh pack <folder> <parcel>      everything the build has made in <folder>, or all of it
#                                       when that is not a source folder, as files of 1.9 GB
#   keep.sh unpack <parcel> <folder>
#   keep.sh send <parcel> <name>        to the private store, needs GH_TOKEN
#   keep.sh fetch <name> <parcel>
#   keep.sh has <name>
#   keep.sh forget <name>
STORE="${STORE:-AA-Box/ashes-of-heaven-engine}"
LIST=.made-by-the-build
HERE="$(cd "$(dirname "$0")" && pwd)"
PART=1900M
if [[ "$(uname)" == Darwin ]]; then
  # A Mac comes with other versions of these two.
  tar() { gtar "$@"; }
  sha256sum() { shasum -a 256 "$@"; }
fi

again() { # again <command...>: a hiccup of the network must not cost five hours of work
  local try
  for try in 1 2 3 4 5; do
    "$@" && return 0
    sleep $((try * 15))
  done
  return 1
}

case "$1" in
  pack)
    root="$2"; mkdir -p "$3"; parcel="$(cd "$3" && pwd)"
    cd "$root"
    if [[ -f .source-ready ]]; then
      "$(command -v python3 || command -v python)" "$HERE/pieces.py" list . "$LIST"
    else
      find . \( -type f -o -type l \) ! -name "$LIST*" -print > "$LIST.new"
    fi
    mv "$LIST.new" "$LIST"
    echo "$(date +%T) Found $(wc -l < "$LIST") files."
    # posix keeps the time of a file to a fraction of a second; the build compares these times.
    tar --format=posix -cf - --verbatim-files-from -T "$LIST" "$LIST" | zstd -q -T0 -3 | (cd "$parcel" && split -b "$PART" -d -a 3 - part.)
    (cd "$parcel" && sha256sum part.* > contents.txt)
    echo "$(date +%T) Packed them into $(ls "$parcel"/part.* | wc -l) parts, $(du -sm "$parcel" | cut -f1) MB."
    ;;
  unpack)
    parcel="$(cd "$2" && pwd)"; mkdir -p "$3"; cd "$3"
    (cd "$parcel" && sha256sum --quiet -c contents.txt)
    cat "$parcel"/part.* | zstd -q -d | tar -xf -
    echo "$(date +%T) Unpacked $(wc -l < "$LIST") files."
    # The first parcels went without the files that keep an old date, and Unreal's own build tools have
    # many of them. Without these notes Unreal builds the tools again.
    if [[ -d Engine/Binaries/DotNET/AutomationTool && ! -f Engine/Binaries/DotNET/AutomationTool/Microsoft.Extensions.Logging.Abstractions.dll ]]; then
      echo "The build tools are not complete and will be built again."
      rm -f Engine/Intermediate/Build/AutomationTool.dep.csv Engine/Intermediate/Build/UnrealBuildTool.dep.csv Engine/Intermediate/ScriptModules/*.json
    fi
    ;;
  send)
    parcel="$2"; name="$3"
    gh release view "$name" -R "$STORE" >/dev/null 2>&1 || again gh release create "$name" -R "$STORE" --title "$name" --notes "Made by the helper." >/dev/null
    for file in "$parcel"/part.*; do again gh release upload "$name" "$file" -R "$STORE" --clobber >/dev/null; done
    # The table of contents goes last: without it the parcel is not complete.
    again gh release upload "$name" "$parcel/contents.txt" -R "$STORE" --clobber >/dev/null
    echo "Sent $name."
    ;;
  fetch)
    name="$2"; mkdir -p "$3"
    again gh release download "$name" -R "$STORE" -D "$3" --clobber
    [[ -s "$3/contents.txt" ]] || { echo "::error::$name is not complete."; exit 1; }
    echo "Fetched $name."
    ;;
  has)
    gh release view "$2" -R "$STORE" --json assets --jq '.assets[].name' 2>/dev/null | grep -qx contents.txt
    ;;
  forget)
    gh release delete "$2" -R "$STORE" --yes --cleanup-tag >/dev/null 2>&1 || true
    ;;
  *)
    echo "unknown: $1"; exit 2
    ;;
esac
