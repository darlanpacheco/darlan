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
../../include/nintendo-switch/   every header of the core (1413 files), same relative paths as in eden/ (src/common/x.h is include/nintendo-switch/src/common/x.h)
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
- The window is a hidden X11 window (`eden_core/x11_window.cpp`) used only to give Eden a Vulkan surface (Linux only for now); Eden creates its own Vulkan instance and
  device (the frontend's device is not used yet).
- Implicit Vulkan layers are disabled for Eden's own instance: MangoHud aborted on it (ImGui assertion) when the frontend
  ran under it.
- Nearest sampling at mip 0 (above).
- Audio goes out through the frontend sink instead of Eden's cubeb and SDL sinks. SDL3 is not built or linked: the SDL audio
  sink and the SDL input driver are out of the CMake files (`audio_core`, `input_common`), `link.txt` has `-lX11` instead.

## Cleanup stage (2026-12-08)
The goal is a core folder with only `.c`, `.cpp` and `.zig` (see `INFRASTRUCTURE.md`). Done and verified (the whole core
builds, Broforce runs through the frontend with audio):
- Deleted: `src/yuzu` (Qt), `qt_common`, `yuzu_cmd`, `android`, `dedicated_room`, `yuzu_room_standalone`, `web_service`,
  `frontend_common`, `tests`, `dist`, `LICENSES`, `LICENSE.txt` (the license is `src/licenses/eden.md`),
  `strip_comments.py`, `.clang-format`, a dynarmic `.s` test and a `.py` generator. `src/CMakeLists.txt` no longer
  adds them.
- Moved: the 1413 headers (`.h`, `.hpp`, `.inc`, `.inl`) to `src/include/nintendo-switch/`. `src/CMakeLists.txt` adds the
  three include roots (`src`, `dynarmic/src`, `dynarmic/src/dynarmic`) and the headers are not in the source lists.
  24 includes that found a header in the `.cpp`'s own folder now use the root path. Not moved: the `.h` files in
  `src/video_core/host_shaders` (the GLSL includes them) and everything in `externals`.
- `xbyak` and `simpleini` are shared with PCSX2: headers in `src/include/xbyak` and `src/include/simpleini`,
  `ConvertUTF.c` in `src/libs/simpleini`.

Still in the core folder and still needed:
- `CMakeLists.txt`, `CMakeModules`, `.cmake`, `cpmfile.json` and `.patch/`: the CPM downloads Boost, OpenSSL, Opus and
  others from them (deleting `.patch/` broke the configure; it was restored). They go when the build is a `build.zig`.
- Shaders (`.frag`, `.comp`, `.vert`, `.glsl`) and the `.in` templates.
- `externals/` (glad, stb, tz, demangle, getopt, nx_tzdb, bc_decoder, renderdoc, FidelityFX-FSR, ffmpeg, cmake-modules):
  third-party libraries that move to `src/libs/<lib>` (sources) and `src/include/<lib>` (headers). Not done.
- Comments are still in every file (the rule says none).

## Leftover files to move or delete (todo)
Goal: only `.c`, `.cpp` and `.zig` stay in the core folder (`nintendo-64` is left out for now). What is left in
`src/cores/nintendo-switch`, from `find src/cores ! -name '*.c' ! -name '*.cpp' ! -name '*.zig'`:
- Build files, deleted when the Zig build no longer needs them: `eden/CMakeLists.txt` and the CMake files in `src`,
  `externals` and `src/dynarmic`, `eden/CMakeModules` (5 files, 13 in `find/`, 4 in `toolchains/`), `eden/externals/cmake-modules`
  (8), `eden/cpmfile.json`, `eden/.patch/*` (about 20 patches), `externals/libusb` and `externals/ffmpeg` CMake files,
  `src/dynarmic/CMakeModules` (2), `src/dynarmic/tests` (1) and `src/dynarmic/src/dynarmic` (1).
- Shaders that stay as GLSL: `src/video_core/host_shaders` (80 files: `.frag`, `.comp`, `.vert`, `.glsl`, `.h` that
  they include), `src/video_core/post_processing` (2), `src/video_core/gpu_logging` (1). Their compiled headers are
  already in `src/include/nintendo-switch/generated`; the GLSL could be moved too.
- Templates and data used only by CMake: `src/dep_hashes.h.in`, `externals/nx_tzdb` (4 plus `include`),
  `src/common` (2), `src/core` (1), `src/core/arm/nce` (1).
- Headers left in place because shaders or libraries include them: `externals/FidelityFX-FSR/ffx-fsr` (2),
  `externals/demangle/llvm/Demangle` (1, a `.def`), `externals/glad` (1).
- Library sources still in `externals`: stb, tz, demangle, glad, bc_decoder, renderdoc; to move to `src/libs`.
- `nintendo-switch/` and `eden/` roots: 2 files each (`link.txt` is gone, `sources.zon` stays).

## Decisions (todo)
3. **Files that must change before they can go.**
   - `src/core/arm/nce/arm_nce.s` is ARM64 assembly that x86-64 does not build. Decide: delete it (recoverable from git
     when ARM comes back) or turn it into a `.cpp` with inline assembly.
   - `externals/nx_tzdb/include/nx_tzdb.h`, the demangle `.def` and the FidelityFX headers move to `src/include`, with the
     includes that use them changed.
   - `host_shaders` (80 GLSL files): the build uses the compiled headers in `src/include/nintendo-switch/generated`.
     Deleting the GLSL means the shaders cannot be regenerated except from git.
4. **Run-time resources.** The Eden core reads no resource folder: the keys and firmware come from the frontend and the
   time zone data is built in (`generated/nx_tzdb`). Nothing to embed.

## Next steps
1. **Libraries.** Move `externals/*` to `src/libs/<lib>` and `src/include/<lib>`, then delete the project files that come
   with them. Then delete the rest of the non-code files and replace CMake with a build the builder runs.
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
