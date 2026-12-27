# dterm

GPU terminal for Linux (Wayland and X11), written in Zig with Vulkan. Images by the kitty graphics protocol.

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
| Shift + mouse | select while a program uses the mouse |

## Rules

- No filtering: images are drawn with nearest sampling.
- Libraries only for the window (GLFW) and for font outlines and PNG (plutovg).

## Layout

`src/term.zig` VT parser and grid, `src/images.zig` kitty graphics, `src/font.zig` glyph atlas, `src/render.zig` Vulkan,
`src/main.zig` window, shell and input, `src/shaders/`.

## Missing

- Text reflow when the window width changes (lines are cut or padded).
- Combining marks, color emoji, ligatures.
- kitty graphics: animation, Unicode placeholders (used by some file managers).
- Cursor shapes, hyperlinks (OSC 8), search, configuration file (colors and font are in the source).
