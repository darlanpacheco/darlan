#!/usr/bin/env python3
import argparse
import collections
import io
import os
import re
import subprocess
import sys
import tempfile
import tokenize
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend")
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
    source = os.path.join(os.path.dirname(os.path.abspath(__file__)), "zig_tokens.zig")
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


def library_of(path, core):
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
             "comments) before `tools/strip_comments.py` removed every comment. Identical headers are listed once, with the number",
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


def main(argv):
    parser = argparse.ArgumentParser(prog="strip_comments.py", description="removes every comment from the code of a core and keeps its license notices")
    parser.add_argument("-c", "--core", help="a core folder name: cleans src/cores/<core>, src/include/<core> and src/libs/<core>")
    parser.add_argument("-p", "--path", action="append", default=[], help="a file or a folder to clean (repeat for more)")
    parser.add_argument("-n", "--dry", action="store_true", help="only count what would change, write nothing")
    parser.add_argument("-x", "--no-verify", action="store_true", help="skip the token check (faster, not recommended)")
    parser.add_argument("-N", "--notices", help="file for the license notices (default src/licenses/<core>-notices.md with -c)")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 4, help="parallel workers")
    options = parser.parse_args(argv[1:])
    paths = [os.path.abspath(p) for p in options.path]
    if options.core:
        for kind in ("cores", "include", "libs"):
            folder = os.path.join(ROOT, "src", kind, options.core)
            if os.path.isdir(folder):
                paths.append(folder)
    if not paths:
        sys.stderr.write("error: give -c <core> or -p <path>\n")
        return 2
    notice_file = options.notices if options.notices else (os.path.join(ROOT, "src", "licenses", options.core + "-notices.md") if options.core else None)
    files = collect(paths)
    jobs = [(path, not options.dry, not options.no_verify, notice_file is not None) for path in files]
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
                found.append((notice, library_of(path, options.core or "")))
    for path in leftover:
        sys.stderr.write("LEFT %s: a comment token is still in the output (check by hand)\n" % os.path.relpath(path, ROOT))
    unique = 0
    if notice_file and found and not options.dry:
        unique = merge_notices(notice_file, found, options.core or "the files")
    print("%d files: %d changed (%.1f MB less), %d without comments, %d refused by the check, %d errors%s" % (len(files), counts["changed"], saved / 1e6, counts["same"], counts["verify"], counts["error"], " (dry run)" if options.dry else ""))
    if notice_file:
        print("notices: %d found in %d files%s" % (len(found), len(set(n for n, _ in found)), ", %d unique in %s" % (unique, os.path.relpath(notice_file, ROOT)) if unique else ""))
    return 1 if counts["verify"] or counts["error"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
