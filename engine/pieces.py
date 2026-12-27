"""Lists what the build has made in a source folder, for keep.sh.

Usage: pieces.py <folder> <list>

New is what is newer than .source-ready. Pieces from earlier parts are older than this machine's
source, so they are kept when the old list names them. The new list replaces the old one.
"""
import os
import sys

LEAVE_OUT = {".git", "Engine/Saved", "LocalBuilds"}


def files(root):
    folders = [""]
    while folders:
        folder = folders.pop()
        with os.scandir(os.path.join(root, folder)) as entries:
            for entry in entries:
                name = f"{folder}/{entry.name}" if folder else entry.name
                if entry.is_dir(follow_symlinks=False):
                    if name not in LEAVE_OUT:
                        folders.append(name)
                else:
                    yield name, entry


def main(root, list_name):
    path = os.path.join(root, list_name)
    kept = set()
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="surrogateescape") as old:
            kept = set(old.read().splitlines())
    ready = os.stat(os.path.join(root, ".source-ready")).st_mtime_ns
    names = []
    for name, entry in files(root):
        base = name.rsplit("/", 1)[-1]
        if base == ".source-ready" or base.startswith(list_name):
            continue
        if f"./{name}" in kept or entry.stat(follow_symlinks=False).st_mtime_ns > ready:
            names.append(f"./{name}\n")
    with open(path + ".new", "w", encoding="utf-8", errors="surrogateescape", newline="\n") as new:
        new.writelines(sorted(names))


if __name__ == "__main__":
    main(*sys.argv[1:3])
