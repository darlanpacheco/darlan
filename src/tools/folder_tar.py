#!/usr/bin/env python3
import argparse
import os
import stat
import sys
import tarfile


def entries(root):
    result = []
    for folder, dirs, files in os.walk(root):
        dirs.sort()
        relative = os.path.relpath(folder, root)
        if relative != ".":
            result.append((folder, relative.replace(os.sep, "/"), True))
        for name in sorted(files):
            path = os.path.join(folder, name)
            if os.path.islink(path) or not os.path.isfile(path):
                raise ValueError("not a regular file: %s" % path)
            result.append((path, os.path.relpath(path, root).replace(os.sep, "/"), False))
    return result


def pack(root, output, log):
    items = entries(root)
    temp = output + ".tmp"
    if os.path.exists(output):
        raise ValueError("%s already exists" % output)
    try:
        with tarfile.open(temp, "w", format=tarfile.PAX_FORMAT) as archive:
            for path, name, is_dir in items:
                info = tarfile.TarInfo(name)
                info.mtime = 0
                info.uid = 0
                info.gid = 0
                info.uname = ""
                info.gname = ""
                if is_dir:
                    info.type = tarfile.DIRTYPE
                    info.mode = 0o555
                    archive.addfile(info)
                else:
                    info.size = os.path.getsize(path)
                    info.mode = 0o555 if os.stat(path).st_mode & stat.S_IXUSR else 0o444
                    with open(path, "rb") as source:
                        archive.addfile(info, source)
                    log(name)
        os.chmod(temp, 0o444)
        os.rename(temp, output)
    except BaseException:
        if os.path.exists(temp):
            os.remove(temp)
        raise
    return len(items)


def main(argv):
    parser = argparse.ArgumentParser(prog="folder_tar.py", description="packs a folder into one read-only .tar file")
    parser.add_argument("-i", "--input", required=True, help="the folder to pack")
    parser.add_argument("-o", "--output", help="the .tar file to create (default: <folder>.tar next to the folder)")
    parser.add_argument("-l", "--list", action="store_true", help="list the files of the .tar given with -i and pack nothing")
    options = parser.parse_args(argv[1:])
    try:
        if options.list:
            with tarfile.open(options.input, "r") as archive:
                for member in archive:
                    print("%12d  %s%s" % (member.size, member.name, "/" if member.isdir() else ""))
            return 0
        root = os.path.abspath(options.input)
        if not os.path.isdir(root):
            raise ValueError("%s is not a folder" % options.input)
        output = options.output if options.output else root.rstrip(os.sep) + ".tar"
        count = [0]

        def log(name):
            count[0] = count[0] + 1
            sys.stderr.write("\r%d files  %s\x1b[K" % (count[0], name))

        total = pack(root, output, log)
        sys.stderr.write("\r%d entries packed into %s\x1b[K\n" % (total, output))
        return 0
    except (ValueError, OSError, tarfile.TarError) as error:
        sys.stderr.write("error: %s\n" % error)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
