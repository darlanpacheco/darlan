## Dcompositor

A small tiling Wayland compositor on top of wlroots. One file: `compositor/src/main.c`.

## Use

| Keys | Action |
|---|---|
| `Mod+Enter` | open the terminal (`dterm`; change with `--terminal COMMAND`) |
| `Mod+Q` | close the focused window |
| `Mod+J` / `Mod+K` | next / previous window |
| `Mod+Shift+E` | quit |
| `Ctrl+Alt+F1`…`F12` | switch to another TTY |

`Mod` is `Alt` when it runs in a window inside another desktop, `Super` on a free TTY.
The first window takes the left half; the others share the right half.

## Build

wlroots 0.20 is built once, from source, into `tmp/` (out of git), without root:

```
cd tmp
git clone --depth 1 --branch 0.20 https://gitlab.freedesktop.org/wlroots/wlroots.git
git clone --depth 1 --branch 1.9.1 https://github.com/mesonbuild/meson.git
cd wlroots
python3 ../meson/meson.py setup build --prefix "$PWD/../wlroots-install" --libdir lib --buildtype release \
    --default-library static -Dexamples=false -Dxwayland=disabled -Dwerror=false
ninja -C build install
```

`-Dwerror=false`: the installed libinput is newer than this wlroots and a warning stops the build.

The compositor, from `compositor/`:

```
zig build --build-file ../builders/compositor/build.zig --prefix ../builds -Doptimize=safe
../builds/bin/dcompositor
```

## Not there yet

X11 programs, bars and launchers, workspaces, floating and fullscreen windows, several monitors, screen sharing,
a configuration file.
