#!/usr/bin/env python3
import argparse
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend")
HEADERS = (".h", ".hpp", ".hh", ".hxx", ".inc", ".inl", ".tcc", ".def", ".ipp", ".hpp11")
SOURCES = (".c", ".cc", ".cpp", ".S", ".s")
CORE_CODE = SOURCES + (".zig", ".zon")
SHADER_CODE = (".vert", ".frag", ".comp", ".glsl", ".h")


def core_dirs(core):
    return {
        "core": os.path.join(ROOT, "src", "cores", core),
        "include": os.path.join(ROOT, "src", "include", core),
        "libs": os.path.join(ROOT, "src", "libs", core),
    }


def walk(path):
    for folder, dirs, files in os.walk(path):
        dirs.sort()
        for name in sorted(files):
            yield os.path.join(folder, name)


def rel(path):
    return os.path.relpath(path, ROOT)


def read_sources(core):
    path = os.path.join(core_dirs(core)["core"], "sources.zon")
    if not os.path.exists(path):
        raise ValueError("%s has no sources.zon" % rel(os.path.dirname(path)))
    text = open(path).read()
    groups = re.findall(r"\.flags = \.\{(.*?)\},\n\s+\.files = \.\{(.*?)\n\s+\},", text, re.S)
    jobs = []
    for flag_text, file_text in groups:
        flags = [x.replace('\\"', '"').replace("\\\\", "\\") for x in re.findall(r'"((?:[^"\\]|\\.)*)"', flag_text)]
        for name in re.findall(r'"([^"]+)"', file_text):
            jobs.append((name, flags))
    return jobs


def is_non_code(core, path):
    dirs = core_dirs(core)
    name = os.path.basename(path)
    if path.startswith(dirs["core"] + os.sep):
        inside = os.path.relpath(path, dirs["core"])
        if inside.startswith("shaders" + os.sep):
            return not name.endswith(SHADER_CODE)
        if name == "link.txt":
            return False
        return not name.endswith(CORE_CODE)
    return not name.endswith(HEADERS + SOURCES)


def list_non_code(core):
    result = []
    for key, base in core_dirs(core).items():
        if os.path.isdir(base):
            for path in walk(base):
                if is_non_code(core, path):
                    result.append(path)
        if key == "core" and os.path.isdir(base):
            for path in walk(base):
                if path.endswith(HEADERS) and os.sep + "shaders" + os.sep not in path:
                    result.append(path)
    return sorted(set(result))


def closure(job):
    name, flags = job
    cxx = name.endswith((".cc", ".cpp"))
    command = ["zig", "c++" if cxx else "cc", "-E", "-M", "-o", "/dev/null"] + [x for x in flags if not x.startswith(("-O", "-march"))] + [name]
    run = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    if run.returncode != 0:
        return name, None, run.stderr
    headers = set()
    for token in run.stdout.replace("\\\n", " ").split()[1:]:
        headers.add(os.path.realpath(os.path.join(ROOT, token)))
    return name, headers, ""


def list_unused(core, workers):
    jobs = read_sources(core)
    used = set()
    failures = []
    with ThreadPoolExecutor(workers) as pool:
        for name, headers, error in pool.map(closure, jobs):
            if headers is None:
                failures.append((name, error))
            else:
                used |= headers
    compiled = set(os.path.realpath(os.path.join(ROOT, name)) for name, _ in jobs)
    unused = []
    dirs = core_dirs(core)
    for key in ("include", "libs"):
        base = dirs[key]
        if not os.path.isdir(base):
            continue
        for path in walk(base):
            real = os.path.realpath(path)
            if path.endswith(HEADERS) and real not in used:
                unused.append(path)
            if path.endswith(SOURCES) and real not in compiled and real not in used:
                unused.append(path)
    return sorted(unused), failures, len(jobs)


def library_of(core, path):
    dirs = core_dirs(core)
    for key in ("include", "libs"):
        base = dirs[key]
        if path.startswith(base + os.sep):
            return os.path.relpath(path, base).split(os.sep)[0]
    return None


def list_shared(core):
    dirs = core_dirs(core)
    names = {}
    for key in ("include", "libs"):
        base = dirs[key]
        if os.path.isdir(base):
            for entry in sorted(os.listdir(base)):
                if os.path.isdir(os.path.join(base, entry)):
                    names.setdefault(entry, []).append(rel(os.path.join(base, entry)))
    others = {}
    for kind in ("include", "libs"):
        base = os.path.join(ROOT, "src", kind)
        for entry in sorted(os.listdir(base)):
            if os.path.isdir(os.path.join(base, entry)) and entry != core and not os.path.exists(os.path.join(ROOT, "src", "cores", entry)):
                others.setdefault(entry.lower(), []).append(rel(os.path.join(base, entry)))
            if os.path.isdir(os.path.join(base, entry)) and os.path.exists(os.path.join(ROOT, "src", "cores", entry)) and entry != core:
                for lib in sorted(os.listdir(os.path.join(base, entry))):
                    if os.path.isdir(os.path.join(base, entry, lib)):
                        others.setdefault(lib.lower(), []).append(rel(os.path.join(base, entry, lib)))
    cores = os.path.join(ROOT, "src", "cores")
    for other in sorted(os.listdir(cores)):
        third = os.path.join(cores, other, "third_party")
        if other != core and os.path.isdir(third):
            for lib in sorted(os.listdir(third)):
                others.setdefault(lib.lower(), []).append(rel(os.path.join(third, lib)))
    result = []
    for name, here in sorted(names.items()):
        if name in ("src", "generated", "cpu", "build"):
            continue
        elsewhere = others.get(name.lower(), [])
        if elsewhere:
            result.append((name, here, elsewhere))
    return result


def size_of(paths):
    return sum(os.path.getsize(p) for p in paths if os.path.exists(p))


def prune(core):
    dirs = core_dirs(core)
    for key in ("include", "libs", "core"):
        base = dirs[key]
        for folder, subdirs, files in os.walk(base, topdown=False):
            if folder != base and not os.listdir(folder):
                os.rmdir(folder)


def main(argv):
    parser = argparse.ArgumentParser(prog="core_clean.py", description="lists and removes what a finished core does not need")
    parser.add_argument("-c", "--core", required=True, help="the core folder name, like sony-ps4")
    parser.add_argument("-l", "--list", action="store_true", help="list the files that are not code (c, cpp, zig, shaders, headers)")
    parser.add_argument("-u", "--unused", action="store_true", help="list headers and sources that no file of sources.zon uses")
    parser.add_argument("-s", "--shared", action="store_true", help="list libraries of the core that exist somewhere else (to unify)")
    parser.add_argument("-r", "--remove", action="store_true", help="delete what -l and -u list (only inside the core's own folders)")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 4, help="parallel preprocessors")
    options = parser.parse_args(argv[1:])
    if not (options.list or options.unused or options.shared or options.remove):
        options.list = options.unused = options.shared = True
    try:
        if not os.path.isdir(core_dirs(options.core)["core"]):
            raise ValueError("no core folder %s" % rel(core_dirs(options.core)["core"]))
        doomed = []
        if options.list or options.remove:
            other = list_non_code(options.core)
            counts = {}
            for path in other:
                extension = os.path.splitext(path)[1] or "(none)"
                counts.setdefault(extension, []).append(path)
            print("not code: %d files, %.1f MB" % (len(other), size_of(other) / 1e6))
            for extension, paths in sorted(counts.items(), key=lambda item: -size_of(item[1])):
                print("  %-10s %6d files %9.1f MB   e.g. %s" % (extension, len(paths), size_of(paths) / 1e6, rel(paths[0])))
            if options.list:
                for path in other:
                    print("  " + rel(path))
            doomed += [p for p in other if not p.startswith(core_dirs(options.core)["core"] + os.sep)]
        if options.unused or options.remove:
            unused, failures, count = list_unused(options.core, options.jobs)
            print("unused: %d files, %.1f MB (%d sources preprocessed, %d failures)" % (len(unused), size_of(unused) / 1e6, count, len(failures)))
            per_library = {}
            for path in unused:
                per_library.setdefault(library_of(options.core, path), []).append(path)
            for name, paths in sorted(per_library.items(), key=lambda item: -size_of(item[1])):
                print("  %-28s %6d files %9.1f MB" % (name, len(paths), size_of(paths) / 1e6))
            if options.unused:
                for path in unused:
                    print("  " + rel(path))
            for name, error in failures[:20]:
                print("  FAIL " + name + ": " + (error.strip().split("\n")[0] if error.strip() else ""))
            if failures and options.remove:
                raise ValueError("%d files do not preprocess: the list of used headers is incomplete, nothing is removed" % len(failures))
            doomed += unused
        if options.shared:
            shared = list_shared(options.core)
            print("to unify: %d libraries of the core exist elsewhere" % len(shared))
            for name, here, elsewhere in shared:
                print("  %-24s here: %s   elsewhere: %s" % (name, ", ".join(here), ", ".join(elsewhere)))
        if options.remove:
            doomed = sorted(set(doomed))
            for path in doomed:
                os.remove(path)
            prune(options.core)
            print("removed %d files" % len(doomed))
        elif doomed and (options.list or options.unused):
            print("nothing removed; add -r to delete the files listed above that are inside src/include/%s and src/libs/%s" % (options.core, options.core))
        return 0
    except (ValueError, OSError) as error:
        sys.stderr.write("error: %s\n" % error)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
