## Core
Three cores, one per kind of file, written for this project (no emulator or third-party code behind them): `src/cores/file-png`
(`.png`), `src/cores/file-jpg` (`.jpg` and `.jpeg`, the same format under two names) and `src/cores/file-webp` (`.webp`). Their
`core.zig` differ only in `name` and `extension`; this document covers the three. The frontend gives it the whole list of a run (see "Core API" in `INFRASTRUCTURE.md`, `core_load_many`), and the arrows
move between the images. A single file works too: `core_load` is a list of one. The ren'py games ship WebP files named `.png`, so the
format is picked by the first bytes, not by the extension (every image core has all the decoders; the extension only says which files the frontend sends to which core).

## Source
Nothing was ported. The behavior and the decoders are the shared viewer of `VIEWER.md` (`src/libs/viewer`); this core only
says which files it reads (one page per file). Read `VIEWER.md` for the buttons, the fit, the zoom, the repeat and the decoders.

## What it does
- **Files.** `core_load_many(items, count)` receives the bytes of every file, mapped by the frontend, in the order the
  frontend was given (`--list`). The bytes stay valid until `core_unload`; the core decodes one image at a time, when it opens.
- **Pictures.** The shared decoders of `VIEWER.md` (PNG, JPEG, WebP).


## Video, input and zoom
The same as every viewer core, in one place: `VIEWER.md`.

## Cut
What the viewer does not do is in `VIEWER.md`. Here: nothing more.

## Layout
`core.zig` only, in each of the three folders. There is no `cpu/` or `platforms/` folder: the core has no code that depends on the host. Everything else is in `src/libs/viewer`.

## Files and input
- **`.save`** (`~/.config/frontend/saves/file-<png|jpg|webp>/<game>.save`): none: the core has no save (size 0).
- **System file** (`~/.config/frontend/system/file-<png|jpg|webp>/`): none.
- **Cache** (`~/.config/frontend/cache/file-<png|jpg|webp>`): none.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`). Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| RIGHT | NEXT-PAGE |
| LEFT | PREVIOUS-PAGE |
| DOWN | SCROLL-DOWN |
| UP | SCROLL-UP |
| R | ZOOM-IN |
| L | ZOOM-OUT |
| R2 | SCROLL-RIGHT |
| L2 | SCROLL-LEFT |

## TODO
- TODO: WebP animation (`ANIM`/`ANMF`) and key frames only for VP8: an animated file shows nothing. Not done now because no extracted game uses it. To close: read `ANMF` frames in `webp.zig` and show the first one.
- TODO: `vp8_tables.zig` was copied from the tables of libwebp 1.x, not typed from the RFC. To close: cross-check it against RFC 6386 section 13 and 14 if the licence of the copy matters. Today 144 synthetic files (sizes 1x1 to 130x131, quality 30 to 100, segments, filters, lossy alpha) and 150 real files match PIL pixel by pixel.
- TODO: `checker.py -c file-png` (and jpg, webp) asks for `cpu/` and `platforms/` folders. Not done now because the core has no host-dependent code and no other Zig core has these folders yet. To close: decide whether an empty folder is required.
- TODO: run the core through Arcadia (`mangohud <frontend> --core builds/linux/cores/file-png.so`), as "Finishing a core" asks. Not done now because it opens a window. To close: run `dview -i <folder of images>` and check the pictures, the arrows and Ctrl+L.
- TODO: the core is picked by `dview` (`bin/dview.py` reads `core_get_info` of every `.so` and keeps a cache). Not done in the frontend because the frontend only maps one file to one core. To close: move the extension table into the frontend (`--list` without `--core`) and delete the table of `dview`.
- TODO: switching to a run that uses another core in the same window (`--runs`) was only run by hand with `.sfc`. Not done for cores with their own Vulkan device: the frontend refuses them unless they are the first run. To close: let `stop()` and `start()` rebuild the Vulkan device, then test with the Switch core.
- TODO: `nintendo-switch.so` fails to load Broforce (`aes_util.cpp:97 EVP_CipherInit_ex2`, `Failed to load ROM (Error 12)`). This core was not changed by the image viewer (the `.so` is older than every file of the viewer); a commit from another session changed its Vulkan path. To close: run Broforce through Arcadia and compare with a run through `dview`.
- TODO: a terminal core (an Alacritty replacement) was only investigated: JetBrainsMono is in `/usr/share/fonts/TTF`, the rasteriser is `src/include/plutovg/plutovg-stb-truetype.h`, and the core API has no text keyboard input yet. To close: add a text input call to the core API, then write the core.
