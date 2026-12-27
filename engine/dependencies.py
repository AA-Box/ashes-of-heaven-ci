"""Fetches what Epic's source depends on, without the largest ready-made libraries for other systems.

Usage: dependencies.py <folder of the source>

Only folders named after another system, below a ThirdParty folder and larger than 200 MB are left
out. Smaller ones stay: some of the tools for one system use files from the folders of another.
"""
import collections
import html
import os
import re
import subprocess
import sys

MAC = sys.platform == "darwin"
OTHER_SYSTEMS = {"android", "ios", "tvos", "visionos", "linux", "linuxarm64", "linux64"}
OTHER_SYSTEMS |= {"windows", "win64", "winarm64"} if MAC else {"mac"}
LARGE = 200 << 20


def read_list(path):
    size, files = {}, []
    with open(path, encoding="utf-8-sig") as lines:
        for line in lines:
            value = {key: html.unescape(text) for key, text in re.findall(r'(\w+)="([^"]*)"', line)}
            if "<File " in line:
                files.append((value["Name"], value["Hash"]))
            elif "<Blob " in line:
                size[value["Hash"]] = int(value["Size"])
    return [(name, size[blob]) for name, blob in files]


def folder_for_another_system(name):
    parts = name.split("/")[:-1]
    if "ThirdParty" in parts:
        for i in range(parts.index("ThirdParty") + 1, len(parts)):
            if parts[i].lower() in OTHER_SYSTEMS:
                return "/".join(parts[: i + 1])
    return None


def main(root):
    files = read_list(os.path.join(root, "Engine", "Build", "Commit.gitdeps.xml"))
    total = collections.Counter()
    for name, size in files:
        total[folder_for_another_system(name)] += size
    skipped = {folder for folder, size in total.items() if folder and size >= LARGE}

    program = os.path.join(root, "Engine", "Binaries", "DotNET", "GitDependencies",
                           *(("osx-x64", "GitDependencies") if MAC else ("win-x64", "GitDependencies.exe")))
    done = subprocess.run(
        [program, "--force", "--threads=16", "--no-cache", *(f"--exclude=/{folder}" for folder in sorted(skipped))],
        cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if done.returncode:
        print("\n".join(done.stdout.splitlines()[-5:]))
        return done.returncode

    prefix = "\\\\?\\" if os.name == "nt" else ""
    wrong = kept = count = 0
    for name, size in files:
        if folder_for_another_system(name) in skipped:
            continue
        count, kept = count + 1, kept + size
        try:
            wrong += os.path.getsize(prefix + os.path.join(os.path.abspath(root), *name.split("/"))) != size
        except OSError:
            wrong += 1
    left_out = sum(total[folder] for folder in skipped)
    print(f"Dependencies: {count} files, {kept / (1 << 30):.0f} GB. Left out for other systems: {left_out / (1 << 30):.0f} GB.")
    if wrong:
        print(f"::error::{wrong} of them are missing or have the wrong size.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
