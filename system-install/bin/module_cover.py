"""The window of what is selected: which picture it shows and what is written under it.

arcadia.json says, for each file type, where its picture comes from, its shape and where the game keeps its name."""
import module_reader
import module_ui
from module_filetypes import BIN, CONFIG, console, is_game, type_of

COVERS = BIN / "covers"
TITLE_ROWS = 3  # under the picture: a blank one, the name of the file and the name inside it
PERCENT = 35  # of the window, for the picture


def shape(path):
    return type_of(path).get("shape", CONFIG["shape"])


def fits(picture, wanted):
    width, height = module_ui.image_size(picture) or (0, 0)
    return height > 0 and abs(width / height / wanted - 1) <= CONFIG["shape_slack"]


def find(path):
    """The picture of a file: an image is its own; a game has the one in the covers folder."""
    if not is_game(path):
        if type_of(path).get("cover") == "first-page":
            return module_reader.first_page(path)
        return path if module_ui.is_image(path) and module_ui.can_show_image(path) else None
    candidates = [COVERS / console(path) / (path.stem + extension) for extension in module_ui.IMAGE_EXTENSIONS]
    found = [p for p in candidates if module_ui.can_show_image(p) and p.is_file() and fits(p, shape(path))]
    return max(found, key=lambda p: p.stat().st_mtime) if found else None  # the one chosen last


def panel(path):
    """(picture or None, shape, text without a picture, title, name inside) of a file; None when there is no window."""
    picture = find(path)
    if not picture and not is_game(path):
        return None
    inside = module_reader.header_name(path, type_of(path).get("header", []))
    title = path.stem.replace("-", " ").upper()
    return picture, shape(path) if is_game(path) else None, "No cover: i searches one", title, inside


def preview(source, result):
    """The panel of a result of a cover search, shown before it is chosen."""
    picture, error = source.preview(result)
    if not picture:
        return None, None, error or "Loading…", result.title
    wanted = shape(source.target) if source.target else None
    if wanted and not fits(picture, wanted):
        return picture, None, "", "OFF SHAPE: IT WOULD NOT BE SHOWN"
    return picture, wanted, "", result.title


def rename(source, target):
    """The cover goes by the name of its game."""
    cover = find(source) if is_game(source) else None
    if cover:
        cover.rename(cover.with_stem(target.stem))


def draw(c, x, width, top, rows, picture, wanted, missing, title, inside=""):
    c.box(top - 1, x, rows + 3, width)
    used = 1
    if picture:
        used = c.image(top, x + 1, rows - TITLE_ROWS, width - 2, picture, wanted)
    else:
        c.put(top, x + 2, module_ui.clip(missing, width - 4))
    title = module_ui.clip(title, width - 4)
    c.put(top + used + 1, x + (width - len(title)) // 2, title, module_ui.style("bold"))
    inside = module_ui.clip(inside, width - 4)  # the name the game itself carries
    c.put(top + used + 2, x + (width - len(inside)) // 2, inside, module_ui.style("dim"))
