"""The file types of arcadia.json: how each one opens and what its window shows."""
import json
from pathlib import Path

BIN = Path(__file__).resolve().parent
CONFIG = json.loads((BIN / "arcadia.json").read_text())
TYPES = CONFIG["filetypes"]


def type_of(path):
    return TYPES.get(path.suffix.lower(), {})


def console(path):
    """What a game runs on: its core, or how it runs (a PC game has no core)."""
    return type_of(path).get("core") or type_of(path)["run"]


def is_viewer(path):
    """A viewer opens a file to be read or watched; it is not a game."""
    return bool(type_of(path).get("viewer"))


def is_game(path):
    return type_of(path).get("run") in ("core", "native") and not is_viewer(path)
