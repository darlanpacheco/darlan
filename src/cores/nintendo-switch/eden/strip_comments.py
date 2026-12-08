import os
import re
import sys

EXTENSIONS = {".h", ".hpp", ".c", ".cpp", ".cc", ".cxx", ".inc", ".ipp"}
SKIP_DIRS = {".cache", ".git"}


def strip(text, keep_license):
    out = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        two = text[i:i + 2]
        if c == '"' or c == "'":
            raw = c == '"' and i > 0 and text[i - 1] == "R" and (i < 2 or not (text[i - 2].isalnum() or text[i - 2] == "_") or text[i - 2] in "uUL8")
            if raw:
                m = re.match(r'"([^()\\ ]{0,16})\(', text[i:])
                if m:
                    end = text.find(")" + m.group(1) + '"', i)
                    end = n if end < 0 else end + len(m.group(1)) + 2
                    out.append(text[i:end])
                    i = end
                    continue
            j = i + 1
            while j < n and text[j] != c and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif two == "//":
            j = i
            while j < n and text[j] != "\n":
                j += 2 if text[j] == "\\" and j + 1 < n and text[j + 1] == "\n" else 1
            if keep_license and "SPDX" in text[i:j]:
                out.append(text[i:j])
            i = j
        elif two == "/*":
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            block = text[i:j]
            if keep_license and "SPDX" in block:
                out.append(block)
            else:
                out.append("\n" * block.count("\n") if False else "")
            i = j
        else:
            out.append(c)
            i += 1
    result = "".join(out)
    result = re.sub(r"[ \t]+\n", "\n", result)
    result = re.sub(r"\n{3,}", "\n\n", result)
    return result.lstrip("\n")


def main():
    keep_license = "--all" not in sys.argv
    roots = [a for a in sys.argv[1:] if not a.startswith("--")] or ["."]
    count = 0
    for root in roots:
        for directory, names, files in os.walk(root):
            names[:] = [d for d in names if d not in SKIP_DIRS]
            for name in files:
                if os.path.splitext(name)[1] not in EXTENSIONS:
                    continue
                path = os.path.join(directory, name)
                with open(path, encoding="utf-8", errors="surrogateescape") as f:
                    text = f.read()
                new = strip(text, keep_license)
                if new != text:
                    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
                        f.write(new)
                    count += 1
    print(count, "files changed")


main()
