"""Tells what the build has made in a source folder, for keep.sh.

Usage: pieces.py mark <folder>          gives every file of the source an old date and notes it,
                                        before the build
       pieces.py list <folder> <list>   lists every file that is new or has changed since then

The date of a file alone does not tell: the build copies some files with the date they had.

Unreal does a step again when a source file is newer than what the step has made. Each part fetches
the source anew, so without an old date all of it would look newer than the work of the parts before.
On Windows it was enough that the shared headers looked newer: everything that uses them was redone.
"""
import os
import sys

NOTES = ".source-ready"
OLD = 1767225600 * 10**9  # 1 January 2026, in nanoseconds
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
                    info = entry.stat(follow_symlinks=False)
                    yield name, f"{info.st_mtime_ns} {info.st_size}"


def opened(path, mode):
    return open(path, mode, encoding="utf-8", errors="surrogateescape", newline="\n")


def mark(root):
    for name, _ in files(root):
        path = os.path.join(root, name)
        if not os.path.islink(path):
            os.chmod(path, os.stat(path).st_mode | 0o200)  # Windows refuses to date a read-only file
            os.utime(path, ns=(OLD, OLD))
    notes = [f"{state} {name}\n" for name, state in files(root) if name != NOTES]
    with opened(os.path.join(root, NOTES), "w") as file:
        file.writelines(notes)
    print(f"Noted {len(notes)} files of the source.")


def list_new(root, list_name):
    source = {}
    with opened(os.path.join(root, NOTES), "r") as file:
        for line in file:
            date, size, name = line.rstrip("\n").split(" ", 2)
            source[name] = f"{date} {size}"
    names = [f"./{name}\n" for name, state in files(root)
             if name != NOTES and not name.startswith(list_name) and source.get(name) != state]
    with opened(os.path.join(root, list_name + ".new"), "w") as file:
        file.writelines(sorted(names))


if __name__ == "__main__":
    {"mark": mark, "list": list_new}[sys.argv[1]](*sys.argv[2:])
