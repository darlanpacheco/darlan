import os
import sys


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "."
    if not os.path.isdir(root):
        print("not a folder: " + root)
        return 1
    counts = {}
    total = 0
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d != ".git"]
        for name in files:
            ext = os.path.splitext(name)[1]
            if ext == "":
                ext = "(no extension)"
            counts[ext] = counts.get(ext, 0) + 1
            total = total + 1
    for ext, count in sorted(counts.items(), key=lambda item: (-item[1], item[0])):
        print("%7d  %s" % (count, ext))
    print("%7d  total" % total)
    return 0


sys.exit(main())
