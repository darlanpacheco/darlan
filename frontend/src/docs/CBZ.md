## Core
`src/cores/file-cbz`, written for this project (no emulator or third-party code behind it), reads `.cbz` files only.
A comic is a zip whose `.png`, `.jpg` and `.jpeg` entries are the pages. The frontend has no reader of its own: this
core is the reader.

## Source
Nothing was ported. The zip reader follows APPNOTE and the inflate step uses Zig's standard library (`archive/zip.zig`). The behavior (buttons, fit, zoom, repeat) and the picture decoders (PNG, JPEG, WebP) are the shared viewer of `VIEWER.md` (`src/libs/viewer`): read it before changing anything here, because what the viewer does, this core does.

## What it does
- **Zip.** Reads the central directory of the file the frontend maps (stored and deflate, no zip64, no encryption).
  Pages are the picture entries whose file name does not start with a dot, sorted by name with numbers in natural
  order (`2` before `10`).
- **Pictures.** The shared decoders of `VIEWER.md` (PNG, JPEG, WebP).

## Video, input and zoom
The same as every viewer core, in one place: `VIEWER.md`.

## Cut
Every other archive format (`.cbr`, `.cb7`), and double-page detection. The rest is in `VIEWER.md`. Several `.cbz` in one run are read one after the other, as one long book.

## Files and input
- **`.save`** (`~/.config/frontend/saves/file-cbz/<game>.save`): none: the core has no save (size 0). The page and the zoom are not kept.
- **System file** (`~/.config/frontend/system/file-cbz/`): none.
- **Cache** (`~/.config/frontend/cache/file-cbz`): none.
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
