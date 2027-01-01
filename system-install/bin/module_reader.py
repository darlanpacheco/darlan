"""What a file looks like on screen, for every program that shows one: colored text, a git diff, or a picture (GIFs move
in dterm). The answer is drawn by module_ui.draw_lines, or by the pane of module_ui.pick."""
import hashlib
import os
import subprocess
import zipfile

import module_cli
import module_files
import module_git
import module_ui


def first_page(path):
    """The first picture inside a zip (a .cbz) as a small copy in the cache: a scanned page takes long to decode
    every time it is shown. None when there is none."""
    try:
        stamp = f"{path}:{os.stat(path).st_mtime_ns}"
        with zipfile.ZipFile(path) as archive:
            pages = sorted((n for n in archive.namelist() if module_ui.is_image(n)), key=module_files.natural_key)
            if not pages:
                return None
            name = hashlib.sha1(stamp.encode()).hexdigest() + "-small.jpg"
            target = module_cli.cache_dir("reader") / name
            if not target.is_file():
                target.parent.mkdir(parents=True, exist_ok=True)
                shrink = ["magick", "-define", "jpeg:size=1200x1800", "-", "-thumbnail", "600x900>", "-quality", "85"]
                subprocess.run([*shrink, str(target)], input=archive.read(pages[0]), capture_output=True, check=True)
            return target
    except (OSError, zipfile.BadZipFile, subprocess.CalledProcessError):
        return None


def header_name(path, places):
    """The name a game carries inside: the first (offset, length) of `places` that holds text; "" when none does."""
    for offset, length in places:
        try:
            with open(path, "rb") as f:
                f.seek(offset)
                raw = f.read(length).rstrip(b"\0")
        except OSError:
            return ""
        if raw and all(32 <= byte < 127 for byte in raw):
            return " ".join(raw.decode().split())
    return ""


def read(path, limit=60):
    """First lines of a file, for the pickers. Folders, binaries and unreadable files say so."""
    if os.path.isdir(path):
        return ["[folder]"]
    if module_ui.is_image(path):
        return [module_ui.Picture(path)]
    try:
        with open(path, "rb") as f:
            data = f.read(16384)
    except OSError:
        return ["[cannot read]"]
    if b"\0" in data:
        return ["[binary file]"]
    lines = [module_ui.ESCAPES.sub("", line) for line in data.decode("utf-8", "replace").splitlines()[:limit]]
    spans = module_ui.syntax_spans(path, lines)
    return [(line.expandtabs(8), 0, module_ui.shift(line, spans.get(y, []))) for y, line in enumerate(lines)]


def read_diff(path, limit=200):
    """Colored git diff of a file; a file with no diff (new, unchanged) shows its beginning."""
    if module_ui.is_image(path) and os.path.isfile(path):  # git only says the bytes differ
        return read(path)
    text = module_git.diff(path)
    if not text.strip():
        return read(path)
    lines = []
    for line in text.splitlines()[:limit]:
        if line.startswith("@@"):
            lines.append((line, module_ui.style("diff_hunk")))
        elif line.startswith(("+++", "---", "diff ", "index ")):
            lines.append((line, module_ui.style("diff_meta")))
        elif line.startswith("+"):
            lines.append((line, module_ui.style("diff_add")))
        elif line.startswith("-"):
            lines.append((line, module_ui.style("diff_delete")))
        else:
            lines.append(line)
    return lines
