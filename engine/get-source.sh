#!/usr/bin/env bash
set -euo pipefail

# Usage: get-source.sh <tag> <folder>. Needs ENGINE_TOKEN. The output of git and of Epic's
# downloader stays out of the public log, except when something fails.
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
echo "Source: $(sed -n 's/.*"\(M[a-z]*Version\|PatchVersion\)": \([0-9]*\).*/\2/p' Engine/Build/Build.version | paste -sd.)"

# Not for Windows, or not needed to build a game.
skip=(Android IOS TVOS Mac Linux LinuxArm64 Linux64 HoloLens Lumin Samples Templates FeaturePacks Documentation)
Engine/Binaries/DotNET/GitDependencies/win-x64/GitDependencies.exe --force --threads=16 "${skip[@]/#/--exclude=}" >"$LOG" 2>&1
echo "Fetched what the source depends on."
# Everything newer than this file is made by the build.
sleep 2
touch .source-ready
