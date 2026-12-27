# Viewer
`src/libs/viewer`, written for this project (no emulator or third-party code behind it), is the one place where every core that
shows files (`file-png`, `file-jpg`, `file-webp`, `file-cbz`, and the video core when it exists) gets its behavior: the core API, the buttons, the
navigation, the fit, the zoom, the repeat and the decoders. A core of this kind has no behavior of its own: to change something
for all of them, or to add a feature to all of them, change it here and nowhere else.

## Files
```
src/libs/viewer/
  viewer.zig     the whole core API (every core_* export), the buttons, the navigation, the fit, the zoom, the drawing
  repeat.zig     hold to repeat: the delay and the interval (also a module of the frontend, for Ctrl+L and Ctrl+J)
  decode/        png, jpeg, webp (VP8L, VP8, ALPH), scale (nearest sample), memory (allocation), image (picks the decoder by the first bytes)
src/cores/file-png|jpg|webp/core.zig  23 lines each: the name, the extensions, a page is a file (one core per kind of file)
src/cores/file-cbz/core.zig          48 lines: the name, the extension, a page is a picture of a zip (`archive/zip.zig` reads the zip)
src/frontend/platform/desktop/input.zig   Ctrl+L and Ctrl+J (the only part outside this folder, see "Keys of the frontend")
```

## Where to change what
| I want to... | Change |
|---|---|
| change how the image fits the frame | `layout()` and `render()` in `viewer.zig` |
| change the buttons or add one | the table in `src/libs/controls/controls.zig` (shared with the video cores), and `core_run_frame` in `viewer.zig` (then `BINDS.md`) |
| change the delay or the speed of the hold to repeat | `delay` and `interval` in `repeat.zig`, for the arrows and for Ctrl+L and Ctrl+J at once |
| change the zoom limits or the speed | `zoom_minimum`, `zoom_maximum`, `zoom_rate` in `viewer.zig` |
| change what happens past the first or the last page | `move()` in `viewer.zig` |
| read another picture format | a decoder in `decode/` and one line in `decode/image.zig` |
| read another kind of file that holds pictures (a folder, a `.cbr`) | a new core with `name`, `extension`, `open`, `page`, `release`, `close`, like `file-cbz` |
| add a video core | see "Video" below |

## How a core uses it
The build (`builders/frontend/build.zig`) gives every core whose folder starts with `file-` the Zig module `viewer`, and gives the
frontend the module `repeat`. The core's `core.zig` says only what is specific to its files, and `viewer.zig` exports the whole core
API (`core_get_info`, `core_load`, `core_load_many`, `core_next`, `core_previous`, `core_take_edge`, `core_run_frame`, ...). The
viewer reaches the core's functions through `@import("root")`. `core.zig` has to export `core_viewer_version` (`viewer.version`):
that line is what makes the compiler look at `viewer.zig`, and the number is the version of the contract below.

```
pub const name                       the name in core_get_info
pub const extension                  the extensions, separated by a space
pub fn open(list) usize              gets every file of the run (`viewer.Item`: bytes and size) and returns how many pages they hold (0 = failure)
pub fn page(index) ?[]const u8       the bytes of one picture: the viewer decodes it, the core never does
pub fn release(bytes) void           gives the bytes back after they were decoded
pub fn close() void
```
`file-png`, `file-jpg`, `file-webp`: one page per file. `file-cbz`: one page per picture, the books of the run one after the other, as one long book.

## Behavior (everything here changes for every core at once)
| What | Where | Value |
|---|---|---|
| Frame | `viewer.zig` | 1920x1080, 60 fps, XRGB8888, black background, no audio, no save |
| Fit | `layout()` | the whole page fits the frame, centered, bars at the sides or above and below |
| Next and previous page | `move()` | the one function behind the arrows, `core_next` and `core_previous`; never starts over: nothing happens past the first or the last page |
| Past either end | `core_take_edge` | a new press of Right on the last page (or Left on the first) asks the frontend for the next (or previous) run, once per press: holding does not run through the runs |
| Buttons | `controls.keybinds` (`src/libs/controls`, shared with the video cores), `core_run_frame` | Right next, Left previous, Up and Down scroll, R and L zoom, R2 and L2 scroll sideways |
| Zoom | `zoom_minimum`, `zoom_maximum`, `zoom_rate` | 1.0 (the fit: never smaller, so the page is never black on all sides) to 3.0; the page is resized 10 frames after the zoom stops |
| Hold to repeat | `repeat.zig` | the first change at once, the second after 48 frames (0.8 s), then every 12 frames (0.2 s) |
| Decoders | `decode/` | PNG, JPEG, WebP (lossless and lossy, with alpha); chosen by the first bytes, not by the extension |

## Keys of the frontend
For a viewer core the arrows (and the pad's D-pad) are the shortcuts for everything: next, previous, and the change of run at either end.
Ctrl+L and Ctrl+J stay in the frontend (`frontend/platform/desktop/input.zig`) because they are not tied to a viewer: they are the next
and the previous content of any core (a list of ROMs too). They call `core_next` and `core_previous`, so on a viewer core they do exactly
what the arrows do, with the same repeat (`repeat.zig`). When the core has nothing more in that direction the frontend opens the next or
the previous run (`--runs`), without starting over. The arrows get the same result through `core_take_edge`, which the frontend asks
once per frame.

## Details
- **Frame.** Only redrawn when the page or the scroll changes. Pages are resized once, when they open, and again 10 frames after the zoom stops, always by nearest sample, up or down: no filter in the core, filters come only from the frontend options. A page is limited to 8192 columns and 24000 rows after scaling.
- **Zoom.** Continuous while R or L is held: 0.8% per frame, about 1.6x per second, from 1x (the whole page fits: it touches the top and the bottom, or the two sides, never less) to 3x of the fit. While it changes the viewer scales the picture on screen (nearest sample, fast). It stays centered on what is on screen, stays when the page changes and resets when the files open.
- **Scroll.** Up and Down 1350 pixels per second of the 1080-line frame; L2 and R2 move sideways, when the page is wider than the frame. Esc closes the frontend.
- **Pictures.** PNG: every color type and bit depth, all five filters, no interlace. JPEG: baseline and progressive, 8 bits, grayscale and YCbCr, any subsampling, restart markers, chroma upsampled by repeating samples; no CMYK, no arithmetic coding. WebP: lossless (`VP8L`) and lossy (`VP8`, key frames), with the `ALPH` alpha chunk; no animation. Transparency is blended over white. A picture that cannot be decoded is shown as a black screen; the next one still works.
- **Cut.** Bookmarks and reading position, two-page spreads, right-to-left reading, thumbnails, slideshow, rotation, a fit mode choice, GIF and BMP.

## Video
`file-mkv`, `file-mp4` and `file-webm` are not written yet (`VIDEO.md`). They will be `file-*` cores like the others and take what is not about still pictures as it is: the
navigation (`move()` and the edge), `repeat.zig`, the keys of the frontend and the one-place rule. Its own shortcuts (seek, pause, volume, ...)
and everything it needs to play go in the viewer too, as a second part next to the page and zoom part, so a feature added to the common part
reaches the video core the same day. Until then the page, fit and zoom part only serves still pictures.

## TODO
- TODO: the previous run opens at its first page, not at the last. To close: `core_previous` and `core_take_edge` of the viewer would need to tell the frontend it came from the end, and the new run to start there.
- TODO: `decode/vp8_tables.zig` was copied from libwebp (see `IMAGE.md`).
- TODO: the viewer is the only module a core imports; `core.zig` still needs the `core_viewer_version` line. To close: find a way for the build to force the analysis of `viewer.zig` without that line.
