# dterm

GPU terminal for Linux (Wayland and X11), written in Zig with Vulkan. Images by the kitty graphics protocol: `f=100` takes PNG, JPEG, GIF (animated too) and BMP (the stb_image of
plutovg) and WebP (the decoder of the frontend's viewer).

## Build

Needs the `frontend` project next to this folder (GLFW, Vulkan headers and plutovg come from it) and `glslc`.

```
zig build --build-file ../builders/terminal/build.zig --prefix ../builds -Doptimize=safe
zig build --build-file ../builders/terminal/build.zig --prefix ../builds -Doptimize=safe test
../builds/bin/dterm [--class name] [-e program arguments...]
```

Use `safe`, not `fast`: the terminal reads bytes from any program.

## Keys

| Keys | Action |
|---|---|
| Ctrl+Shift+C / Ctrl+Shift+V, Shift+Insert, middle click | copy, paste |
| Shift+PageUp / Shift+PageDown, wheel | scrollback (10,000 lines) |
| Ctrl + `+` / `-` / `0` | font size |
| Shift + mouse | select while a program uses the mouse; Shift + click extends the selection |
| Ctrl+Backspace | delete the word (sends `Ctrl+W`) |
| Shift+Enter, Alt+Enter | send `Esc Enter`: a new line in Claude Code |

## Rules

- Only the colors of `system-install/bin/palette.json`: every color a program asks for becomes the nearest one. Pictures
  keep their own colors. A
  blue background is a selection and is drawn like every highlight: the light bar with dark text.
- No filtering: images are drawn with nearest sampling.
- Libraries only for the window (GLFW) and for font outlines and images (plutovg).

An animated GIF starts when it is sent and loops; placing it again does not restart it. All its frames are kept decoded,
so one that would take more than 320 MiB shows its first frame only. The terminal wakes up only when the next frame of a
picture on screen is due.

## Layout

`src/term.zig` VT parser and grid, `src/images.zig` kitty graphics, `src/gif.zig` and `src/gif.c` animated GIF, `src/font.zig` glyph atlas, `src/render.zig` Vulkan,
`src/main.zig` window, shell and input, `src/shaders/`.

## Missing

- Text reflow when the window width changes (lines are cut or padded).
- Combining marks, color emoji, ligatures.
- kitty graphics: animation, Unicode placeholders (used by some file managers).
- Cursor shapes, hyperlinks (OSC 8), search, configuration file (colors and font are in the source).

## TODO

- TODO: open as fast as Alacritty. Measured on 2026-12-31 (Hyprland, RTX 3050), from the command to the window, median of 8:
  Alacritty 169 ms, dterm 242 ms. Most of what dterm takes is the start of Vulkan (instance and device, about 190 ms).
  Not done: only `libdecor` was turned off. To close: keep one process alive that opens the new windows, or find what
  Alacritty's OpenGL start saves, then measure the same way. The first start after a build took 4.4 s once: not looked at.
