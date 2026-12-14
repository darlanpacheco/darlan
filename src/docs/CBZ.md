## Core
`src/cores/file-cbz`, written for this project (no emulator or third-party code behind it), reads `.cbz` files only.
A comic is a zip whose `.png`, `.jpg` and `.jpeg` entries are the pages. The frontend has no reader of its own: this
core is the reader.

## Source
Nothing was ported. The decoders follow the public formats: zip (APPNOTE), PNG (RFC 2083) and JPEG (ITU-T T.81).
The inflate step uses Zig's standard library.

## What it does
- **Zip.** Reads the central directory of the file the frontend maps (stored and deflate, no zip64, no encryption).
  Pages are the picture entries whose file name does not start with a dot, sorted by name with numbers in natural
  order (`2` before `10`).
- **PNG.** Every color type and bit depth, all five filters, palette and `tRNS` for palettes. Transparency is
  blended over white. Interlaced files are not read.
- **JPEG.** Baseline and progressive, 8 bits, grayscale and YCbCr, any subsampling, restart markers. Chroma is
  upsampled by repeating samples (nearest), not smoothed. CMYK and arithmetic coding are not read.
- A page that cannot be decoded is shown as a black screen; the next page still works.

## Video
Fixed 1920x1080 at 60 fps, 16:9, XRGB8888, black background. No audio and no save.
- A page taller than wide fits the width and scrolls. Any other page fits whole, centered.
- Pages are resampled once, when they open (triangle filter: bilinear going up, area-weighted going down). A page
  is limited to 24000 rows after scaling.
- The frame is only redrawn when the page or the scroll changes.

## Input
Core button mask: Right is the next page, Left the previous one (on press, nothing happens past either end); Down and
Up scroll while held, 1350 pixels per second of the 1080-line frame. R zooms in and L zooms out while held; L2 and R2
move the page left and right while held (when the page is wider than the frame). Esc closes the frontend.

## Zoom
Continuous while R or L is held: 0.8% per frame, about 1.6x per second. It goes from 0.4x to 3x of the fit (black bars
on both sides when the page is narrower than the frame). While the zoom changes the core scales the picture it already
has on screen (nearest sample, fast); 10 frames after the buttons are released it resamples the page from the decoded
picture (kept in memory while the page is open) at the final zoom. The zoom stays centered on what is on screen, stays
when the page changes and resets when the file opens. A page is limited to 8192 columns and 24000 rows after scaling.

## Cut
Options, bookmarks and reading position, two-page spreads, right-to-left reading, double-page detection,
folders (one file per run) and every other archive format.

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
