#!/usr/bin/env bash
set -euo pipefail

# Usage: get-source.sh <tag> <folder>. Needs ENGINE_TOKEN. The output of git and of Epic's
# downloader stays out of the public log, except for its last lines when something fails.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TAG="$1"
ROOT="$2"
[[ "$TAG" =~ ^5\.[0-9]+\.[0-9]+-release$ ]] || { echo "::error::'$TAG' is not a version like 5.8.4-release."; exit 2; }

git config --global core.longpaths true
git config --global core.autocrlf false
LOG="$(mktemp)"
trap 'tail -5 "$LOG"' ERR
# The token goes in through the environment, so it is in no command line and in no file.
git -c credential.helper= -c 'credential.helper=!f() { echo username=token; echo "password=$ENGINE_TOKEN"; }; f' \
  clone --quiet --depth 1 --branch "$TAG" https://github.com/AA-Box/UnrealEngine.git "$ROOT" >"$LOG" 2>&1
cd "$ROOT"
echo "Source: $(sed -n -E 's/.*"(M[a-z]*Version|PatchVersion)": ([0-9]*).*/\2/p' Engine/Build/Build.version | paste -sd. -)"

if [[ "$(uname)" == Darwin ]]; then
  python3 "$HERE/dependencies.py" "$ROOT"
  # One kind of processor for each: the tools run on this machine, the game on the Macs of today.
  # And no debug data.
  recipe=Engine/Build/InstalledEngineBuild.xml
  sed -i '' -e 's/Name="MacArchitectureArg" Value="[^"]*"/Name="MacArchitectureArg" Value="-architecture=x64"/' -e 's/-EnableDSYM/-nodebuginfo/' \
    -e '/Target="UnrealGame" Platform="Mac"/s/Arguments="-precompile/Arguments="-architecture=arm64 -precompile/' "$recipe"
  [[ "$(grep -c -- '-architecture=arm64 -precompile' "$recipe")" == 2 && "$(grep -c 'Value="-architecture=x64"' "$recipe")" == 1 ]] || { echo "::error::The recipe looks different in this version."; exit 1; }
else
  python "$HERE/dependencies.py" "$(cygpath -m "$ROOT")"
fi
"$(command -v python3 || command -v python)" "$HERE/pieces.py" mark .

if [[ "$(uname)" == Darwin ]]; then
  # A bug that crashes every tool on the virtual Macs of GitHub: where the name of the graphics card is
  # a string, Unreal releases it although it does not own it.
  file=Engine/Source/Runtime/Core/Private/Mac/MacPlatformMisc.cpp
  [[ "$(grep -c 'CFRelease(Model);' "$file")" == 1 ]] || { echo "::error::$file looks different in this version."; exit 1; }
  sed -i '' '/CFRelease(Model);/d' "$file"
  # Newer than what was made without the change, and the same in every part, so that it is compiled once.
  TZ=UTC touch -t 202612290500 "$file"
fi
