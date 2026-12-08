# Nintendo Switch core (Eden C++)
`src/cores/nintendo-switch` is the original Eden (a yuzu fork, GPL-3.0) compiled with `zig c++`. This is a decision of the
project owner and an exception to "everything is written in Zig" in `INFRASTRUCTURE.md`. `mirror/` holds the clean Eden
and is never edited. `src/cores/nintendo-switch-old` is the earlier Zig hand port, kept only as a reference; its state is
not documented here.

Source of Eden
```
repository    https://git.eden-emu.dev/eden-emu/eden
commit        1cd2ecd562c5679c3220129259b64d3f38b862cf
date          2026-11-24
```

## Layout
```
eden/                     copy of Eden (src, externals, CMake files); eden/.cache (CPM downloads, 261 MB) is git-ignored
eden/src/eden_core/       glue.cpp (the frontend side), test.cpp (a standalone runner), CMakeLists.txt
core.zig                  exports the core_* ABI and calls the eden_* functions of glue.cpp
link.txt                  libraries to link, one per line (-lname or an archive path); builders/build_desktop.zig reads it
eden/strip_comments.py    python3 strip_comments.py <dir> removes comments (keeps SPDX lines, --all removes them); not run yet
```

## Build
CMake is only a bridge for now. Configure with the `zcc`/`zcxx` wrappers around `zig cc`/`zig c++` (in
`~/.cache/eden-zig/bin`), Ninja, `-DCMAKE_CXX_SCAN_FOR_MODULES=OFF`, `-DYUZU_CMD=OFF`, `-DENABLE_QT=OFF`, then
`ninja eden_test`. Regenerate `link.txt` from `ninja -t commands bin/eden_test`. clang-scan-deps needs
`CPLUS_INCLUDE_PATH=/usr/lib/zig/libcxx/include:/usr/lib/zig/include`. Then build the frontend with
`-Doptimize=ReleaseFast`. `link.txt` points into `~/.cache/eden-zig`, so it only works on this machine.

## State (2026-12-08)
Broforce, Cuphead and Katana ZERO boot and reach their menus with correct video; input works (A advanced the Broforce
menu). Tested by loading the `.so` like the frontend does (dlopen, `core_load`, `core_run_frame`), and by the owner in
the frontend for Broforce. Frames come back by CPU readback (software video mode, 1920x1080 times the resolution scale,
XRGB). Audio, the save and `prod.keys` go through the frontend (below). Performance in the frontend is poor: Broforce
runs at about 26 frames per second through the core API.

## How the core follows the frontend
- Keys: `prod.keys` comes from the frontend (`core_get_system` names it, `core_set_system` gives the bytes, the core copies
  them and writes `cache/nintendo-switch/keys/prod.keys`). `title.keys` is still read by the core from
  `~/.config/frontend/system/nintendo-switch` and copied to `cache/nintendo-switch/keys`.
- Firmware: `system/nintendo-switch/Firmware*.zip` is extracted once into
  `cache/nintendo-switch/nand/system/Contents/registered` (marker `firmware.txt`, a stamp of name and size).
- Eden's app directory is `~/.config/frontend/cache/nintendo-switch`.
- Game: the bytes the frontend passes are read straight from memory through a `MemoryFilesystem` (path
  `memory:game.nsp`), nothing is copied.
- Input: Eden's virtual gamepad, mapped to the core API button mask (A, B, Select, Start, D-pad, R, L, X, Y, L2, R2, L3,
  R3 and the left stick).
- Audio: a `FrontendSink` (`audio_core/sink/frontend_sink.h`) replaces Eden's null sink. Its streams keep Eden's queue and
  downmix; every `core_get_audio` pulls 800 frames of stereo signed 16-bit at 48000 Hz and mixes the playing streams.
- Save: `core_load` receives the save and `core_get_save` returns it, as one block of bytes until the frontend has `FILE`
  sections. The block holds every file under `cache/nintendo-switch/nand/user/save` and `nand/system/save` (the game's
  saves and the user profile), each as name size, name, data size, data. `core_get_save` rescans the folders once a second
  and reports a change when a file's name, size or time changed.
- Options: resolution scale 1 to 8 maps to Eden's 1X..8X; anisotropic 1 (off), 2, 4, 8, 16 maps to Default, X2, X4, X8,
  X16.

## Raw video
`apply_raw_settings()` in glue.cpp fixes the Eden settings on every load: nearest-neighbor filter (no FSR, no bilinear),
no anti-aliasing, no post shader chain, 16:9, docked mode (1080p; handheld is not offered). Samplers: every sampler
without depth compare uses nearest min/mag/mip filtering at mip level 0 (`Sampler` variants in
`video_core/renderer_vulkan/vk_texture_cache.cpp`). Eden samples with the game's own filter, usually bilinear, which smooths
pixel art. The environment variable `EDEN_LINEAR_FILTER` (any value) restores Eden's behavior. 3D games look grainier.
Pixel scale: the games scale their art by fractions (Broforce's Devolver logo is about 6.75x, so blocks are 6 or 7 px);
that comes from the game, not from the core.

## Deviations from Eden
- `jacinth` and `hydrocarbon` (C++20 modules zig cannot compile) are removed from the CMake files.
- `core/reporter.cpp`, `core/launch_timestamp_cache.cpp` and `common/net/net.cpp` are minimal stand-ins (no crash
  reports, no JSON, no network).
- The window is a hidden SDL window used only to give Eden a Vulkan surface; Eden creates its own Vulkan instance and
  device (the frontend's device is not used yet).
- Implicit Vulkan layers are disabled for Eden's own instance: MangoHud aborted on it (ImGui assertion) when the frontend
  ran under it.
- Nearest sampling at mip 0 (above).
- Audio goes out through the frontend sink instead of Eden's cubeb and SDL sinks, which are compiled but not used.

## Next steps
1. **Move the `.h` files.** Move the header files (to where, and why, is still to be decided by the owner).
2. **Profile selection UI.** Eden shows a screen to select or create a user account (the profile select applet).
   Change it so the core does not show it: use a fixed user account and skip the selection.
3. **Performance.** It is very slow in the frontend. The likely cause is how the frontend and the core connect (CPU readback
   of every frame, a copy of every frame in `eden_run_frame`, `core_run_frame` waiting up to 40 ms for a frame, a second
   Vulkan device). Measure first, then fix. The proper fix is for Eden to render with the frontend's Vulkan device and
   return the image through `core_get_vulkan_frame`; the frontend then has to create its device with the extensions Eden
   needs (extended dynamic state, transform feedback and others).
4. **Remove what the frontend does not need.** The original Eden UI (`yuzu`, `qt_common`, `yuzu_cmd`, `android`, web
   service and the rest), and every option that exists only for that UI: anti-aliasing, scaling filters, FSR options, HID
   and controller options, and anything else the Eden settings screens expose. The frontend is simple and the core must be
   simple too. After that, run `strip_comments.py`, and replace CMake with a `build.zig` generated from
   `compile_commands.json`.
5. **FSR.** Use Eden's FSR in the frontend instead of the FSR the frontend uses today (`UPSCALING` in `options.ini`).
6. **Read the rest through the frontend.** `title.keys` and the firmware (`Firmware*.zip`, a name with a version) are still read
   by the core from `system/nintendo-switch`. `core_get_system` names a single file and the frontend has no way to list a
   folder, so the Core API has to accept more than one name, optional files and a pattern for the firmware's name. The
   frontend's platform layer has to get a folder listing first (not decided).
7. **SDL3.** The core links SDL3 only for the hidden window that gives Eden a Vulkan surface. Replace it by GLFW or by a
   surface the frontend hands over (not decided), then drop SDL3 from `link.txt`.
