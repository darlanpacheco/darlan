#!/usr/bin/env python3
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import core_clean

ROOT = core_clean.ROOT
GIT_SKIP = (".git", "__pycache__")
CATEGORIES = (
    ("c/c++", (".c", ".cc", ".cpp", ".cxx", ".S")),
    ("headers", (".h", ".hpp", ".hh", ".hxx", ".inc", ".inl", ".tcc", ".def")),
    ("zig", (".zig", ".zon")),
    ("shaders", (".vert", ".frag", ".comp", ".glsl", ".geom", ".tesc", ".tese", ".spv", ".slang", ".hlsl")),
)
COUNT_LINES = ("c/c++", "headers", "zig", "shaders")
INCLUDE_DEPTH = 2
CORE_DEPTH = 3
ROOT_FILES = ("core.zig", "sources.zon")
ROOT_FOLDERS = ("cpu", "platforms")
SHADER_EXTENSIONS = CATEGORIES[3][1]


def category_of(path):
    name = os.path.basename(path)
    extension = os.path.splitext(name)[1]
    for label, extensions in CATEGORIES:
        if extension in extensions:
            return label
    if os.sep + "shaders" + os.sep in path and extension in (".txt", ".h"):
        return "shaders"
    return "other"


def count_lines(path):
    try:
        with open(path, "rb") as handle:
            return handle.read().count(b"\n")
    except OSError:
        return 0


def scan(base):
    files = []
    folders = []
    for folder, dirs, names in os.walk(base):
        dirs[:] = sorted(d for d in dirs if d not in GIT_SKIP)
        depth = 0 if folder == base else os.path.relpath(folder, base).count(os.sep) + 1
        folders.append((folder, depth, len(dirs), len(names)))
        for name in sorted(names):
            files.append(os.path.join(folder, name))
    return files, folders


def report(label, base, top, with_lines):
    files, folders = scan(base)
    extensions = {}
    categories = {}
    lines = {}
    for path in files:
        extension = os.path.splitext(path)[1] or "(none)"
        extensions[extension] = extensions.get(extension, 0) + 1
        category = category_of(path)
        categories[category] = categories.get(category, 0) + 1
        if with_lines and category in COUNT_LINES:
            lines[category] = lines.get(category, 0) + count_lines(path)
    depth = max((item[1] for item in folders), default=0)
    print("== %s  (%s)" % (label, os.path.relpath(base, ROOT) if base.startswith(ROOT) else base))
    print("   %d files, %d folders, %d different extensions, max depth %d" % (len(files), len(folders) - 1, len(extensions), depth))
    row = []
    for name in [c[0] for c in CATEGORIES] + ["other"]:
        if name in categories:
            text = "%s %d" % (name, categories[name])
            if name in lines:
                text += " (%s lines)" % format(lines[name], ",")
            row.append(text)
    print("   " + "   ".join(row))
    ordered = sorted(extensions.items(), key=lambda item: (-item[1], item[0]))
    print("   extensions: " + ", ".join("%s %d" % item for item in ordered[:top]) + (" ..." if len(ordered) > top else ""))
    return files, folders, categories, lines, extensions


def deepest(folders, count):
    result = sorted(folders, key=lambda item: -item[1])[:count]
    return [(os.path.relpath(f, ROOT) if f.startswith(ROOT) else f, d) for f, d, _, _ in result if d > 0]


def single_child(folders):
    return [f for f, _, subs, names in folders if subs == 1 and names == 0]


def check_include(base, problems):
    if not os.path.isdir(base):
        return
    for entry in sorted(os.listdir(base)):
        library = os.path.join(base, entry)
        if not os.path.isdir(library):
            continue
        _, folders = scan(library)
        for folder, depth, _, _ in folders:
            if depth > INCLUDE_DEPTH:
                problems.append("include depth %d > %d: %s" % (depth, INCLUDE_DEPTH, os.path.relpath(folder, ROOT)))
        for folder in single_child(folders):
            problems.append("include folder with a single folder inside: %s" % os.path.relpath(folder, ROOT))


def check_layout(base, problems):
    entries = sorted(os.listdir(base))
    ported = "sources.zon" in entries
    loose = [e for e in entries if ported and os.path.isfile(os.path.join(base, e)) and e not in ROOT_FILES]
    if loose:
        problems.append("%d files in the root of the core, only %s may be files: %s" % (len(loose), " and ".join(ROOT_FILES), ", ".join(loose[:8]) + (" ..." if len(loose) > 8 else "")))
    for name in ROOT_FILES:
        if name == "core.zig" and name not in entries:
            problems.append("no core.zig")
    files, folders = scan(base)
    has_code = any(f.endswith(CATEGORIES[0][1]) for f in files)
    if has_code and "sources.zon" not in entries:
        problems.append("C or C++ files but no sources.zon")
    for name in ROOT_FOLDERS if ported else ():
        if name == "platforms" and not has_code:
            continue
        if not os.path.isdir(os.path.join(base, name)):
            problems.append("no %s/ folder in the root of the core" % name)
    shader_files = [f for f in files if f.endswith(SHADER_EXTENSIONS)]
    if shader_files and not os.path.isdir(os.path.join(base, "shaders")):
        problems.append("%d shader files but no shaders/ folder" % len(shader_files))
    elsewhere = [f for f in shader_files if os.path.relpath(f, base).split(os.sep)[0] != "shaders"]
    if elsewhere:
        problems.append("%d shader files outside shaders/, e.g. %s" % (len(elsewhere), os.path.relpath(elsewhere[0], ROOT)))
    if not shader_files and not os.path.isdir(os.path.join(base, "shaders")):
        print("   shaders/: not needed (the core has no shader files)")
    too_deep = [item for item in folders if item[1] > CORE_DEPTH - 1]
    if too_deep:
        problems.append("%d folders deeper than core/x/x (max depth %d), deepest %d: %s" % (len(too_deep), CORE_DEPTH, max(i[1] for i in too_deep) + 1, os.path.relpath(max(too_deep, key=lambda i: i[1])[0], ROOT)))


def check_core(core, options):
    dirs = core_clean.core_dirs(core)
    if not os.path.isdir(dirs["core"]):
        raise ValueError("no core folder %s" % core_clean.rel(dirs["core"]))
    problems = []
    totals = {}
    for key, label in (("core", "core"), ("include", "include"), ("libs", "libs")):
        base = dirs[key]
        if not os.path.isdir(base):
            continue
        files, folders, categories, lines, _ = report(label, base, options.top, True)
        for name, value in lines.items():
            totals[name] = totals.get(name, 0) + value
        for path, depth in deepest(folders, options.deep):
            print("   deep %2d  %s" % (depth, path))
    print("== total lines of code: " + ", ".join("%s %s" % (k, format(v, ",")) for k, v in sorted(totals.items())))
    code = totals.get("c/c++", 0) + totals.get("headers", 0)
    if code:
        print("   c/c++ with headers: %s lines (%s)" % (format(code, ","), "above 30,000: stays C/C++" if code > 30000 else "30,000 or fewer: port to Zig"))
    other = core_clean.list_non_code(core)
    if other:
        kinds = {}
        for path in other:
            kinds[os.path.splitext(path)[1] or "(none)"] = kinds.get(os.path.splitext(path)[1] or "(none)", 0) + 1
        problems.append("%d files that are not code (core_clean.py -l): %s" % (len(other), ", ".join("%s %d" % item for item in sorted(kinds.items(), key=lambda i: -i[1])[:8])))
    headers_in_core = [p for p in core_clean.walk(dirs["core"]) if p.endswith(core_clean.HEADERS) and os.sep + "shaders" + os.sep not in p]
    if headers_in_core:
        problems.append("%d headers inside the core folder (they belong in src/include/%s)" % (len(headers_in_core), core))
    check_include(dirs["include"], problems)
    shared = core_clean.list_shared(core)
    if shared:
        problems.append("%d libraries also exist elsewhere (core_clean.py -s): %s" % (len(shared), ", ".join(item[0] for item in shared[:10])))
    check_layout(dirs["core"], problems)
    return problems


def check_path(path, options):
    if not os.path.isdir(path):
        raise ValueError("not a folder: " + path)
    base = os.path.abspath(path)
    files, folders, categories, lines, extensions = report("folder", base, options.top, True)
    for item, depth in deepest(folders, options.deep):
        print("   deep %2d  %s" % (depth, item))
    if options.all:
        for extension, count in sorted(extensions.items(), key=lambda item: (-item[1], item[0])):
            print("%7d  %s" % (count, extension))
    code = lines.get("c/c++", 0) + lines.get("headers", 0)
    if code:
        print("   c/c++ with headers: %s lines" % format(code, ","))
    return []


def main(argv):
    parser = argparse.ArgumentParser(prog="checker.py", description="basic numbers of a port: files, folders, depth, different extensions, lines of c/c++, zig and shaders, and the rules of a finished core")
    parser.add_argument("-c", "--core", help="a core of src/cores: its folder, src/include/<core> and src/libs/<core>, with the rule checks")
    parser.add_argument("-p", "--path", help="any folder (an upstream clone, a library)")
    parser.add_argument("-a", "--all", action="store_true", help="with -p: every extension, one per line")
    parser.add_argument("-t", "--top", type=int, default=12, help="extensions shown per folder (12)")
    parser.add_argument("-d", "--deep", type=int, default=3, help="deepest folders shown (3)")
    options = parser.parse_args(argv[1:])
    if not options.core and not options.path:
        parser.error("give -c <core> or -p <folder>")
    try:
        problems = []
        if options.path:
            problems += check_path(options.path, options)
        if options.core:
            problems += check_core(options.core, options)
            print("== rules: %s" % ("ok" if not problems else "%d to fix" % len(problems)))
            for problem in problems:
                print("   - " + problem)
        return 1 if problems else 0
    except (ValueError, OSError) as error:
        sys.stderr.write("error: %s\n" % error)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
