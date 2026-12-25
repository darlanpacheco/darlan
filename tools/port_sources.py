#!/usr/bin/env python3
import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

SOURCE_EXT = (".c", ".cc", ".cpp", ".cxx", ".S")
SKIP_FLAG_PREFIXES = ("-W", "-fcolor", "-fcomment", "-Winvalid", "-g", "-MD", "-MT", "-MF", "-MMD")
KEEP_WNO = re.compile(r"^-Wno-")
DROP_DEFINES = ("-DX86_AVX512", "-DX86_AVX512VNNI", "-DX86_VPCLMULQDQ_CRC")


def parse():
    p = argparse.ArgumentParser(description="Copy the sources and headers an upstream CMake build compiles into a core and write its sources.zon")
    p.add_argument("-u", "--upstream", required=True, help="the upstream clone (shadPS4)")
    p.add_argument("-b", "--build", required=True, help="the CMake build folder with compile_commands.json")
    p.add_argument("-c", "--core", required=True, help="core name, like sony-ps4")
    p.add_argument("-r", "--root", default=".", help="project root (src/cores, src/include and src/libs are made inside)")
    p.add_argument("-a", "--add", action="append", default=[], help="a source of the core itself (not in the upstream), compiled with the flags of src/cores/<core>/emulator.cpp (repeat)")
    p.add_argument("-F", "--force", action="store_true", help="overwrite a core that already exists (this replaces every edit made to its files)")
    p.add_argument("-l", "--libs", action="append", default=[], help="a system library to link (repeat)")
    p.add_argument("-x", "--exclude", action="append", default=[], help="an upstream path prefix (relative) whose sources are not compiled (repeat)")
    p.add_argument("-s", "--system", action="append", default=[], help="an externals folder that the system provides: its sources and include paths are dropped (repeat)")
    p.add_argument("-t", "--target", action="append", default=[], help="LIB=TARGET: of the sources of externals/LIB keep only the ones the CMake target TARGET compiles (repeat)")
    p.add_argument("-d", "--drop-build", action="append", default=[], help="a path prefix inside the build folder whose headers and include paths are dropped (repeat)")
    p.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 4)
    p.add_argument("-n", "--dry", action="store_true", help="write nothing, only count")
    return p.parse_args()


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


def main():
    a = parse()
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
    if not a.dry and not a.force and os.path.exists(os.path.join(mp.root, f"src/cores/{a.core}/sources.zon")):
        sys.exit(f"{a.core} already exists: the tool copies the upstream over every file, use --force to replace it")
    if a.dry:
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


if __name__ == "__main__":
    main()
