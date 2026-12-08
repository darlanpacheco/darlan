# Sony PlayStation 2 core (PCSX2 C++)
`src/cores/sony-ps2` is meant to be the original PCSX2 (GPL-3.0) compiled with `zig c++`, the same way as the Eden core
(`EDEN.md`). The root `pcsx2/` folder holds the clean PCSX2 and is never edited.

Source of PCSX2
```
repository    https://github.com/PCSX2/pcsx2
commit        63e6dfbd93a74aa02a5a468ee91defc005fc3d17
date          2026-12-03
```

## State (2026-12-08)
PCSX2 builds and links into `sony-ps2.so` (`builds/linux/cores/sony-ps2.so`) and runs Ico from the frontend's ABI: the
intro renders at real time (597x448) and the audio has signal. It is not finished.

How it is built: by `builders/build_desktop.zig` alone, with no CMake. `src/cores/sony-ps2/sources.zon` lists every
`.c` and `.cpp` file (688) in groups that share the same flags (`-I`, `-D`, `-std`), and the system libraries to link.
It was generated once from the `compile_commands.json` of the old CMake build. The Zig build compiles them into the
`.so`. `plutovg`, `plutosvg` and `rapidyaml` (ryml) are sources in `src/libs`, their headers in `src/include`;
`svnrev.h` and the libzip `config.h`, `zipconf.h` and `zip_err_str.c` are fixed copies of what CMake generated. The
Zig build graph is cached: after changing `sources.zon`, change `builders/build_desktop.zig` once (even a blank line).
`pcsx2/ps2_core/glue.cpp` is the host: it is `pcsx2-gsrunner` without
the command line (Host callbacks, a hidden X11 window for Vulkan, settings in memory, the CPU thread running
`VMManager::Execute`) plus the `ps2_*` functions that `core.zig` calls.

Changes made inside the PCSX2 sources
- `Host/AudioStream`: a hook (`g_audio_stream_hook`) on the Null backend returns a stream the core reads with
  `core_get_audio`, so PCSX2 no longer plays sound on its own.
- `CDVD/ChdFileReader`, `VMManager`: the game comes from the frontend's bytes (`fmemopen`, virtual name `memory.chd`),
  no copy on disk.
- `ps2/BiosTools`: the BIOS comes from `core_set_system` (`fmemopen`); `core_get_system` asks for
  `scph77001-us.bin`. The NVRAM and MEC files (`bios.nvm`, `bios.mec`) are regenerated defaults and live in
  `~/.config/frontend/cache/sony-ps2`.

SDL3 is not built or linked: `Host/SDLAudioStream.cpp`, `Input/SDLInputSource.*` and `USB/usb-pad/usb-pad-sdl-ff.*` are out of
`pcsx2/CMakeLists.txt`, the calls to them are removed (`InputManager`, `Pad`, `usb-pad`, `AudioStream`) and
`InputManager::PollSources` and the other loops over the input sources skip a source that does not exist.

Input: the button mask goes to pad 1 as a DualShock 2 (A east = circle, B south = cross, X north = triangle,
Y west = square, left stick). Video: `MTGS::SaveMemorySnapshot` each frame, converted to XRGB. Both run on the PCSX2 CPU
thread (queued with `Host::RunOnCPUThread` and run by `PumpMessagesOnCPUThread`, `core_run_frame` waits for them): the
GS ring buffer has one producer, and calling `SaveMemorySnapshot` or the pad from another thread corrupted the read
index and crashed the GS thread after 30 to 60 s.

Save: slot 1 only. PCSX2 works on a card file, so `core_load` writes the save the frontend gives to
`cache/sony-ps2/PCSX2/memcards/Mcd001.ps2` and `core_get_save` returns that file (re-read when its modification time
in nanoseconds changes). It is one block of bytes until the frontend implements `CARD` sections.

Keybinds: `core_get_keybinds` lists the 16 DualShock 2 actions; the defaults are in `BINDS.md`.

Checked with Ico on `sony-ps2.so` through the core API: 1800 frames at 59.5 fps, 4000 frames three times without a
crash, audio with signal, the save returned equals the one given, and START and Cross take the game from the intro to
the title menu.

Open
- Games other than Ico are not tested.
- The PCSX2 folder (`PCSX2/cache`, logs, ini files) is created by PCSX2 itself in `cache/sony-ps2`, not asked of the
  frontend.
- The extension is `chd` only.
- `PS2_SPY` and `PS2_CRASH` (environment variables in `glue.cpp`) print where a crash happened; they are debugging
  aids to remove when the core is cleaned.

## Cleanup stage (2026-12-08)
The goal is a core folder with only `.c`, `.cpp` and `.zig` (see `INFRASTRUCTURE.md`). Done and verified (the whole core
builds, Ico renders through the frontend):
- Deleted: `pcsx2-qt`, `updater`, `pcsx2-gsrunner`, `tests`, `tools`, `3rdparty/googletest`, `winwil`,
  `winpixeventruntime`, `d3d12memalloc`, `bin/docs`, `bin/utils`, the `.props` files, `README.md`, `AGENTS.md`,
  `CLAUDE.md`, `GEMINI.md`, `CMakePresets.json`, `crowdin.yml` and the Visual Studio solution. The root `CMakeLists.txt`
  no longer adds the Qt UI, the updater, the tests or the gsrunner.
- Moved: the 428 headers of `pcsx2/`, `common/` to `src/include/sony-ps2/` (same relative paths). The root
  `CMakeLists.txt` adds `include/sony-ps2` and `include/sony-ps2/pcsx2` as include roots. 783 includes that found a
  header in the `.cpp`'s own folder now use the root path. Not moved: `bin/resources/shaders/common/ffx_a.h` and
  `ffx_cas.h` (the shaders include them) and everything in `3rdparty`.
- `xbyak` and `simpleini` are shared with Eden (`src/include/xbyak`, `src/include/simpleini`, `src/libs/simpleini`).

Still in the core folder:
- The build no longer uses CMake: all 47 `CMakeLists.txt`, the `.cmake` files, `cmake/` and the CMake test program
  are deleted.
- `3rdparty/` (42 MB: cpuinfo, cubeb, fmt, imgui, libchdr, libzip, lzma, soundtouch, vixl, zydis, rcheevos, rapidjson,
  rainterface, vulkan, glad, ccc, demangler, freesurround, fast_float, discord-rpc and others): to move to
  `src/libs/<lib>` and `src/include/<lib>`. Not done.
- Non-code files: `.svg`, `.png`, `.md`, `.yml`, `.vcxproj`, `.sh`, `.bat`, `.mm`, `.fx`, `.metal`, `.ico` and more, mostly in
  `3rdparty` and `bin/resources`.
- The PCSX2 user interface code inside the source (`pcsx2/ImGui`: FullscreenUI, ImGuiManager, overlays; Achievements;
  Discord; and the `bin/resources` for them). Removing it changes code and still has to be done.
- The runtime resources (`bin/resources`: fonts, `GameIndex.yaml`, shaders) are read from `~/.config/frontend`; the rule
  wants them built into the core's code. Not decided how.
- Comments are still in every file (the rule says none). The debug variables `PS2_SPY` and `PS2_CRASH` are still in `glue.cpp`.

## GameIndex.yaml is a per-game patch table
`bin/resources/GameIndex.yaml` (2.7 MB, about 12,900 games) lists for each game its serial, title and region, and the
fixes PCSX2 applies to it (`gsHWFixes`, `gameFixes`, speed hacks). It is a patch table for specific games, which
`INFRASTRUCTURE.md` forbids ("no patches for specific games"). It is not needed to boot a game, but many games need its
fixes to run correctly. A copy is in `~/.config/frontend/system/sony-ps2/GameIndex.yaml`. Whether this rule gets an
exception for the PS2 core is not decided.
