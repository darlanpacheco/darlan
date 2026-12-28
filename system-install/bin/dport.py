#!/usr/bin/env python3
"""Port and maintain the frontend's cores.

    dport check|clean|strip|perf|import ...
"""

import collections
import io
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import tokenize
from concurrent.futures import ThreadPoolExecutor

import module_cli

HERE = os.path.dirname(os.path.realpath(__file__))
ROOT = os.path.join(os.path.dirname(os.path.dirname(HERE)), "frontend")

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
                if os.path.basename(path) != ".gitkeep" and is_non_code(core, path):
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


def main_clean(argv):
    parser = module_cli.Parser("lists and removes what a finished core does not need", prog="dport clean")
    parser.add("-k", "--core", required=True, help="the core folder name, like sony-ps4")
    parser.add("-l", "--list", action="store_true", help="list the files that are not code (c, cpp, zig, shaders, headers)")
    parser.add("-u", "--unused", action="store_true", help="list headers and sources that no file of sources.zon uses")
    parser.add("-s", "--shared", action="store_true", help="list libraries of the core that exist somewhere else (to unify)")
    parser.add("-r", "--remove", action="store_true", help="delete what -l and -u list (only inside the core's own folders)")
    parser.add("-J", "--jobs", type=int, default=os.cpu_count() or 4, help="parallel preprocessors")
    options = parser.parse(argv)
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
        module_cli.die(str(error), 1)


sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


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
    dirs = core_dirs(core)
    if not os.path.isdir(dirs["core"]):
        raise ValueError("no core folder %s" % rel(dirs["core"]))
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
    other = list_non_code(core)
    if other:
        kinds = {}
        for path in other:
            kinds[os.path.splitext(path)[1] or "(none)"] = kinds.get(os.path.splitext(path)[1] or "(none)", 0) + 1
        problems.append("%d files that are not code (dport clean -l): %s" % (len(other), ", ".join("%s %d" % item for item in sorted(kinds.items(), key=lambda i: -i[1])[:8])))
    headers_in_core = [p for p in walk(dirs["core"]) if p.endswith(HEADERS) and os.sep + "shaders" + os.sep not in p]
    if headers_in_core:
        problems.append("%d headers inside the core folder (they belong in src/include/%s)" % (len(headers_in_core), core))
    check_include(dirs["include"], problems)
    shared = list_shared(core)
    if shared:
        problems.append("%d libraries also exist elsewhere (dport clean -s): %s" % (len(shared), ", ".join(item[0] for item in shared[:10])))
    check_layout(dirs["core"], problems)
    check_hosts(dirs["core"], problems)
    check_comments(dirs, problems)
    return problems


def check_comments(dirs, problems):
    folders = [path for path in dirs.values() if os.path.isdir(path)]
    jobs = [(path, False, False, False) for path in collect(folders)]
    with ThreadPoolExecutor(os.cpu_count() or 4) as pool:
        commented = [path for path, status, _, _, _ in pool.map(process, jobs) if status == "changed"]
    if commented:
        problems.append("%d files with comments (dport strip -k), e.g. %s" % (len(commented), os.path.relpath(commented[0], ROOT)))


def check_hosts(base, problems):
    for host in ("arm64", "riscv64"):
        folder = os.path.join(base, "cpu", host)
        names = os.listdir(folder) if os.path.isdir(folder) else []
        if not names:
            problems.append("%s is missing or empty (it keeps a .gitkeep while there is no code)" % rel(folder))
        elif ".gitkeep" in names and len(names) > 1:
            problems.append("%s has code and a .gitkeep: delete the .gitkeep" % rel(folder))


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


def main_check(argv):
    parser = module_cli.Parser("basic numbers of a port: files, folders, depth, different extensions, lines of c/c++, zig and shaders, and the rules of a finished core", prog="dport check")
    parser.add("-k", "--core", help="a core of src/cores: its folder, src/include/<core> and src/libs/<core>, with the rule checks")
    parser.add("-p", "--path", help="any folder (an upstream clone, a library)")
    parser.add("-a", "--all", action="store_true", help="with -p: every extension, one per line")
    parser.add("-t", "--top", type=int, default=12, help="extensions shown per folder (12)")
    parser.add("-d", "--deep", type=int, default=3, help="deepest folders shown (3)")
    options = parser.parse(argv)
    if not options.core and not options.path:
        parser.error("give -k <core> or -p <folder>")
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
        module_cli.die(str(error), 2)


LINE = re.compile(r"profile: draws ([\d.]+)/s, core runs ([\d.]+)/s, run ([\d.]+) ms \(max ([\d.]+)\), get_frame ([\d.]+) ms, draw ([\d.]+) ms")
FIELDS = ("draws", "runs", "run_ms", "run_max_ms", "get_frame_ms", "draw_ms")


def measure(core, content, seconds, warmup, frontend, extra):
    path = core if os.sep in core else os.path.join(os.path.dirname(ROOT), "builds", "linux", "cores", core + ".so")
    if not os.path.exists(path):
        raise ValueError("no core library %s" % path)
    command = [frontend, "--core", path, content] + extra
    env = dict(os.environ, FRONTEND_PROFILE="1")
    process = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, start_new_session=True)
    samples = []
    start = time.time()
    try:
        for line in process.stderr:
            found = LINE.search(line)
            if found:
                samples.append([float(x) for x in found.groups()])
            if time.time() - start > seconds + warmup:
                break
    finally:
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        process.wait(timeout=10)
    kept = samples[warmup:]
    if not kept:
        raise ValueError("the frontend printed no profile lines (%d samples, warm-up %d): is the game running?" % (len(samples), warmup))
    result = {"core": os.path.basename(path), "content": os.path.basename(content), "seconds": len(kept)}
    for index, field in enumerate(FIELDS):
        column = [sample[index] for sample in kept]
        result[field] = max(column) if field == "run_max_ms" else sum(column) / len(column)
        result[field + "_min"] = min(column)
    return result


def row(label, value, base, lower_is_better):
    if base is None or base == 0:
        return "%-14s %10.2f" % (label, value)
    change = (value - base) / base * 100.0
    good = change < 0 if lower_is_better else change > 0
    return "%-14s %10.2f %10.2f %+9.1f%%  %s" % (label, value, base, change, "better" if good else "worse" if abs(change) > 1 else "same")


def main_perf(argv):
    parser = module_cli.Parser("measures a core in the frontend and compares it with a baseline", "input", "output", required=("input", ), prog="dport perf")
    parser.add("-k", "--core", required=True, help="core name (../builds/linux/cores/<name>.so) or a path to a .so")
    parser.add("-t", "--time", type=int, default=30, help="seconds measured after the warm-up (default 30)")
    parser.add("-w", "--warmup", type=int, default=10, help="seconds ignored at the start (default 10)")
    parser.add("-b", "--baseline", help="JSON of an earlier run to compare with")
    parser.add("-r", "--reference", type=float, help="frame rate of the original emulator on the same game and machine, from its own counter")
    parser.add("-e", "--frontend", default=os.path.join(os.path.dirname(ROOT), "builds", "linux", "frontend"), help="the frontend binary")
    parser.add("extra", nargs="*", help="options for the frontend after --, like --vsync=off --fps=off")
    options = parser.parse(argv)
    try:
        result = measure(options.core, options.input, options.time, options.warmup, options.frontend, options.extra)
        base = json.load(open(options.baseline)) if options.baseline else None
        print("core %s, game %s, %d s measured" % (result["core"], result["content"], result["seconds"]))
        print("%-14s %10s %10s %10s" % ("", "now", "baseline" if base else "", "change" if base else ""))
        print(row("draws/s", result["draws"], base and base["draws"], False))
        print(row("core runs/s", result["runs"], base and base["runs"], False))
        print(row("run ms", result["run_ms"], base and base["run_ms"], True))
        print(row("run max ms", result["run_max_ms"], base and base["run_max_ms"], True))
        print(row("get_frame ms", result["get_frame_ms"], base and base["get_frame_ms"], True))
        print(row("draw ms", result["draw_ms"], base and base["draw_ms"], True))
        if options.reference:
            percent = result["runs"] / options.reference * 100.0
            print("original emulator %.1f fps, the core runs at %.1f per second: %.0f%% of the original" % (options.reference, result["runs"], percent))
        if options.output:
            with open(options.output, "w") as out:
                json.dump(result, out, indent=1)
            print("saved " + options.output)
        return 0
    except (ValueError, OSError, subprocess.SubprocessError, json.JSONDecodeError, KeyError) as error:
        module_cli.die(str(error), 1)


SOURCE_EXT = (".c", ".cc", ".cpp", ".cxx", ".S")
SKIP_FLAG_PREFIXES = ("-W", "-fcolor", "-fcomment", "-Winvalid", "-g", "-MD", "-MT", "-MF", "-MMD")
KEEP_WNO = re.compile(r"^-Wno-")
DROP_DEFINES = ("-DX86_AVX512", "-DX86_AVX512VNNI", "-DX86_VPCLMULQDQ_CRC")


def parse_import(argv):
    p = module_cli.Parser("Copy the sources and headers an upstream CMake build compiles into a core and write its sources.zon", "dry-run", "force", prog="dport import")
    p.add("-u", "--upstream", required=True, help="the upstream clone (shadPS4)")
    p.add("-b", "--build", required=True, help="the CMake build folder with compile_commands.json")
    p.add("-k", "--core", required=True, help="core name, like sony-ps4")
    p.add("-r", "--root", default=ROOT, help="project root (src/cores, src/include and src/libs are made inside)")
    p.add("-a", "--add", action="append", default=[], help="a source of the core itself (not in the upstream), compiled with the flags of src/cores/<core>/emulator.cpp (repeat)")
    p.add("-l", "--libs", action="append", default=[], help="a system library to link (repeat)")
    p.add("-x", "--exclude", action="append", default=[], help="an upstream path prefix (relative) whose sources are not compiled (repeat)")
    p.add("-s", "--system", action="append", default=[], help="an externals folder that the system provides: its sources and include paths are dropped (repeat)")
    p.add("-t", "--target", action="append", default=[], help="LIB=TARGET: of the sources of externals/LIB keep only the ones the CMake target TARGET compiles (repeat)")
    p.add("-d", "--drop-build", action="append", default=[], help="a path prefix inside the build folder whose headers and include paths are dropped (repeat)")
    p.add("-J", "--jobs", type=int, default=os.cpu_count() or 4)
    return p.parse(argv)


class Mapper:
    def __init__(self, a):
        self.up = os.path.realpath(a.upstream)
        self.build = os.path.realpath(a.build)
        self.core = a.core
        self.root = os.path.realpath(a.root)
        self.system_include = {}
        self.drop_build = a.drop_build
        self.system = []
        for item in a.system:
            name, _, inc = item.partition("=")
            self.system.append(name)
            if inc:
                self.system_include[name] = inc

    def rel_up(self, path):
        path = os.path.realpath(path)
        if path == self.up:
            return ""
        if path.startswith(self.up + "/"):
            return path[len(self.up) + 1:]
        return None

    def rel_build(self, path):
        path = os.path.realpath(path)
        if path.startswith(self.build + "/"):
            rel = path[len(self.build) + 1:]
            rel = re.sub(r"^_deps/zlib-build/", "externals/zlib-ng/", rel)
            return re.sub(r"^_deps/([A-Za-z0-9_]+)-src/", r"externals/\1/", rel)
        return None

    def is_system_lib(self, rel):
        parts = rel.split("/")
        return len(parts) > 1 and parts[0] == "externals" and parts[1] in self.system

    def header_dest(self, path):
        rel = self.rel_up(path)
        base = f"src/include/{self.core}"
        if rel is not None:
            if rel.startswith("src/"):
                return f"{base}/src/{rel[4:]}"
            if rel.startswith("externals/"):
                return f"{base}/{rel[len('externals/'):]}"
            return None
        rel = self.rel_build(path)
        if rel is not None:
            if any(rel == d or rel.startswith(d + "/") for d in self.drop_build):
                return None
            if rel.startswith("externals/"):
                return f"{base}/{rel[len('externals/'):]}"
            return f"{base}/generated/{rel}"
        return None

    def source_dest(self, path):
        rel = self.rel_up(path)
        if rel is not None:
            if rel.startswith("src/"):
                return f"src/cores/{self.core}/{rel[4:]}"
            if rel.startswith("externals/"):
                return f"src/libs/{self.core}/{rel[len('externals/'):]}"
            return None
        rel = self.rel_build(path)
        if rel is not None:
            if rel.startswith("src/"):
                return f"src/cores/{self.core}/{rel[4:]}"
            if rel.startswith("externals/") or rel.startswith("_deps/"):
                return f"src/libs/{self.core}/{rel.replace('externals/', '', 1)}"
            if rel.startswith("__cmrc_"):
                return f"src/cores/{self.core}/cmrc/{rel.split('/', 1)[1]}"
            if rel.startswith("shadnet_proto_gen/"):
                return f"src/cores/{self.core}/shadnet/{os.path.basename(rel)}"
        return None

    def include_dest(self, path):
        rel = self.rel_up(path)
        base = f"src/include/{self.core}"
        if rel is not None:
            if rel == "":
                return base
            if rel == "src":
                return f"{base}/src"
            if rel.startswith("src/"):
                return f"{base}/src/{rel[4:]}"
            if rel.startswith("externals/"):
                return f"{base}/{rel[len('externals/'):]}"
            return None
        rel = self.rel_build(path)
        if rel is not None:
            if any(rel == d or rel.startswith(d + "/") for d in self.drop_build):
                return None
            if rel.startswith("externals/"):
                return f"{base}/{rel[len('externals/'):]}"
            return f"{base}/generated/{rel}"
        return None


def normalize_flags(tokens, mp):
    out = []
    i = 0
    while i < len(tokens):
        t = tokens[i]
        i += 1
        if t in ("-o", "-MT", "-MF", "-include", "-include-pch", "-Xclang", "-x"):
            if t == "-Xclang" or t == "-o" or t == "-MT" or t == "-MF" or t == "-include" or t == "-include-pch" or t == "-x":
                i += 1
            continue
        if t in ("-c", "-MD", "-MMD", "-Winvalid-pch"):
            continue
        if t.startswith("-I") or t.startswith("-isystem") or t.startswith("-iquote") or t.startswith("-idirafter"):
            for prefix in ("-isystem", "-iquote", "-idirafter", "-I"):
                if t.startswith(prefix):
                    value = t[len(prefix):]
                    if not value and i < len(tokens):
                        value = tokens[i]
                        i += 1
                    break
            if not value.startswith("/"):
                continue
            if value.startswith("/usr/lib/llvm"):
                continue
            dest = mp.include_dest(value)
            if dest is None:
                continue
            rel = mp.rel_up(value)
            if rel is not None and mp.is_system_lib(rel):
                name = rel.split("/")[1]
                if name in mp.system_include and ("-I" + mp.system_include[name]) not in out:
                    out.append("-I" + mp.system_include[name])
                continue
            out.append("-I" + dest)
            continue
        if t.startswith("-D"):
            if t in DROP_DEFINES:
                continue
            out.append(t)
            continue
        if t.startswith("-mavx512"):
            continue
        if t == "-fPIE":
            out.append("-fPIC")
            continue
        if KEEP_WNO.match(t):
            out.append(t)
            continue
        if t.startswith(SKIP_FLAG_PREFIXES) or t.startswith("-Wno"):
            continue
        if t.startswith("-"):
            out.append(t)
    seen = set()
    result = []
    for f in out:
        if f.startswith("-I"):
            if f in seen:
                continue
            seen.add(f)
        result.append(f)
    return result


def deps_of(entry, mp):
    tokens = shlex.split(entry["command"])
    cmd = [tokens[0]]
    i = 1
    while i < len(tokens):
        t = tokens[i]
        i += 1
        if t in ("-o", "-MF", "-MT"):
            i += 1
            continue
        if t in ("-c", "-MD", "-MMD"):
            continue
        if t in ("-Xclang",):
            i += 1
            continue
        if t in ("-include", "-include-pch"):
            i += 1
            continue
        cmd.append(t)
    cmd += ["-M", "-MG"]
    try:
        out = subprocess.run(cmd, cwd=entry["directory"], capture_output=True, text=True, timeout=300).stdout
    except Exception:
        return entry, []
    out = out.replace("\\\n", " ")
    parts = shlex.split(out.split(":", 1)[1]) if ":" in out else []
    return entry, [os.path.normpath(os.path.join(entry["directory"], p)) for p in parts]


def main_import(argv):
    a = parse_import(argv)
    mp = Mapper(a)
    entries = json.load(open(os.path.join(a.build, "compile_commands.json")))
    chosen = []
    for e in entries:
        f = os.path.normpath(os.path.join(e["directory"], e["file"]))
        e["file"] = f
        if not f.endswith(SOURCE_EXT):
            continue
        if "cmake_pch" in f:
            continue
        rel = mp.rel_up(f)
        if rel is not None:
            if mp.is_system_lib(rel):
                continue
            if any(rel.startswith(x) for x in a.exclude):
                continue
        else:
            relb = mp.rel_build(f)
            if relb is None:
                continue
            if any(relb.startswith(x) for x in a.exclude):
                continue
            parts = relb.split("/")
            if relb.startswith("externals/") and len(parts) > 1 and parts[1] in a.system:
                continue
            if mp.source_dest(f) is None:
                continue
        if mp.source_dest(f) is None:
            continue
        chosen.append(e)
    targets = {}
    for t in a.target:
        lib, _, name = t.partition("=")
        targets.setdefault(lib, []).append(name)
    kept = []
    seen_files = set()
    for e in chosen:
        tokens = shlex.split(e["command"])
        out = tokens[tokens.index("-o") + 1] if "-o" in tokens else ""
        rel = mp.rel_up(e["file"]) or mp.rel_build(e["file"]) or ""
        lib = rel.split("/")[1] if rel.startswith("externals/") and "/" in rel[10:] else None
        if lib in targets and not any(f"CMakeFiles/{n}.dir/" in out for n in targets[lib]):
            continue
        if e["file"] in seen_files:
            continue
        seen_files.add(e["file"])
        kept.append(e)
    chosen = kept
    print(f"{len(chosen)} sources of {len(entries)} compile commands", file=sys.stderr)

    compiled = set(e["file"] for e in chosen)
    headers = {}
    groups = {}
    groups_pending = []
    missing = []
    with ThreadPoolExecutor(a.jobs) as pool:
        for entry, deps in pool.map(lambda e: deps_of(e, mp), chosen):
            for d in deps:
                if d == entry["file"]:
                    continue
                if d.endswith(SOURCE_EXT) and d in compiled:
                    continue
                dest = mp.header_dest(d)
                if dest is None:
                    continue
                rel = mp.rel_up(d)
                if rel is not None and mp.is_system_lib(rel):
                    continue
                if not os.path.exists(d):
                    missing.append(d)
                    continue
                headers[d] = dest
            flags = normalize_flags(shlex.split(entry["command"])[1:], mp)
            sdest = mp.source_dest(entry["file"])
            groups_pending.append((flags, sdest))
    for m in missing[:12]:
        print("missing", m, file=sys.stderr)
    rewrite_parent = set()
    header_dirs = set(os.path.dirname(v) for v in headers.values())
    core_prefix = f"src/cores/{a.core}/"
    libs_prefix = f"src/libs/{a.core}/"
    for flags, sdest in groups_pending:
        folder = os.path.dirname(sdest)
        if folder.startswith(core_prefix):
            inc = f"src/include/{a.core}/src/" + folder[len(core_prefix):]
        elif folder.startswith(libs_prefix):
            inc = f"src/include/{a.core}/" + folder[len(libs_prefix):]
        else:
            inc = None
        extra = []
        if inc in header_dirs:
            extra = ["-iquote" + inc]
        elif inc is not None:
            parent = os.path.dirname(inc)
            siblings = sorted(d for d in header_dirs if os.path.dirname(d) == parent)
            if siblings:
                extra = ["-iquote" + siblings[0]]
            elif parent in header_dirs:
                extra = ["-iquote" + parent]
                rewrite_parent.add(sdest)
        groups.setdefault(tuple(flags + extra), []).append(sdest)
    print(f"{len(headers)} headers, {len(groups)} flag groups, {len(missing)} missing", file=sys.stderr)
    if not a.dry_run and not a.force and os.path.exists(os.path.join(mp.root, f"src/cores/{a.core}/sources.zon")):
        sys.exit(f"{a.core} already exists: the tool copies the upstream over every file, use -f to replace it")
    if a.dry_run:
        return

    rewritten = []

    def copy_text(src, dest, parent):
        data = open(src, "rb").read()
        if not src.endswith((".c", ".cc", ".cpp", ".cxx", ".h", ".hpp", ".inc", ".inl", ".hh")):
            open(dest, "wb").write(data)
            return
        text = data.decode("utf-8", errors="surrogateescape")
        new = re.sub(r'(#\s*include\s*)"externals/', r'\1"', text)
        if parent:
            new = re.sub(r'(#\s*include\s*)"\.\./', r'\1"', new)
        if new != text:
            rewritten.append(os.path.relpath(dest, mp.root))
        open(dest, "wb").write(new.encode("utf-8", errors="surrogateescape"))

    for e in chosen:
        dest = os.path.join(mp.root, mp.source_dest(e["file"]))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        copy_text(e["file"], dest, mp.source_dest(e["file"]) in rewrite_parent)
    for src, rel in headers.items():
        dest = os.path.join(mp.root, rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        if "/generated_fonts/" in src and src.endswith(".g.cpp"):
            text = open(src, errors="ignore").read(4096)
            name = re.search(r"const unsigned int (\w+)_compressed_size", text)
            if name:
                open(dest, "w").write(f"const unsigned int {name.group(1)}_compressed_size = 0;\nconst unsigned char {name.group(1)}_compressed_data[1] = {{0}};\n")
                continue
        copy_text(src, dest, False)

    for r in rewritten:
        print("rewritten include in", r, file=sys.stderr)

    def q(s):
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'

    own = f"src/cores/{a.core}/emulator.cpp"
    for flags, files in groups.items():
        if own in files:
            files.extend(a.add)
            break

    extra_flags = ["-Wno-date-time", "-Wno-deprecated-literal-operator"]
    lines = [".{", "    .groups = .{"]
    for flags, files in groups.items():
        flag_list = list(flags) + extra_flags + ["-Isrc/include"]
        lines.append("        .{")
        lines.append("            .flags = .{ " + ", ".join(q(f) for f in flag_list) + " },")
        lines.append("            .files = .{")
        for f in sorted(files):
            lines.append("                " + q(f) + ",")
        lines.append("            },")
        lines.append("        },")
    lines.append("    },")
    lines.append("    .libs = .{ " + ", ".join(q(l) for l in a.libs) + " },")
    lines.append("}")
    zon = os.path.join(mp.root, f"src/cores/{a.core}/sources.zon")
    os.makedirs(os.path.dirname(zon), exist_ok=True)
    open(zon, "w").write("\n".join(lines) + "\n")
    print("wrote", zon, file=sys.stderr)


C_LIKE = (".c", ".cc", ".cpp", ".cxx", ".h", ".hpp", ".hh", ".hxx", ".inc", ".inl", ".tcc", ".def", ".ipp", ".comp", ".vert", ".frag", ".glsl", ".hpp11")
GLSL_LIKE = (".comp", ".vert", ".frag", ".glsl")
ZIG_LIKE = (".zig", ".zon")
PY_LIKE = (".py",)
MARK = "\x00"
TOKEN_START = re.compile(r"^\w+ '")
RAW_PREFIXES = ("", "L", "u", "U", "u8")
LICENSE_WORDS = re.compile(r"copyright|licen[cs]e|spdx|permission|warranty|\(c\)|©|public domain|all rights reserved|redistribut", re.I)
STRONG_WORDS = re.compile(r"permission is hereby granted|spdx-license-identifier|all rights reserved|copyright\s*(\(c\)|©|\d{4})|licensed under|redistribution and use|gnu (lesser |affero )?general public|this software is provided|public domain", re.I)


def strip_c(text, raw_strings, found):
    out = []
    i = 0
    n = len(text)
    line_start = True
    while i < n:
        c = text[i]
        if c == "\n":
            out.append(c)
            i = i + 1
            line_start = True
            continue
        if c in " \t\r\f\v":
            out.append(c)
            i = i + 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            start = i
            i = i + 2
            while i < n:
                if text[i] == "\n":
                    break
                if text[i] == "\\" and i + 1 < n and text[i + 1] == "\n":
                    i = i + 2
                    continue
                if text[i] == "\\" and i + 2 < n and text[i + 1] == "\r" and text[i + 2] == "\n":
                    i = i + 3
                    continue
                i = i + 1
            found.append((start, i))
            out.append(MARK)
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            start = i
            end = text.find("*/", i + 2)
            i = n if end < 0 else end + 2
            found.append((start, i))
            out.append(MARK)
            continue
        if c == "#" and line_start:
            match = re.match(r"#[ \t]*(include|import|include_next)[ \t]*<", text[i:i + 64])
            if match:
                stop = text.find(">", i + match.end())
                if stop > 0 and "\n" not in text[i + match.end():stop]:
                    out.append(text[i:stop + 1])
                    i = stop + 1
                    line_start = False
                    continue
        line_start = False
        if c == '"':
            if raw_strings and out and out[-1] and out[-1][-1] == "R":
                before = "".join(out[-4:])
                prefix_ok = any(before.endswith(p + "R") and (len(before) == len(p) + 1 or not (before[-len(p) - 2].isalnum() or before[-len(p) - 2] == "_")) for p in RAW_PREFIXES)
                if prefix_ok:
                    paren = text.find("(", i)
                    if paren > 0 and paren - i <= 17:
                        delim = text[i + 1:paren]
                        stop = text.find(")" + delim + '"', paren)
                        if stop > 0:
                            out.append(text[i:stop + len(delim) + 2])
                            i = stop + len(delim) + 2
                            continue
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j = j + 2
                    continue
                if text[j] == '"' or text[j] == "\n":
                    break
                j = j + 1
            out.append(text[i:j + 1])
            i = j + 1
            continue
        if c == "'":
            k = i - 1
            while k >= 0 and (text[k].isalnum() or text[k] in "_'."):
                k = k - 1
            token_start = text[k + 1] if k + 1 < i else ""
            if token_start.isdigit() and i > 0 and text[i - 1] in "0123456789abcdefABCDEF" and i + 1 < n and text[i + 1] in "0123456789abcdefABCDEF":
                out.append(c)
                i = i + 1
                continue
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j = j + 2
                    continue
                if text[j] == "'" or text[j] == "\n":
                    break
                j = j + 1
            out.append(text[i:j + 1])
            i = j + 1
            continue
        out.append(c)
        i = i + 1
    return clean_lines("".join(out))


def strip_zig(text, found):
    lines = text.split("\n")
    result = []
    offset = 0
    for line in lines:
        stripped = line.lstrip()
        if stripped.startswith("\\\\"):
            result.append(line)
            offset = offset + len(line) + 1
            continue
        out = []
        i = 0
        n = len(line)
        commented = False
        while i < n:
            c = line[i]
            if c == "/" and i + 1 < n and line[i + 1] == "/":
                commented = True
                found.append((offset + i, offset + n))
                break
            if c == '"' or c == "'":
                j = i + 1
                while j < n:
                    if line[j] == "\\":
                        j = j + 2
                        continue
                    if line[j] == c:
                        break
                    j = j + 1
                out.append(line[i:j + 1])
                i = j + 1
                continue
            out.append(c)
            i = i + 1
        joined = "".join(out)
        offset = offset + len(line) + 1
        if commented:
            joined = joined.rstrip()
            if joined.strip() == "":
                continue
        result.append(joined)
    return "\n".join(result)


def strip_python(text, found):
    lines = text.split("\n")
    starts = [0]
    for line in lines:
        starts.append(starts[-1] + len(line) + 1)
    drop = []
    try:
        for token in tokenize.generate_tokens(io.StringIO(text).readline):
            if token.type == tokenize.COMMENT:
                row, column = token.start
                if row == 1 and token.string.startswith("#!"):
                    continue
                drop.append((row - 1, column))
                found.append((starts[row - 1] + column, starts[row - 1] + column + len(token.string)))
    except (tokenize.TokenError, IndentationError):
        found.clear()
        return text
    for row, column in sorted(drop, reverse=True):
        head = lines[row][:column].rstrip()
        if head == "":
            lines[row] = None
        else:
            lines[row] = head
    return "\n".join(line for line in lines if line is not None)


def clean_lines(text):
    if MARK not in text:
        return text
    result = []
    for line in text.split("\n"):
        if MARK not in line:
            result.append(line)
            continue
        rest = line.lstrip(" \t")
        indent = line[:len(line) - len(rest)]
        rest = re.sub(r"^(\x00[ \t]*)+", "", rest)
        rest = re.sub(r"[ \t]*\x00+[ \t]*", " ", rest).rstrip()
        if rest == "":
            if result and result[-1].endswith("\\"):
                result.append("")
            continue
        result.append(indent + rest)
    return "\n".join(result)


def tokens_clang(path, text):
    language = "c" if path.lower().endswith(".c") else "c++"
    env = dict(os.environ, PATH="/usr/lib/llvm22/bin:" + os.environ.get("PATH", ""))
    run = subprocess.run(["clang", "-x", language, "-fsyntax-only", "-Xclang", "-dump-raw-tokens", "-"], input=text, capture_output=True, text=True, env=env)
    tokens = []
    comments = 0
    pending = None
    for line in run.stderr.split("\n"):
        if pending is None:
            if not TOKEN_START.match(line):
                continue
            pending = line
        else:
            pending = pending + "\n" + line
        marker = pending.rfind("Loc=<")
        if marker < 0 or not pending.endswith(">"):
            continue
        body = pending[:marker]
        pending = None
        kind = body[:body.index(" ")]
        cut = body.rindex("'\t")
        spelling = body[body.index("'") + 1:cut]
        if kind == "comment":
            comments = comments + 1
            continue
        if kind == "unknown" and spelling.strip() == "":
            continue
        tokens.append((kind, spelling, kind == "hash" and "[StartOfLine]" in body[cut:]))
    return tokens, comments


def verify_clang(path, before, after):
    left, _ = tokens_clang(path, before)
    right, leftover = tokens_clang(path, after)
    if len(left) != len(right):
        return False, leftover
    for index, (x, y) in enumerate(zip(left, right)):
        if x[0] != y[0] or x[1] != y[1]:
            return False, leftover
        if index > 0 and x[2] and not y[2]:
            return False, leftover
    return True, leftover


def zig_tokens_binary():
    binary = os.path.join(os.path.expanduser("~"), ".cache", "frontend-tools", "zig_tokens")
    source = os.path.join(HERE, "zig_tokens.zig")
    if os.path.exists(binary) and os.path.getmtime(binary) >= os.path.getmtime(source):
        return binary
    os.makedirs(os.path.dirname(binary), exist_ok=True)
    temp = os.path.join(os.path.expanduser("~"), ".cache", "zig-tmp")
    os.makedirs(temp, exist_ok=True)
    build = subprocess.run(["zig", "build-exe", source, "-OReleaseFast", "-femit-bin=" + binary], capture_output=True, text=True, env=dict(os.environ, TMPDIR=temp), cwd=temp)
    if build.returncode != 0:
        raise ValueError("cannot build zig_tokens.zig: " + build.stderr[:300])
    return binary


def verify_zig(path, before, after):
    binary = zig_tokens_binary()
    with tempfile.TemporaryDirectory() as folder:
        left = os.path.join(folder, "before.zig")
        right = os.path.join(folder, "after.zig")
        for name, content in ((left, before), (right, after)):
            with open(name, "w", encoding="utf-8", errors="surrogateescape", newline="") as out:
                out.write(content)
        run = subprocess.run([binary, left, right], capture_output=True, text=True)
        return run.stderr.startswith("same"), 0


def tokens_python(text):
    result = []
    for token in tokenize.generate_tokens(io.StringIO(text).readline):
        if token.type in (tokenize.COMMENT, tokenize.NL, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT):
            continue
        result.append((token.type, token.string))
    return result


def verify_python(path, before, after):
    return tokens_python(before) == tokens_python(after), 0


LANGUAGES = [
    {"name": "c, c++, glsl", "extensions": C_LIKE, "strip": lambda path, text, found: strip_c(text, not path.lower().endswith(GLSL_LIKE), found), "verify": verify_clang},
    {"name": "zig", "extensions": ZIG_LIKE, "strip": lambda path, text, found: strip_zig(text, found), "verify": verify_zig},
    {"name": "python", "extensions": PY_LIKE, "strip": lambda path, text, found: strip_python(text, found), "verify": verify_python},
]


def language_of(path):
    for language in LANGUAGES:
        if path.lower().endswith(tuple(language["extensions"])):
            return language
    return None


def group_comments(text, found):
    groups = []
    for start, end in sorted(found):
        if groups and text[groups[-1][1]:start].strip() == "" and text[groups[-1][1]:start].count("\n") <= 1:
            groups[-1][1] = end
        else:
            groups.append([start, end])
    return groups


def clean_notice(raw):
    lines = []
    for line in raw.split("\n"):
        line = line.strip()
        line = re.sub(r"^/\*+!?", "", line)
        line = re.sub(r"\*+/$", "", line)
        line = re.sub(r"^(//[/!]?|#+|\*+)", "", line)
        line = line.rstrip(" *-=_~")
        lines.append(line.rstrip())
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    margin = min([len(x) - len(x.lstrip()) for x in lines if x.strip()] or [0])
    return "\n".join(x[margin:] for x in lines)


def notices_of(text, found):
    result = []
    spans = sorted(found)
    index = 0
    for start, end in group_comments(text, found):
        covered = 0
        while index < len(spans) and spans[index][0] < start:
            index = index + 1
        code = text[:start]
        leading = True
        previous = 0
        for a, b in spans[:index]:
            if code[previous:a].strip().lstrip("\ufeff") != "":
                leading = False
                break
            previous = max(previous, b)
        if leading and code[previous:].strip().lstrip("\ufeff") != "":
            leading = False
        body = text[start:end]
        if (leading and LICENSE_WORDS.search(body)) or STRONG_WORDS.search(body):
            notice = clean_notice(body)
            if len(notice) > 12:
                result.append(notice)
    return result


def write_atomic(path, content):
    mode = os.stat(path).st_mode
    handle, temp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".strip_")
    try:
        with os.fdopen(handle, "w", encoding="utf-8", errors="surrogateescape", newline="") as out:
            out.write(content)
        os.chmod(temp, mode)
        os.replace(temp, path)
    except BaseException:
        if os.path.exists(temp):
            os.remove(temp)
        raise


def process(job):
    path, write, verify, notices = job
    try:
        original = open(path, encoding="utf-8", errors="surrogateescape", newline="").read()
    except OSError as error:
        return path, "error", str(error), [], 0
    language = language_of(path)
    if language is None:
        return path, "same", "", [], 0
    crlf = "\r\n" in original
    text = original.replace("\r\n", "\n") if crlf else original
    found = []
    stripped = language["strip"](path, text, found)
    if stripped == text:
        return path, "same", "", [], 0
    leftover = 0
    if verify:
        try:
            checked, leftover = language["verify"](path, text, stripped)
        except (ValueError, OSError, tokenize.TokenError, SyntaxError) as error:
            return path, "verify", str(error), [], 0
        if checked is False:
            return path, "verify", "tokens differ", [], 0
    found_notices = notices_of(text, found) if notices else []
    if write:
        write_atomic(path, stripped.replace("\n", "\r\n") if crlf else stripped)
    return path, "changed", "%d -> %d bytes" % (len(text), len(stripped)), found_notices, leftover


def collect(paths):
    result = []
    for base in paths:
        if os.path.isfile(base):
            result.append(base)
            continue
        for folder, dirs, files in os.walk(base):
            dirs[:] = sorted(d for d in dirs if d not in (".git", ".zig-cache", "builds"))
            for name in sorted(files):
                if language_of(name) is not None:
                    result.append(os.path.join(folder, name))
    return result


def notice_library(path, core):
    relative = os.path.relpath(path, ROOT).split(os.sep)
    if len(relative) > 3 and relative[0] == "src" and relative[1] in ("include", "libs") and relative[2] == core:
        return relative[3] if len(relative) > 5 else "core"
    if len(relative) > 3 and relative[0] == "src" and relative[1] == "cores":
        return "core"
    return "/".join(relative[:3])


def notice_key(notice):
    key = re.sub(r"\d{4}(\s*[-,]\s*\d{4})*", "#", notice.lower())
    key = re.sub(r"[\w./-]+\.(c|cc|cpp|h|hpp|zig|py|inc|comp|frag|vert)\b", "@", key)
    return re.sub(r"[^a-z#@]+", " ", key).strip()


NOTICE_BLOCK = re.compile(r"^### (\d+) files? \((.*?)\)\n~~~\n(.*?)\n~~~$", re.S | re.M)


def merge_notices(path, found, core):
    entries = collections.OrderedDict()
    if os.path.exists(path):
        for match in NOTICE_BLOCK.finditer(open(path, encoding="utf-8").read()):
            libs = collections.Counter()
            for part in match.group(2).split(", "):
                name, _, count = part.rpartition(" ")
                if name:
                    libs[name] = libs[name] + int(count)
            entries[notice_key(match.group(3))] = [match.group(3), libs]
    for notice, library in found:
        key = notice_key(notice)
        if key not in entries:
            entries[key] = [notice, collections.Counter()]
        entries[key][1][library] = entries[key][1][library] + 1
    lines = ["# Notices of " + core, "",
             "The copyright and license headers that were at the top of the source files of the core (and the license text found inside",
             "comments) before `dport strip` removed every comment. Identical headers are listed once, with the number",
             "of files of each library that carried them. The full license of each library is in its own file of this folder.", ""]
    for key, (notice, libs) in sorted(entries.items(), key=lambda item: (-sum(item[1][1].values()), item[0])):
        total = sum(libs.values())
        parts = ", ".join("%s %d" % (name, libs[name]) for name in sorted(libs, key=lambda n: (-libs[n], n)))
        lines.append("### %d file%s (%s)" % (total, "" if total == 1 else "s", parts))
        lines.append("~~~")
        lines.append(notice)
        lines.append("~~~")
        lines.append("")
    with open(path, "w", encoding="utf-8") as out:
        out.write("\n".join(lines))
    return len(entries)


def main_strip(argv):
    parser = module_cli.Parser("removes every comment from the code of a core and keeps its license notices", "dry-run", prog="dport strip")
    parser.add("-k", "--core", help="a core folder name: cleans src/cores/<core>, src/include/<core> and src/libs/<core>")
    parser.add("-p", "--path", action="append", default=[], help="a file or a folder to clean (repeat for more)")
    parser.add("-x", "--no-verify", action="store_true", help="skip the token check (faster, not recommended)")
    parser.add("-N", "--notices", help="file for the license notices (default src/licenses/<core>-notices.md with -c)")
    parser.add("-J", "--jobs", type=int, default=os.cpu_count() or 4, help="parallel workers")
    options = parser.parse(argv)
    paths = [os.path.abspath(p) for p in options.path]
    if options.core:
        for kind in ("cores", "include", "libs"):
            folder = os.path.join(ROOT, "src", kind, options.core)
            if os.path.isdir(folder):
                paths.append(folder)
    if not paths:
        sys.stderr.write("error: give -k <core> or -p <path>\n")
        return 2
    notice_file = options.notices if options.notices else (os.path.join(ROOT, "src", "licenses", options.core + "-notices.md") if options.core else None)
    files = collect(paths)
    jobs = [(path, not options.dry_run, not options.no_verify, notice_file is not None) for path in files]
    counts = {"changed": 0, "same": 0, "verify": 0, "error": 0}
    found = []
    leftover = []
    saved = 0
    with ThreadPoolExecutor(options.jobs) as pool:
        for path, status, detail, notices, left in pool.map(process, jobs):
            counts[status] = counts[status] + 1
            if status in ("verify", "error"):
                sys.stderr.write("%s %s: %s\n" % (status.upper(), os.path.relpath(path, ROOT), detail))
            if status == "changed":
                numbers = re.findall(r"\d+", detail)
                saved = saved + int(numbers[0]) - int(numbers[1])
            if left:
                leftover.append(path)
            for notice in notices:
                found.append((notice, notice_library(path, options.core or "")))
    for path in leftover:
        sys.stderr.write("LEFT %s: a comment token is still in the output (check by hand)\n" % os.path.relpath(path, ROOT))
    unique = 0
    if notice_file and found and not options.dry_run:
        unique = merge_notices(notice_file, found, options.core or "the files")
    print("%d files: %d changed (%.1f MB less), %d without comments, %d refused by the check, %d errors%s" % (len(files), counts["changed"], saved / 1e6, counts["same"], counts["verify"], counts["error"], " (dry run)" if options.dry_run else ""))
    if notice_file:
        print("notices: %d found in %d files%s" % (len(found), len(set(n for n, _ in found)), ", %d unique in %s" % (unique, os.path.relpath(notice_file, ROOT)) if unique else ""))
    return 1 if counts["verify"] or counts["error"] else 0

COMMANDS = {
    "check": main_check,
    "clean": main_clean,
    "strip": main_strip,
    "perf": main_perf,
    "import": main_import,
}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        usage = "usage: dport " + "|".join(COMMANDS) + " ... (each one has its own -h)"
        if len(sys.argv) > 1 and sys.argv[1] in ("-h", "--help"):
            print(usage)
            return 0
        module_cli.die(usage, 2)
    return COMMANDS[sys.argv[1]](sys.argv[2:])


if __name__ == "__main__":
    module_cli.entry(lambda: sys.exit(main()))
