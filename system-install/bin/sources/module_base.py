"""Contract every download source implements. Sources never touch the UI."""
import re
import unicodedata
from dataclasses import dataclass, field
from pathlib import Path

from .module_pipeline import run_steps


@dataclass
class Result:
    source: str
    title: str
    url: str
    author: str = ""
    summary: str = ""
    context: dict = field(default_factory=dict)


@dataclass
class RemoteFile:
    id: str
    name: str
    size: str = ""
    platforms: set = field(default_factory=set)


def slugify(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-") or "untitled"


class Source:
    """Subclass, set `name`, and expose the class as SOURCE in its module."""

    name = ""
    description = ""
    # what a source says about itself, so that a program needs no source's name
    for_files = False   # searches something for a file of the library: `accepts` says which, `target` is the one
    one_file = False    # a result is a single file: choosing it downloads it, there is no folder to walk into
    noun = ""           # what it finds for a file
    target = None

    def accepts(self, path):
        return False

    def choose_for(self, path):
        """The next searches are for this file; None for a plain search."""
        self.target = path

    def panel(self, result):
        """What to show beside a result before it is chosen, as module_cover draws it; None for nothing."""
        return None

    def list(self, **filters):
        """Browse/search. Returns a list of Result."""
        raise NotImplementedError

    def files(self, url):
        """Downloadable files of one page. Returns (Result, [RemoteFile])."""
        raise NotImplementedError

    def resolve(self, result, file):
        """Direct download URL (plus headers dict) for one file."""
        raise NotImplementedError

    def destination(self, root, result, file):
        """Where the file is saved and what it is called. Override to rename."""
        suffix = Path(file.name).suffix
        return Path(root) / self.name / slugify(result.title) / f"{slugify(result.title)}{suffix}"

    def steps(self, result):
        """Post-download steps (see module_pipeline.py) for this result. None by default."""
        return []

    def fetch(self, root, result, file, progress=None, stage=None):
        """Resolve, download, save where `destination` says, then run the pipeline. Returns the final path."""
        url, headers = self.resolve(result, file)
        saved = self.session.download(url, self.destination(root, result, file), headers, progress)
        steps = self.steps(result)
        return run_steps(steps, saved, slugify(result.title), stage) if steps else saved
