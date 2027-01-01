# bin/

Programs and libraries of the system. A program is an **executable** `bin/x.py`; a library is a `.py` that is not executable
(`module_ui.py`, `module_cli.py`, ...). The rule is the executable bit, nothing else is listed anywhere.

| Command | What it does |
|---|---|
| `dtop` | system monitor: cpu, gpu, mem, disks, net, processes |
| `deditor` | modal editor modeled on my Neovim setup: `deditor -i FILE [-i FILE...]` or `-i FOLDER` (Find Files there) |
| `dmenu` | app launcher |
| `arcadia` | library launcher (games, music, video) with gamepad support: `arcadia -i LIBRARY [-s SOURCES] [-r ROMSETS] [-C list.json]` |
| `dview` | opens files in the `frontend`, each in the core that reads its extension: `dview -i FILE\|FOLDER\|- [-n] [-j] [--core NAME]` (`-` reads paths from stdin: `find . -name '*.cbz' \| dview -i -`). the frontend opens once; a core that reads many files (the image viewer) gets them all, and Ctrl+L is the next content and Ctrl+J the previous one, changing run in the same window at the ends |
| `dexplorer` | 3-column file browser: `dexplorer -i FOLDER`, prints the chosen paths (`x=$(dexplorer -i .)`) |
| `dmixer` | volume mixer: each output device, each microphone, and each program playing or recording |
| `dbar` | status bar (clock, volume, temperatures) |
| `dmedia` | ffmpeg toolbox, needs a command: `probe`, `video` (one file or a folder), `rename`, `audio` (between audio formats) |
| `dfirejail` | run a game inside a firejail sandbox: `dfirejail -i GAME` |
| `dtrash` | the trash (freedesktop spec, no trash-cli needed): `put -i FILE`, `status`, `restore` (picker with preview), `empty`; one trash per disk |
| `dpackage`, `ddrive` | command-line utilities, no screen |

**Nothing runs on an implicit default.** What a program works on is always given with `-i` (`dexplorer -i .` for the
current folder); a program that needs it refuses to start without it (`module_cli.parse(required=...)`).

## Install and PATH

- **New machine:** `install.sh` copies every executable as `/usr/bin/x` (no extension) and every other file or folder
  (libraries, `deditor.json`, `sounds/`) with its own name.
- **This machine, straight from the repo:** `./link.sh` links each executable as `~/.local/bin/x` (already on the PATH), so
  edits in `bin/` are live. Run it again after adding a program.
- **Shell:** `dotfiles.sh` writes two plain aliases to `~/.bashrc`: `nvim` = `deditor` and `ranger` = `dexplorer`. They add nothing:
  same program, same flags, so `ranger -i .` and `nvim -i file` (no hidden default).

## The way of working: one place for everything

The whole project follows one idea: **a thing is decided in exactly one place, and every program asks for it.**
If the same decision appears in two files, one of them is wrong, or soon will be. Changing the look, a key or a
rule should be **one edit that changes everything**, never a hunt through the programs.

The test for any change: *"if I want this to be different everywhere, how many lines do I touch?"* The answer must be one.

### Examples (all of them were real inconsistencies that got fixed)

**A selected row.** It was drawn three ways: a gray bar in `dtop`, reverse video in `dexplorer`, bold reverse in
`arcadia` and the pickers. Now it is one function; every list calls it, so they cannot differ:

```python
# before: each program decided
c.put(y, x, line, module_ui.REVERSE)                  # dexplorer
c.put(y, x, line, module_ui.style("selected"))        # dtop
c.put(y, x, label, module_ui.REVERSE | module_ui.BOLD)       # arcadia

# after: module_ui.py decides, once
c.put(y, x, line, module_ui.highlight())              # everywhere
```

**A window.** `dtop` painted each panel in its own color. A window has one color and one shape, so `Canvas.box`
does not even accept a color anymore. Rounded corners everywhere is one line in `module_ui.py`:

```python
BORDER = ("╭", "╮", "╰", "╯", "─", "│")        # every window of every program changes
```

**A color.** No program says "red" or "green"; it says what the thing *is*. What `keyword` or `diff_add` looks like
is in `THEME`, and the editor, the previews and the pickers all read it:

```python
module_ui.style("diff_delete")        # not module_ui.style(module_ui.RED)
module_ui.style("keyword")            # LSP tokens, pygments tokens and the diff all map to roles in module_ui.py
```

**A required argument.** Five programs each had their own `if not args.input: die("needs -i ...")`, with five
different messages. Now it is a property of the flag, and the error is the same everywhere:

```python
args = module_cli.parse("3-column file browser.", "input", required=("input",))   # refuses to start without -i
root = module_cli.path(args.input, "dir")                                          # ~ expanded, checked, one message
```

**Reading the system.** `dbar` imported `dtop` just to reuse its temperature reader, and `arcadia` had its own copy
of the `/proc/<pid>/stat` parser. A program must never import another program: shared code goes to a module.

```python
import module_system                       # dtop, dbar and arcadia all read /proc through this
temp = module_system.read_temp(module_system.find_hwmon("k10temp"))
```

**Listing files.** Five programs each had an `os.listdir` or `os.walk` with its own sorting and ignored folders:

```python
import module_files
module_files.list_dir(path)                                  # folders first, then extension, then name
module_files.walk(".", hidden, ignore, limit=50000)                 # the editor's Find Files
module_files.natural_key                                     # file2 before file10, in arcadia
```

**A controller.** The game controller worked only in `arcadia`. Instead of adding it to each program, it went into
the one place every program already reads keys from, and all of them got it at once:

```python
k = c.key()          # "up", "enter", "esc"... from the keyboard OR a controller, in every program
```

**A key.** Navigation is the arrows (and Shift with them), defined once in `module_ui.NAV`; `module_modal.py` and `module_ui.Navigator` read it, so no
program has its own `if key == "left"` table, and the help texts write the keys with `module_ui.nav_hint`.

**A preview.** The editor's pickers and the file browser show files the same way, because the preview is a
component, not code inside either of them:

```python
module_ui.pick(c, "Find Files", names, preview=module_reader.read)          # deditor
module_ui.draw_lines(c, y, x, h, w, module_reader.read(path, limit=h))      # dexplorer
```

### The rules that come from it

1. **Before writing a helper, look for it.** `module_ui.py`, `module_cli.py`, `module_files.py`, `module_system.py`, `module_git.py`, `module_input.py`, `module_modal.py`.
2. **Two users means a module.** The second program that needs something moves it out; it does not copy it.
3. **A module has at least two consumers.** One user is not a reason to split a file (the language-server client stays in
   `deditor.py` until another program needs it).
4. **Programs never import programs.** They import modules.
5. **A program only holds what is its own:** the columns of `dexplorer`, the processes of `dtop`, the LSP of `deditor`,
   the emulator of `frontend`.
6. **Looks live in `module_ui.py`, flags and paths in `module_cli.py`.** No `curses`, no `argparse`, no ANSI escapes, no color names,
   no `BOLD`/`DIM` anywhere else: a program asks for a role. (`grep 'module_ui\.BOLD\|module_ui\.DIM\|module_ui\.RED' bin/*.py` must find nothing.)
7. **No implicit behavior.** A program never guesses what to work on: `-i` is always explicit (`dexplorer -i .`).
8. **Fix it at the source.** If a program looks wrong, the bug is in the shared piece, so the fix reaches all of them.
   (The resize bug of the pickers, the `$(dexplorer)` capture and the flicker were all fixed in `module_ui.py` once.)

## Golden rule

**Everything that draws to the screen goes through `module_ui.py`, and every flag goes through `module_cli.py`.** No script imports `curses` or `argparse` directly
or writes ANSI escapes. If a component is missing, it goes into `module_ui.py` so every program gets it.

**A program only has what is specific to it.** Anything a second program could use lives in a module (next section):
before writing a helper in a program, check if one already exists; if two programs need it, it moves out.

## Shared modules

| Module | What it holds | Used by |
|---|---|---|
| `module_ui.py` | drawing, the theme (colors), keys, lists, pickers, previews | every program with a screen |
| `module_reader.py` | what a file looks like: colored text, git diff, image or GIF | `dexplorer`, `deditor`, `dtrash` |
| `module_filetypes.py` | the file types of `arcadia.json`: core or runner, viewer or game | `arcadia`, covers |
| `module_cover.py` | the window beside a file: its cover or first page and its names | `arcadia`, the covers source |
| `module_cli.py` | flags, messages, running commands, paths, config files, sizes as text (`module_cli.human`) | every program |
| `module_modal.py` | normal / insert mode, counts, commands | `dexplorer`, `dtop`, `arcadia`, `deditor` |
| `module_input.py` | game controllers (evdev) → actions → keys | `module_ui.py` (all screens), `arcadia` |
| `module_files.py` | list a folder, walk a tree, natural sort, sizes, permissions, ignored folders | `dexplorer`, `deditor`, `arcadia`, `dmedia`, `dmenu`, `dtrash` |
| `module_system.py` | `/proc` and `/sys`: cpu, memory, disks, mount points, network, temperatures, processes, GPU | `dtop`, `dbar`, `arcadia`, `dtrash` |
| `module_git.py` | repository root, status, diff, committed text | `deditor`, `module_reader.py` (diff preview) |

```python
import module_ui

def main(c):                      # c is a module_ui.Canvas
    while True:
        c.clear()
        h, w = c.size()
        c.box(0, 0, h, w, "title", right="right side")
        c.gauge(1, 2, w - 4, "CPU", 42, "48°C")
        c.refresh()
        if c.key() == "esc":  # a real program quits with :q, through module_modal.py
            return

module_ui.run(main)                      # raw=True for editors, tty=True if stdout is captured
```

## What `module_ui.py` provides

| Component | Use |
|---|---|
| `module_ui.run(main, raw, tty, pads)` | starts curses, colors and keys; calls `main(canvas)`. `tty=True`: draws on the terminal even if stdout is captured. `pads=False`: the program reads the controllers itself |
| `Canvas.put / fill / clear / refresh / size / cursor` | clipped drawing (never overflows the screen) |
| `Canvas.key(timeout)` | normalized key: `"a"`, `"up"`, `"enter"`, `"esc"`, `"ctrl-r"`, ... from the keyboard **or a controller**; `None` on timeout |
| `Canvas.box` | the window: shape and color are set once (`BORDER`, roles `window` / `window_title`); title, footer and right-hand text sit on the bottom border |
| `Canvas.bar / gauge` | the one progress bar (`▮▮▮---`, green, yellow from 50%, red from 75%) / `RAM ▮▮▮--- 35% 5.5GiB` line |
| `Canvas.header` | three-zone status line (left, center, right) |
| `Canvas.toast / status / suspend` | temporary message / last row / drop to the shell and come back |
| `ListView` | list with a cursor: vertical (`draw`, `apply`, `handle`), or `horizontal=True` for tabs on one row |
| `Input`, `prompt`, `confirm` | one-line text, `:`/`/` on the last row, yes/no |
| `pick(..., preview=)` | modal picker with search (fuzzy or filter): input window and list; `preview(value)` adds a pane on the right |
| `around`, `draw_lines` | the lines around a position; and the drawing of previews (`module_reader` reads the files) |
| `Canvas.image`, `Picture` | an image fit in a rectangle, by the kitty graphics protocol (`dterm`; PNG only in kitty); `module_reader.read` of an image returns a `Picture`; `module_cover` draws covers with `Canvas.image` itself |
| `syntax_spans` | base syntax colors (pygments, optional) for any file |
| `Navigator` | the **single** navigation key table (below) |
| `style(role)`, `highlight()` | the theme: an attribute for a role; the one look of a selected row |
| `usage_color`, `temp_color`, `label_role`, `human`, `spark`, `clip`, `fuzzy` | colors by value, formatting |

## Theme (`module_ui.py`)

**`module_ui.py` is the only file that picks a color or a shape.** Everywhere else asks for a *role* by name
(`module_ui.style("keyword")`, `module_ui.highlight()`, `c.box(...)`) and never for a color. To restyle everything, edit `module_ui.py`:

| What | Where |
|---|---|
| the palette, the only colors of the project | `palette.json`, read by `module_ui.py`, `dterm` and `dcompositor` (the last two embed it: build them again); applied exactly when the terminal allows, else the nearest of 256 colors |
| which color is which role | `THEME` (`keyword`, `string`, `error`, `diff_add`, `window`, `folder`, ...) |
| what the language server calls a keyword, a type... | `LSP_TOKENS` (token type → role) |
| what pygments calls a keyword, a string... | `SYNTAX` (token type prefix → role) |
| the border of every window | `BORDER` (`┌ ┐ └ ┘`; rounded: `╭ ╮ ╰ ╯`) |
| the look of a selected row, in every list | `highlight()`: dark text on a light bar |

A role is a color **and maybe a weight**: `"alert"` is bold (a message, a question), `"bold"` is plain text emphasized.
**There is no gray and no faded text**: `"dim"`, `"muted"`, `"caption"` and `"comment"` are the plain white. The
terminal's "dim" is not used, because it makes up a shade that is not in the palette. **No program uses `BOLD`, `DIM` or a color directly**:
it asks for the role (`module_ui.style("caption")`, `module_ui.style(role, bold=True)`).

Programs call `module_ui.style(role)`; `online=True` puts it on the cursor line's background. A role that is not in
`THEME` is an error, so a typo is caught at once.

| Role | Used for |
|---|---|
| `window`, `window_title`, `window_text` | the border of every window; its name (brighter); the plain text on it (position, the count you type) |
| `caption`, `alert`, `success`, `muted`, `bold`, `dim` | help and totals; messages and questions; something running; secondary text; emphasis; less important text (same color) |
| `low` / `mid` / `high`, `good` / `warn` / `bad`, `error` / `warning` / `info` / `hint` | a level by percentage or temperature (`usage_color`, `temp_color`); classes; diagnostics (`module_ui.style(diagnostic.severity)`) |
| `folder`, `executable` | folders, runnable files |
| `diff_*`, `keyword`, `string`, `function`, ... | git diffs and code |

## Controllers (`module_input.py`)

`module_ui.Canvas.key()` also returns what a controller does, so **every program that draws through `ui` answers to one**,
with no code of its own: d-pad / stick → up / down / left / right, `A` / Start → `Enter`, `B` → `Esc`, triggers → `PgUp` / `PgDn`.
It needs read access to `/dev/input` (the `input` group). `arcadia` reads the pads itself (more actions, button
mapping) through the same `module_input.Gamepads`.

## Standard flags (`module_cli.py`)

Every tool gets its flags from `module_cli.py`, never from its own `argparse` setup, so a flag always means the same thing.

```python
import module_cli

args = module_cli.parse("What it does.", "input", "dry-run", "verbose", many=("input",))
```

| Flag | Meaning |
|---|---|
| `-i` `--input` | input file or folder (`many=` lets it repeat) |
| `-o` `--output` | output file or folder |
| `-c` `--config` | config file |
| `-v` `--verbose` / `-q` `--quiet` | more / only errors (exclusive) |
| `-n` `--dry-run` | show, change nothing |
| `-f` `--force` | overwrite, skip confirmations |
| `-y` `--yes` | answer yes |
| `-j` `--json` | machine readable output |
| `-C` `--compare` | compare against a list |

`required=("input",)` makes a flag mandatory: the program refuses to start without it. Custom flags go through `Parser.add` and cannot reuse a standard short flag. Paths: `module_cli.path(value, "dir"|"file"|"any")` expands `~` and checks it, with one error message for all. Entry point: `module_cli.entry(main)` (quiet Ctrl-C). Config: `module_cli.config_dir(app)`, `module_cli.cache_dir(app)`, `module_cli.read_json`, `module_cli.load_json`, `module_cli.save_json` (atomic). Output helpers: `module_cli.info`, `module_cli.debug`, `module_cli.warn`, `module_cli.die`, `module_cli.show`. Running programs: `module_cli.need(tool)` (stops if missing), `module_cli.run(command, dry_run)` (runs it, or only shows it with `-n`) and `module_cli.capture(command)` (quiet, returns `(code, stdout)`).

## Standard keys (defined in `module_ui.NAV`)

| Action | Keys |
|---|---|
| up / down / left / right | the arrows |
| shift-up / shift-down / shift-left / shift-right | Shift with the keys above (built from them: a letter gives its capital) |

To use other keys, add them to `module_ui.NAV` (`"left": ("j", "left")`): every program follows and the help texts show
the first key of each. Keep the arrow name in the list, which is also what the d-pad gives. A letter in `NAV` takes the
place of a program command on the same letter.
| confirm / cancel | `Enter` / `Esc` |
| command line | `:` then `Enter` (`Esc` cancels) |
| quit | `:q` (`q` alone does nothing) |
| filter / search | `/` |

While a text field is active (`pick` search, `Input`), letters type: `Ctrl-P` / `Ctrl-N` go up and down.
Everywhere else, the table above applies to **every** program.

## Program keys

Besides the standard keys, each program has its own. `arcadia` and `dtop` show theirs on the bottom border of the main window.

**`arcadia`** (the list window; everything is on the border: `name ─ help ─── 55 ─ 1/60`)

Every file type lives in `bin/arcadia.json`, so arcadia itself knows none of them. Under `filetypes`, each
extension says how it opens (`run`, one of the `runners`, plus its `core` or `mode`), the shape of its cover
(`shape`), where the game keeps its own name inside the file (`header`: pairs of offset and length, shown under
the title) and where else a picture comes from (`cover`: `first-page`, for a `.cbz`).
`viewer` marks a type that is read or watched, not played. Where `i` searches a cover is in `bin/covers.json`: the servers, the consoles each one serves and the
`search_words` that expand short names (`sf`, `kof`).

| Key | Does |
|---|---|
| `↑` `↓` / `N` + `↑` `↓` | move / jump N items (`55` then `↓`) |
| `←` / `→` | back to the parent folder / into the selected folder |
| `Tab` / `Shift-Tab`, `[` `]`, `Shift` + `←` `→` | change tab |
| `r` | rename the file: the keyboard window opens with its whole name (the cover follows) |
| `d` / `D` | delete the file / the whole folder (to the trash) |
| `Enter` | open the file (folders are walked with the arrows only); with a file in hand, move it there |
| `M` | pick the file up: walk to a folder, in any tab, and `Enter` moves it into the selected folder (or the shown one); `Esc` cancels |
| `x` / `X` | close the game / close all |
| `/` | search (the border becomes the search field) |
| `Esc`, `Backspace` | back |
| `o` / `O` | game options / global options |
| `m` / `c` | sound / controller |
| `:q` | quit |

A file opens in the core of its extension. PlayStation discs are `.chd` files named `.ps1` or `.ps2`, after the console.

A running game shows on the right of the border as `▶ 2  1/60` (games open, position). With a controller, `Home` or `Select+Start` closes the game. The help is cut with `…` when the terminal is narrow (it needs about 170 columns).

In `dterm`, a selected game or image has a window on the right with its picture, and a game its name in capitals under it.
Covers live in `system-install/bin/covers/<console>/`, next to `sounds/`, named like the game: nothing is written in the
library. `i` searches the cover of the selected game in the `covers` source, which shows each picture before it is chosen.
Each console takes them from one place and shows them in one shape (the Japanese box for SNES and N64, which stands
upright; a picture too far from that shape is not shown): libretro box art, and the 600x900 covers of Steam for Switch,
PS4 and 360 (only games sold there). No key is needed.

Every tab is a tree of folders in the one list window, named on its border (`roms/nintendo-64`): `→` goes into a folder,
`←` comes back. `all/` lists every file of the tab at once; `sources` is the `-s` folder, read like any other tab, where `s` searches a source and downloads into its folder. The `-r` folder holds the romsets the `minerva` source copies from and is never a tab.
Every folder and file on disk is listed, empty folders too; `Enter` on a file arcadia cannot open shows its path. A search (`/`) looks
in everything below the current folder. With a controller, the d-pad walks the tree and `LB` / `RB` change the tab.

**`dexplorer`** (three columns: the parent folder, the current one, and a preview of what is selected)

| Key | Does |
|---|---|
| `↑` `↓` / `N` + `↑` `↓` | up / down / jump N items |
| `←` / `→` | go to the parent folder / enter the selected folder |
| `Space` | mark or unmark (several can be marked) |
| `Enter` | finish: prints the marked paths, or the selected one if nothing is marked |
| `:q` | finish: prints the current folder |

Each row shows its weight on the right (folders show none). The bottom border of the middle window has the path on the
left and, on the right, the permissions of the selected item, its position and the weight of the files in the folder:
`-rwxr-xr-x  9/24  180KiB`. Runnable files are green. The preview is a colored file or the list of a folder.
The output is meant to be captured (`files=$(dexplorer -i .)`): the screen is drawn on the terminal, the paths go to stdout.

**`dmixer`** (two tabs, Output and Input: the devices on top, the programs using them below)

| Key | Does |
|---|---|
| `↑` `↓` | select a device or a program |
| `←` / `→` | volume down / up 1%, at most 150% (`25` then `→` = up 25%) |
| `Shift` + `←` / `→` | down / up 10% |
| `m` | mute or unmute |
| `Enter` | make the selected device the default (`●`) |
| `Tab` | Output / Input |
| `:q` | quit |

**`dtop`** (the processes window)

| Key | Does |
|---|---|
| `t` | terminate (SIGTERM) |
| `x`, `Delete` | kill (SIGKILL) |
| `/` | filter (`Esc` clears it) |
| `c` / `m` | sort by cpu / memory |
| `:q` | quit |

## Vim mode (`module_modal.py`)

One module for the normal/insert modes, so changing a key or a behavior is done in **one** place. It reads the
navigation from `module_ui.NAV` (through `module_ui.Navigator`) and never draws anything. `dexplorer`, `dtop`, `arcadia` and
`deditor` all take their keys from it.

```python
import module_modal

vim = module_modal.Modal(allow=("up", "down"), commands=("dd", " e"), insert_keys=("/",))
event = vim.feed(c.key())                      # None while waiting for the rest of a command (" " of " e")
```

| `event.kind` | `event.value` |
|---|---|
| `move` | `up` `down` `left` `right` (the `module_ui.NAV` names); `event.count` repeats it: `55` then `↓` = 55 down |
| `mode` | `normal`, `insert` or `visual` (already switched) |
| `text` | a printable character typed in insert mode |
| `command` | the line typed after `:` (`q`, `wq`); the ones that quit are in `module_modal.QUIT` |
| `key` | everything else: `x`, `enter`, `esc`, or a whole command (`dd`, ` e`) |

| Option | Meaning |
|---|---|
| `allow` | the moves this program has (`None` = all). One it does not have is not swallowed: it arrives as a `key` |
| `insert_keys` | keys that enter insert mode (`/` for a search field, none if the program has no text entry) |
| `commands` | the program's multi-key commands; the whole sequence comes back as one `key` event |
| `counts` | digits in normal mode are a repeat count for the next move (default on) |
| `tap_insert` | a key that enters insert mode when tapped alone but still starts commands (Space in `deditor`); give `vim.wait` to `c.key()` and call `vim.timeout()` when it returns `None` |

- **Normal:** letters navigate and are never typed.
- **Visual** (only with `visual=("v", "V")`, today `deditor`): `v` selects characters, `V` whole lines; arrows,
  counts and searches stretch the selection, `o` jumps to its other end, `y` copies, `d`/`x` cut, `c` replaces it with what
  is typed, `p` with what was copied, `:` acts on its lines (`:'<,'>s/a/b/`, `:'<,'>!sort`); `v`, `V` or `Esc` leave.
- **Insert:** letters type; only `Ctrl-P` / `Ctrl-N` still navigate; `Esc` goes back to normal.
- In a list program, insert mode is the search/filter field (`dtop`, `arcadia`).
- `python3 module_modal.py` runs a small demo.

## Editor config (`deditor.json`)

`deditor` reads formatters (run on save), language servers and `ignore` (the folders Find Files skips) from a JSON file, in the same shape as the Neovim
`configs.lua`. Looked up in: `-c FILE`, `~/.config/deditor/config.json`, then `deditor.json` next to the script.

```json
{
  "filetypes":  { "h": "c", "py": "python" },
  "formatters": { "python": "black --quiet -" },
  "lsps":       { "c": ["clangd"], "sh": ["bash-language-server", "start"] }
}
```

Nothing about file types is in the code. `filetypes` maps a file name or extension (no dot) to a filetype, as in
Neovim; a file that is not listed uses its extension as the filetype. `formatters` and `lsps` are keyed by filetype,
and the filetype is also the languageId sent to the server. `%:p` in a formatter is the file path. A server is
started on demand, one process per command, and only if it is installed. The root is the git folder. The LSP client
lives inside `deditor.py`: diagnostics (as text at the end of the line), hover, go to definition, and **semantic
colors** (types, functions, macros... from the server). Under them there is a base syntax color from pygments, so a
language whose server has no semantic tokens (pyright, bash) is colored too. The pickers (Find Files, Git Status,
Definitions, Diagnostics) show a preview pane: the file, the git diff or the code around the position.

**Modes.** `Esc` is normal mode; tapping `Space` alone enters insert mode (that is why `Space` is also the leader of
the commands below). In normal mode letters never type; the arrows move and a number before a move repeats it (`55` then `↓`).

| Normal | Does |
|---|---|
| `x` | delete the character |
| `dd` / `yy` | delete / copy the line (copies go to the system clipboard through `wl-copy`) |
| `p` / `P` | paste after / before |
| `u` / `Ctrl-R` | undo / redo |
| `^` | first non-blank character of the line |
| `/` `?` | search a regex forwards / backwards (`Ctrl-P` / `Ctrl-N` recall older ones) |
| `n` `N` | next / previous match |
| `:` | command line (below) |

| Leader (`␣` = Space) | Does |
|---|---|
| `␣e` | find files (hidden ones too; the folders in `ignore` of the config, such as `.git` and `.cache`, are skipped), with a preview |
| `␣b` | the open buffers (`+` marks unsaved changes), with a preview |
| `␣tg` | git status (preview is the diff) |
| `␣tf` | a shell (comes back when it exits) |
| `␣q` | close the buffer |
| `␣h` | hover |
| `␣df` | go to definition |
| `␣dg` | list diagnostics |
| `␣gh` / `␣gr` | preview / reset the git hunk |

| Command line | Does |
|---|---|
| `:w [name]`, `:wq` / `:x` | write (formatters run on save), write and quit |
| `:q`, `:q!`, `:qa` | quit (`!` drops unsaved changes) |
| `:e FILE`, `:bd`, `:bn` / `:bp` | open, close, next / previous buffer |
| `:wa`, `:wqa` | write every changed buffer (and quit) |
| `:N`, `:$`, `:.+5` | go to a line |
| `:s/a/b/` | replace in the line; flags `g` (all), `i` / `I` (case), `n` (only count) |
| `:%s/a/b/g` | the same in the whole file; `:3,8s/...` in a range |
| `:g/x/d`, `:v/x/d` | delete the lines that match / do not match (also `y` and `s`) |
| `:d`, `:y` | delete / copy the lines of a range |
| `:sort`, `:sort!`, `:sort u`, `:sort n` | sort (reversed, without repeats, by number) |
| `:!cmd` | run a command and show what it prints |
| `:%!cmd` | filter the file through it (`:%!sort`, `:%!jq .`) |
| `:noh` | hide the search highlight |

Patterns are **Python regex** (not Vim's): groups are `(...)`, alternatives `a|b`, repetitions `+ ? {2,3}`; `\<` `\>`
are word edges. In the replacement, `&` is the whole match, `\1` a group, `\r` a new line. A pattern without
capital letters ignores case. There is no `c` (confirm) flag.

In insert mode: `Enter` keeps the indentation, `Tab` writes 8 spaces, `Ctrl-V` types the next key literally.

## Command-line programs

No screen, same flags (`module_cli.py`), nothing implicit. `-n` shows what would happen and changes nothing.

| Program | Use |
|---|---|
| `dtrash put -i FILE [-i FILE...]` | move files to the trash (a trash per disk, nothing copied between disks) |
| `dtrash status` | date, size and origin of everything in every trash |
| `dtrash restore [-f]` | pick an item (with a preview) and put it back; `-f` replaces what is there |
| `dtrash empty` | delete everything in every trash |
| `dmedia probe -i FILE [-j]` | list the streams of a file, with the index to use in `video` |
| `dmedia video -i IN -o OUT [-V N] [-A N] [-S N] [--crf N]` | re-encode a file, or every video of a folder, keeping only the chosen tracks (defaults: libx265, libopus 64k, subtitles copied) |
| `dmedia rename -i DIR --name NAME` | `Show - 5.mkv` → `NAME-005.mkv` and set the mkv title |
| `dmedia audio -i IN [--from EXT[,EXT]] [--to EXT] [--keep]` | convert music (default `.ogg`); the original is deleted only after it worked, unless `--keep` |
| `dfirejail -i GAME [--net] [--writable] [--keep PATH] [-- ARGS]` | run a game in a firejail sandbox: no network, read-only folder, no root; `GAME` is a folder, an executable, or a name searched in `~/Downloads`; `.exe` runs through wine |
| `dpackage MANAGER ACTION [PACKAGE...]` | one command for `apt`, `pacman`, `nix`, `flatpak` or `all`; actions `install` `uninstall` `search` `list` `upgrade` `update` |
| `ddrive COMMAND REMOTE STORAGE` | `status` `pull` `push` (rclone sync with filters) and `lock` / `unlock` (the restricted folder); uses `sudo` |

## What the programs need

Only Python 3 (with `curses`) is required. Everything else is needed by one program, or optional:

| Needs | For |
|---|---|
| `pygments` (optional) | the base syntax colors of `deditor` and of the previews; without it only the language server colors show |
| language servers (optional) | `clangd`, `zls`, `pyright-langserver`, `lua-language-server`, `typescript-language-server`, `bash-language-server`, `vscode-*-language-server`; each starts only if installed |
| `wl-clipboard` | copy and paste in `deditor` |
| `git` | git status, hunks and diffs in `deditor`, `module_ui.py` |
| `ffmpeg`, `ffprobe`, `mkvpropedit` | `dmedia` |
| `firejail`, `wine` | `dfirejail` |
| `rclone` | `ddrive` |
| `wpctl` | the volume in `dbar` |
| `pactl` | `dmixer` |
| `nvidia-smi` (optional) | the GPU in `dtop` and `dbar` |
| `mpv`, `gamescope`, `pw-play` or `paplay` | `arcadia` (video, music, sounds) |
| read access to `/dev/input` (group `input`) | controllers |

## Where things are stored

| Path | What |
|---|---|
| `~/.config/deditor/config.json` | `deditor` config; without it, `deditor.json` next to the program |
| `~/.config/arcadia/config.json` | `arcadia` options and the button mapping of each controller |
| `~/.config/arcadia/sounds/NAME.wav` | your own sounds, instead of `bin/sounds/` |
| `~/.cache/arcadia/` | the logs of the games `arcadia` ran |
| `~/.local/share/Trash/`, `<disk>/.Trash-<uid>/` | `dtrash` (the same folders file managers use) |
| `~/.sandbox/wine/` | the wine prefix of `dfirejail` |
| `~/.local/bin/x` | the links `link.sh` makes |

## TODO

- [ ] **Standardize action keys** (today only navigation is shared):
  - `Esc` only cancels/goes back (quit is already `:q` everywhere);
  - `t` terminate and `x` kill (dtop): define the equivalent in dexplorer (delete?) and deditor;
  - mark/select is always `Space` where it makes sense (dexplorer); in deditor `Space` is insert/leader;
  - sort, filter and reverse use the same letters in every list (`/`, `r`, `s`?).
- [ ] Move what is still `deditor`-specific into `module_ui.py`: wrapped scrolling with `scrolloff`
      (becomes a `TextView` component also usable for the `dexplorer` preview, which today shows the first lines only).
- [ ] Apply `Navigator` to all of the `deditor` content (today it only uses `Navigator.lookup`
      for cursor movement; operators like `dw`, `d$` and counts like `3j` do not exist yet).
- [ ] Configurable keys: read `NAV` from a file (`~/.config/dtools/keys`) instead of hardcoding it.
- [ ] `deditor`: splits, LSP completion / rename / references, a way back after go to definition.
- [ ] `dtop`: AMD/Intel GPU support (today NVIDIA only, via `nvidia-smi`).
- [ ] `deditor`: move the status message (`self.msg`) to `c.toast`, like the other programs.
- [ ] Controllers: share the button mapping saved by `arcadia` (`~/.config/arcadia/config.json`) with the other programs.
- [ ] `dexplorer -i FILE`: open the folder with the file selected (today it must be a folder).
- [ ] `lsp.py`: take the language-server client out of `deditor.py` (it only pays off if a second program uses it).
- [ ] Decide what to do with `dbar` now that `dtop` shows the same status line.
