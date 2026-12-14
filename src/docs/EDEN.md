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
audio_core, common, core, hid_core, input_common, network, shader_recompiler, video_core, dynarmic
                          Eden's .cpp files in Eden's own folders (no headers, no CMake, no externals); the eden/src level is gone
eden_core/                glue.cpp, the frontend side of the core
core.zig                  exports the core_* ABI and calls the eden_* functions of glue.cpp
sources.zon               every .c and .cpp file in flag groups and the system libraries; the Zig build script reads it
cpu/<arch>/               code of one host architecture: x86_64 (built), arm64 and riscv64 (kept, not built; loongarch64 deleted):
                          dynarmic/backend/ (the JIT backends), dynarmic/spin_lock_*.cpp, common/rdtsc.cpp, core/nce/ (ARM64 NCE)
shaders/                  the GLSL of the compatibility passes (convert, blit, astc, unswizzle, clear, queries); the compiled
                          SPIR-V headers are in include/nintendo-switch/generated/video_core/host_shaders
../../include/nintendo-switch/src/   every header of the core, same relative paths as the core folder (common/x.h is include/nintendo-switch/src/common/x.h)
../../libs/nintendo-switch/      sources of bc_decoder, demangle, glad, stb and tz; their headers are in include/nintendo-switch/<lib>
```
The core folder holds only `.c`, `.cpp`, `.zig`, `shaders/` and `sources.zon`.

## Build
`zig build --build-file builders/build_desktop.zig --prefix builds -Doptimize=fast -Dcore=nintendo-switch`, run with
`TMPDIR=$HOME/.cache/zig-tmp` (the `/tmp` tmpfs fills up). The first build takes about 20 minutes: the core is one
`build-lib` step and every file is compiled again when the build graph changes. The build graph is cached, so after
changing `sources.zon` delete `builders/.zig-cache/h` and `builders/.zig-cache/args`, otherwise the build uses the old
file list. There is no CMake any more.

## State (2026-12-08)
Broforce, Cuphead and Katana ZERO boot and reach their menus with correct video; input works (A advanced the Broforce
menu). Tested by loading the `.so` like the frontend does (dlopen, `core_load`, `core_run_frame`), and by the owner in
the frontend for Broforce. Frames come back by CPU readback (software video mode, 1920x1080 times the resolution scale,
XRGB). Audio, the save and `prod.keys` go through the frontend (below). Performance (2026-12-09, Broforce, 75 Hz display): `core_run_frame` returns at once and swaps the finished screenshot, so the frontend
draws 75 per second; the guest runs at 56 to 59 fps (`emulation_speed` 1.00) but the screenshot path (one request in
flight, GPU copy and readback of 1920x1080) gives about 45 new pictures per second. The fix is the Vulkan video mode below.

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
  R3, the left stick, and the right stick through the optional `core_set_stick_right`; the stick-derived D-pad bits are
  dropped while the stick is pushed, so menus do not move two steps).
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

## Cleanup stage 2 (2026-12-09)
Done:
- Folders: `eden/src` moved up into the core folder, `dynarmic/src/dynarmic` is `dynarmic/` (sources and headers; the `-I`
  flags follow), the dynarmic tests headers and all loongarch64 code (`cpu/loongarch64`, its headers and its `#if` branches) are
  deleted. The other single-child folders of the cores are `cpu/` (kept: one folder per architecture), `cpu/arm64/core`,
  `cpu/riscv64`, `core/frontend`, `core/hle/kernel/board` and `board/nintendo`; they mirror a header folder that has more
  than one child, so they stay.
- Deleted: all CMake files, `cpmfile.json`, `.patch/`, the `.in` templates, `arm_nce.s`, the FidelityFX headers (FSR is in the
  frontend now) and `eden/.cache` (the CPM downloads of the old CMake bridge, 261 MB; the core's run-time cache is
  `~/.config/frontend/cache/nintendo-switch`). `nx_tzdb.h` moved to `src/include/nintendo-switch`.
- Architecture code in `cpu/<arch>/` (see Layout). The headers of each architecture are still in
  `src/include/nintendo-switch/src/.../x64`, `arm64`, `riscv64` (todo: move them to `include/nintendo-switch/cpu/<arch>` and
  rewrite the includes).
- Other systems: Android, Windows and macOS files deleted (`common/android`, `common/windows`, `fs_android`, the macOS and
  Windows dynarmic exception handlers, `input_common/drivers/android`, enet `win32.c`, boost process Windows file) and the
  `#if` blocks of Windows, macOS, Android, MSVC and the BSDs removed from 123 files, the Linux branch kept (a small script
  that evaluates `defined(...)` of those macros; conditions mixing other macros were left alone). Not done: the headers of boost
  (`src/include/boost`, shared) and a few conditions that need a hand edit (`stb_image.h`, `DemangleConfig.h`, the arm64
  `address_space.h`).
- Dead code removed: `HAS_OPENGL`, `HAS_LSFG` and `HAS_RESHADE` were never defined, so the OpenGL renderer, frame generation
  (lsfg), post-process and `video_core/frame_gen` are deleted.
- Video effects removed from the core (the frontend does all of them): FXAA, SMAA, FSR, SGSR, the scaling filters (bicubic,
  gaussian, lanczos, scaleforce, area, mmpx, spline), their GLSL and compiled SPIR-V. The Vulkan blit screen has only the
  nearest pass. The settings (`ScalingFilter`, `AntiAliasing`, frame gen, ...) still exist in `common/settings` and do nothing
  (todo: remove them with the rest of the options Eden's UI exposed).
- FSR: the frontend uses Eden's shaders now (AMD FidelityFX EASU and RCAS, fp32 only; Eden also has an fp16 variant) with the
  constants computed in `effects.zig` as in `video_core/fsr.cpp`. The sharpening percentages of the frontend are kept.

## Unused libraries (found 2026-12-09, todo: delete; the whole project is cleaned after the Xenia core, see INFRASTRUCTURE.md)
Method: every file of both `sources.zon` was preprocessed with its flags (`zig c++ -E -M`) and the headers that no file
includes were listed (`sony-ps2` 667 files and `nintendo-switch` 1153 files, 0 failures). The frontend's own libraries
(`glfw`, `miniaudio`, `plutovg`, `plutosvg`, `vulkan`, `libretro`) were not checked.
- Headers in `src/include` that no file includes: 256 files, 7 MB. Nintendo Switch: `src/` 71 of 1341, `demangle` 7 of 7 (the
  whole `demangle` library is unused: `libs/nintendo-switch/demangle/ItaniumDemangle.cpp` is not in `sources.zon` either).
  Shared: `rapidyaml` 27 of 87, `xbyak` 1 of 4.
- Sources in `src/libs` that no `sources.zon` compiles and no file includes: 90 files. They are code of other systems or tools:
  `cubeb` (wasapi, winmm, audiounit, osx run loop, jni, oss), `discord-rpc` (Windows), `glad` (OpenGL, EGL, WGL), `libzip`
  (18), `cpuinfo` (28, other architectures and systems), `vixl` (19, the ARM64 assembler; the whole library is unused),
  `rainterface`, `rcheevos` (6), `demangler` tests and `argv.c`, `fmt` (`fmt.cc`, `fmt-c.cc`).
- Whole libraries with nothing used: `sony-ps2/vixl` (28 headers, 19 sources), `sony-ps2/glad` (5 and 3),
  `sony-ps2/rainterface`, `nintendo-switch/demangle`. After deleting a library, delete its `src/licenses/<lib>.md` too.
- To check again after deleting: preprocess both `sources.zon` as above (0 failures), then build both cores.

## Decisions (todo)
- `host_shaders` GLSL in `shaders/` are kept for regeneration; the build uses the compiled headers in
  `include/nintendo-switch/generated`. A GLSL build step for them is not written.
- The Eden core reads no resource folder: the keys and firmware come from the frontend and the time zone data is built in
  (`generated/nx_tzdb`).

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
5. **FSR.** Done (see Cleanup stage 2).
6. **Read the rest through the frontend.** `title.keys` and the firmware (`Firmware*.zip`, a name with a version) are still read
   by the core from `system/nintendo-switch`. `core_get_system` names a single file and the frontend has no way to list a
   folder, so the Core API has to accept more than one name, optional files and a pattern for the firmware's name. The
   frontend's platform layer has to get a folder listing first (not decided).

## Files and input
- **`.save`** (`~/.config/frontend/saves/nintendo-switch/<game>.save`): every file of `user/save` and `system/save` of the emulated NAND packed in one blob: for each file the size of the name (u32), the name, the size of the data (u64) and the data. The core looks at the files once a second and says `changed` when they differ; `core_load` unpacks the blob back before the game starts.
- **System file** (`~/.config/frontend/system/nintendo-switch/`): `prod.keys` (the keys of the console). The firmware zip (`Firmware*.zip`) is taken from the same folder and extracted to the cache.
- **Cache** (`~/.config/frontend/cache/nintendo-switch`): `cache/nintendo-switch/nand`: the extracted firmware (`firmware.txt` stores the name and size of the zip it came from) and the emulated NAND. Everything can be recreated.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`); the left stick comes in the same call and the right stick in `core_set_stick_right`. Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A | A |
| B | B |
| X | X |
| Y | Y |
| SELECT | MINUS |
| START | PLUS |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
| L | L |
| R | R |
| L2 | ZL |
| R2 | ZR |
| L3 | L-STICK |
| R3 | R-STICK |
