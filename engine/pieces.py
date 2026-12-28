"""Finds, packs and unpacks what the build has made in a source folder, for keep.sh.

Usage: pieces.py mark <folder>          gives every file of the source an old date and notes it,
                                        before the build
       pieces.py list <folder> <list>   lists every file that is new or has changed since then
       pieces.py pack <folder> <list> <parcel> <bytes>   packs the listed files into parts of that size
       pieces.py unpack <parcel> <folder>

The date of a file alone does not tell: the build copies some files with the date they had.

Unreal does a step again when a source file is newer than what the step has made. Each part fetches
the source anew, so without an old date all of it would look newer than the work of the parts before.
On Windows it was enough that the shared headers looked newer: everything that uses them was redone.

tar and split did the packing before. On Windows those run on an emulation of Unix that moved no more
than 30 MB in a second, and a part has less than an hour to put its pieces away.
"""
import contextlib
import hashlib
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import threading

NOTES = ".source-ready"
OLD = 1767225600 * 10**9  # 1 January 2026, in nanoseconds
BLOCK = 4 * 1024 * 1024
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


def in_background(work, *arguments):
    """Runs work in a thread. The function it returns waits for the end and passes an error on."""
    errors = []

    def run():
        try:
            work(*arguments)
        except BaseException as error:  # pylint: disable=broad-except
            errors.append(error)

    thread = threading.Thread(target=run)
    thread.start()

    def wait():
        thread.join()
        if errors:
            raise errors[0]
    return wait


@contextlib.contextmanager
def zstd(work, *options):
    """zstd, and a thread with work at its other end. An error ends all of it instead of waiting forever."""
    process = subprocess.Popen([shutil.which("zstd"), "-q", "-c", *options], bufsize=BLOCK,
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    wait = in_background(work, process)
    try:
        yield process
    except BaseException:
        process.kill()
        wait()
        raise
    wait()
    if process.wait():
        sys.exit("zstd failed.")


class Pipe:
    """What tarfile needs to write into a pipe. Its own way copies a whole buffer for every small file."""
    def __init__(self, stream):
        self.stream, self.place = stream, 0

    def write(self, data):
        self.stream.write(data)
        self.place += len(data)

    def tell(self):
        return self.place


def write_parts(stream, parcel, size):
    contents = []
    block = stream.read(BLOCK)
    while block:
        name, room, digest = f"part.{len(contents):03}", size, hashlib.sha256()
        with open(os.path.join(parcel, name), "wb") as file:
            while block and room:
                now, block = block[:room], block[room:]
                file.write(now)
                digest.update(now)
                room -= len(now)
                block = block or stream.read(BLOCK)
        contents.append(f"{digest.hexdigest()}  {name}\n")
    with opened(os.path.join(parcel, "contents.txt"), "w") as file:
        file.writelines(contents)


def pack(root, list_name, parcel, size):
    with opened(os.path.join(root, list_name), "r") as file:
        names = [line.rstrip("\n") for line in file] + [list_name]
    with zstd(lambda process: write_parts(process.stdout, parcel, int(size)), "-T0", "-3") as process:
        tar = tarfile.open(fileobj=Pipe(process.stdin), mode="w", format=tarfile.PAX_FORMAT, copybufsize=BLOCK)
        for name in names:
            path = os.path.join(root, name)
            info, state = tarfile.TarInfo(name), os.lstat(path)
            info.mode = stat.S_IMODE(state.st_mode)
            info.mtime = state.st_mtime_ns // 10**9
            # To the last digit: the build compares these times.
            info.pax_headers = {"mtime": f"{state.st_mtime_ns // 10**9}.{state.st_mtime_ns % 10**9:09}"}
            if stat.S_ISLNK(state.st_mode):
                info.type, info.linkname = tarfile.SYMTYPE, os.readlink(path)
                tar.addfile(info)
            else:
                info.size = state.st_size
                with open(path, "rb") as file:
                    tar.addfile(info, file)
        tar.close()
        process.stdin.close()


def check(parcel):
    """Returns the parts. What is damaged must not get into the source."""
    paths = []
    with opened(os.path.join(parcel, "contents.txt"), "r") as contents:
        for line in contents:
            expected, name = line.split()
            path, digest = os.path.join(parcel, name.lstrip("*")), hashlib.sha256()
            with open(path, "rb") as file:
                while block := file.read(BLOCK):
                    digest.update(block)
            if digest.hexdigest() != expected:
                sys.exit(f"{name} is damaged.")
            paths.append(path)
    return paths


def read_parts(paths, stream):
    with stream:
        for path in paths:
            with open(path, "rb") as file:
                shutil.copyfileobj(file, stream, BLOCK)


def unpack(parcel, root):
    paths, folders = check(parcel), set()
    with zstd(lambda process: read_parts(paths, process.stdin), "-d") as process:
        tar = tarfile.open(fileobj=process.stdout, mode="r|", bufsize=128 * 1024)
        for info in tar:
            path = os.path.join(root, os.path.normpath(info.name))
            folder = os.path.dirname(path)
            if folder not in folders:
                os.makedirs(folder, exist_ok=True)
                folders.add(folder)
            if os.path.lexists(path):
                if not os.path.islink(path):
                    os.chmod(path, 0o600)  # Windows does not delete a read-only file
                os.remove(path)
            seconds, _, rest = info.pax_headers.get("mtime", str(int(info.mtime))).partition(".")
            time = int(seconds) * 10**9 + int(rest.ljust(9, "0")[:9])
            if info.issym():
                os.symlink(info.linkname, path)
                if os.utime in os.supports_follow_symlinks:
                    os.utime(path, ns=(time, time), follow_symlinks=False)
            elif info.isreg():
                with open(path, "wb") as file:
                    shutil.copyfileobj(tar.extractfile(info), file, BLOCK)
                if os.name != "nt":
                    os.chmod(path, info.mode)
                os.utime(path, ns=(time, time))
            else:
                sys.exit("The parcel holds something that is neither a file nor a link.")
        while process.stdout.read(BLOCK):
            pass


if __name__ == "__main__":
    {"mark": mark, "list": list_new, "pack": pack, "unpack": unpack}[sys.argv[1]](*sys.argv[2:])
