#!/usr/bin/env python3
import argparse
import io
import os
import re
import subprocess
import sys
import tempfile
import tokenize
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
C_LIKE = (".c", ".cc", ".cpp", ".cxx", ".h", ".hpp", ".hh", ".hxx", ".inc", ".inl", ".tcc", ".def", ".comp", ".vert", ".frag", ".glsl", ".hpp11")
ZIG_LIKE = (".zig", ".zon")
PY_LIKE = (".py",)
MARK = "\x00"
TOKEN_START = re.compile(r"^\w+ '")
RAW_PREFIXES = ("", "L", "u", "U", "u8")


def strip_c(text, raw_strings):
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
            out.append(MARK)
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            end = text.find("*/", i + 2)
            i = n if end < 0 else end + 2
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


def strip_zig(text):
    lines = text.split("\n")
    result = []
    for line in lines:
        stripped = line.lstrip()
        if stripped.startswith("\\\\"):
            result.append(line)
            continue
        out = []
        i = 0
        n = len(line)
        commented = False
        while i < n:
            c = line[i]
            if c == "/" and i + 1 < n and line[i + 1] == "/":
                commented = True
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
        if commented:
            joined = joined.rstrip()
            if joined.strip() == "":
                continue
        result.append(joined)
    return "\n".join(result)


def strip_python(text):
    lines = text.split("\n")
    drop = []
    try:
        for token in tokenize.generate_tokens(io.StringIO(text).readline):
            if token.type == tokenize.COMMENT:
                row, column = token.start
                if row == 1 and token.string.startswith("#!"):
                    continue
                drop.append((row - 1, column))
    except (tokenize.TokenError, IndentationError):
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
            continue
        result.append(indent + rest)
    return "\n".join(result)


def tokens_clang(path, text):
    language = "c" if path.lower().endswith(".c") else "c++"
    env = dict(os.environ, PATH="/usr/lib/llvm22/bin:" + os.environ.get("PATH", ""))
    run = subprocess.run(["clang", "-x", language, "-fsyntax-only", "-Xclang", "-dump-raw-tokens", "-"], input=text, capture_output=True, text=True, env=env)
    tokens = []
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
        spelling = body[body.index("'") + 1:body.rindex("'\t")]
        if kind == "comment" or (kind == "unknown" and spelling.strip() == ""):
            continue
        tokens.append((kind, spelling))
    return tokens


def verify_clang(path, before, after):
    if not path.lower().endswith(C_LIKE) or path.lower().endswith((".comp", ".vert", ".frag", ".glsl")):
        return None
    return tokens_clang(path, before) == tokens_clang(path, after)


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
        with open(left, "w", encoding="utf-8", errors="surrogateescape", newline="") as out:
            out.write(before)
        with open(right, "w", encoding="utf-8", errors="surrogateescape", newline="") as out:
            out.write(after)
        run = subprocess.run([binary, left, right], capture_output=True, text=True)
        return run.stderr.startswith("same")


def tokens_python(text):
    result = []
    for token in tokenize.generate_tokens(io.StringIO(text).readline):
        if token.type in (tokenize.COMMENT, tokenize.NL, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT):
            continue
        result.append((token.type, token.string))
    return result


def verify_python(path, before, after):
    return tokens_python(before) == tokens_python(after)


LANGUAGES = [
    {"name": "c, c++, glsl", "extensions": C_LIKE, "strip": lambda path, text: strip_c(text, not path.lower().endswith((".comp", ".vert", ".frag", ".glsl"))), "verify": verify_clang},
    {"name": "zig", "extensions": ZIG_LIKE, "strip": lambda path, text: strip_zig(text), "verify": verify_zig},
    {"name": "python", "extensions": PY_LIKE, "strip": lambda path, text: strip_python(text), "verify": verify_python},
]


def language_of(path):
    for language in LANGUAGES:
        if path.lower().endswith(tuple(language["extensions"])):
            return language
    return None


def process(job):
    path, write, verify = job
    try:
        original = open(path, encoding="utf-8", errors="surrogateescape", newline="").read()
    except OSError as error:
        return path, "error", str(error)
    language = language_of(path)
    if language is None:
        return path, "same", ""
    crlf = "\r\n" in original
    text = original.replace("\r\n", "\n") if crlf else original
    stripped = language["strip"](path, text)
    if stripped == text:
        return path, "same", ""
    if verify:
        try:
            checked = language["verify"](path, text, stripped)
        except (ValueError, OSError, tokenize.TokenError, SyntaxError) as error:
            return path, "verify", str(error)
        if checked is False:
            return path, "verify", "tokens differ"
    if write:
        output = stripped.replace("\n", "\r\n") if crlf else stripped
        with open(path, "w", encoding="utf-8", errors="surrogateescape", newline="") as out:
            out.write(output)
    return path, "changed", "%d -> %d bytes" % (len(text), len(stripped))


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


def main(argv):
    parser = argparse.ArgumentParser(prog="strip_comments.py", description="removes every comment from the code of a core")
    parser.add_argument("-c", "--core", help="a core folder name: cleans src/cores/<core>, src/include/<core> and src/libs/<core>")
    parser.add_argument("-p", "--path", action="append", default=[], help="a file or a folder to clean (repeat for more)")
    parser.add_argument("-n", "--dry", action="store_true", help="only count what would change, write nothing")
    parser.add_argument("-x", "--no-verify", action="store_true", help="skip the token check of clang (faster, not recommended)")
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
    files = collect(paths)
    jobs = [(path, not options.dry, not options.no_verify) for path in files]
    counts = {"changed": 0, "same": 0, "verify": 0, "error": 0}
    before_bytes = 0
    with ThreadPoolExecutor(options.jobs) as pool:
        for path, status, detail in pool.map(process, jobs):
            counts[status] = counts[status] + 1
            if status in ("verify", "error"):
                sys.stderr.write("%s %s: %s\n" % (status.upper(), os.path.relpath(path, ROOT), detail))
    print("%d files: %d changed, %d without comments, %d refused by the check, %d errors%s" % (len(files), counts["changed"], counts["same"], counts["verify"], counts["error"], " (dry run)" if options.dry else ""))
    return 1 if counts["verify"] or counts["error"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
