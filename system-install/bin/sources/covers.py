"""Game covers, no key needed, all of one console from one place so they look alike: the box art of the libretro
thumbnail server (one folder of PNG per system, named like the No-Intro and MAME dumps) and, for the consoles it does not
have, the 600x900 covers Steam shows in its library.

A search started on a game (`i` in arcadia) sets `game`, and what is downloaded is saved in COVERS, under the console and
with the name of the game: nothing is written in the library."""
import hashlib
import json
import re
import threading
import urllib.parse
from pathlib import Path

import module_cli
import module_cover
from module_cover import COVERS
from module_filetypes import console, is_game

from .module_base import RemoteFile, Result, Source
from .module_net import Session

CONFIG = json.loads((Path(__file__).resolve().parent.parent / "covers.json").read_text())  # where covers come from
STEAM, LIBRETRO = CONFIG["steam"], CONFIG["libretro"]
SERVER, SYSTEMS = LIBRETRO["server"], LIBRETRO["consoles"]  # a console that is not here has no covers there
UPRIGHT_IN_JAPAN, PREFERRED = LIBRETRO["japan_first"], LIBRETRO["regions"]
STORE, STEAM_COVER, STEAM_ITEMS, STEAM_ASSETS = STEAM["search"], STEAM["cover"], STEAM["items"], STEAM["assets"]
STEAM_CORES = STEAM["consoles"]
ROMAN = {"ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9"}
PAGE = 50


def words(text):
    return [ROMAN.get(word, word) for word in re.findall(r"[a-z0-9]+", text.lower())]


class Covers(Source):
    name = "covers"
    description = "Game covers (Steam, libretro box art)"
    searchable = True
    for_files = True
    one_file = True
    noun = "cover"

    def __init__(self):
        self.session = Session()
        self.index = {}
        self.previews = {}  # result url -> why its picture did not come ("" while it is on its way)

    def accepts(self, path):
        return is_game(path)

    def panel(self, result):
        return module_cover.preview(self, result)

    def context(self):
        """(the console of the game searched for, what a result remembers of it)"""
        core = console(self.target) if self.target else ""
        return core, {"game": str(self.target or ""), "core": core}

    def steam(self, wanted):
        """[Result] of the games of the Steam store that have every word of the search."""
        answer = json.loads(self.session.text(STORE + urllib.parse.quote(" ".join(wanted))))
        found = [g for g in answer.get("items", []) if all(w in words(g["name"]) for w in wanted)]
        found.sort(key=lambda g: len(words(g["name"])))
        return [Result(self.name, g["name"], STEAM_COVER.format(g["id"]), "Steam") for g in found]

    def names(self, system):
        if system not in self.index:
            saved = module_cli.cache_dir("arcadia") / f"covers-{system}.json"
            names = module_cli.load_json(saved).get("names")
            if not names:
                page = self.session.text(f"{SERVER}/{urllib.parse.quote(system)}/Named_Boxarts/")
                names = [urllib.parse.unquote(n) for n in re.findall(r'href="([^"/]+)\.png"', page)]
                module_cli.save_json(saved, {"names": names})
            self.index[system] = names
        return self.index[system]

    def search(self, query, page=1):
        game = self.target
        core, context = self.context()
        wanted = words(" ".join(CONFIG["search_words"].get(part, part) for part in re.split(r"[\s_-]+", query.lower())))
        store = self.steam(wanted) if page == 1 and wanted and (not game or core in STEAM_CORES) else []
        for result in store:
            result.context = context
        if game:
            systems = SYSTEMS.get(core, [])
        else:
            systems = dict.fromkeys(s for group in SYSTEMS.values() for s in group)
        found = []
        for system in systems:
            for name in self.names(system):
                have = words(name)
                if all(word in have for word in wanted):
                    region = next((i for i, tag in enumerate(PREFERRED) if tag in name), len(PREFERRED))
                    if system in UPRIGHT_IN_JAPAN and "(Japan" in name:
                        region = -1
                    title = words(name.split("(")[0])
                    found.append((title[:1] != wanted[:1], len(title) - len(wanted), region, len(name), name, system))
        found.sort()
        return store + [Result(self.name, name, f"{SERVER}/{urllib.parse.quote(system)}/Named_Boxarts/{urllib.parse.quote(name)}.png",
                       system, context=context)
                for *_, name, system in found[(page - 1) * PAGE:page * PAGE]]

    def files(self, url):
        _, context = self.context()
        parts = Path(urllib.parse.unquote(urllib.parse.urlparse(url).path)).parts
        name = f"steam-{parts[-2]}" if parts[-1].startswith("library_") else Path(parts[-1]).stem
        suffix = Path(parts[-1]).suffix
        return Result(self.name, name, url, context=context), [RemoteFile("cover", name + suffix)]

    def steam_cover(self, address):
        """Where the cover of a game really is: the newer ones have a folder of their own the address cannot tell."""
        appid = int(Path(urllib.parse.urlparse(address).path).parts[-2])
        ask = {"ids": [{"appid": appid}], "context": {"country_code": "US", "language": "english"},
               "data_request": {"include_assets": True}}
        answer = json.loads(self.session.text(STEAM_ITEMS + urllib.parse.quote(json.dumps(ask))))
        assets = answer["response"]["store_items"][0].get("assets", {})
        if "library_capsule_2x" not in assets:
            raise RuntimeError("Steam has no upright cover of this game")
        return STEAM_ASSETS + assets["asset_url_format"].replace("${FILENAME}", assets["library_capsule_2x"])

    def preview(self, result):
        """(the picture of a result in a local file or None, why not): for the side window. A thread fetches it."""
        suffix = Path(urllib.parse.urlparse(result.url).path).suffix
        target = module_cli.cache_dir("arcadia") / "previews" / (hashlib.sha1(result.url.encode()).hexdigest() + suffix)
        if target.is_file():
            return target, ""
        if result.url not in self.previews:
            self.previews[result.url] = ""
            threading.Thread(target=self.fetch_preview, args=(result, target), daemon=True).start()
        return None, self.previews[result.url]

    def fetch_preview(self, result, target):
        try:
            url, headers = self.resolve(result, None)
            self.session.download(url, target, headers)
        except (OSError, RuntimeError, ValueError, KeyError) as error:
            self.previews[result.url] = str(error)

    def resolve(self, result, file):
        if result.url.startswith(STEAM_COVER.split("{")[0]):
            return self.steam_cover(result.url), {}
        if result.url.startswith(SERVER):  # its cache keeps an old "not found" of some files for days
            return f"{result.url}?arcadia", {}
        return result.url, {}

    def destination(self, root, result, file):
        game = result.context.get("game")
        if not game:
            return super().destination(root, result, file)
        return COVERS / result.context["core"] / (Path(game).stem + Path(file.name).suffix)


SOURCE = Covers
