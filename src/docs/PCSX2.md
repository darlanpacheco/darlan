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
`ps2_core/glue.cpp` is the host: it is `pcsx2-gsrunner` without
the command line (Host callbacks, a hidden X11 window for Vulkan, settings in memory, the CPU thread running
`VMManager::Execute`) plus the `ps2_*` functions that `core.zig` calls.

Video filters (2026-12-09): the core outputs the raw picture. `glue.cpp` (`SettingsOverride`) turns off `linear_present_mode`
(PCSX2 default is `BilinearSmooth`), `fxaa`, `ShadeBoost`, `CASMode` and `TVShader`, and `GSRenderer::SaveSnapshotToMemory`
resizes with `Nearest` instead of bilinear. Left as PCSX2 does them because they imitate the console: PS2 texture
filtering, dithering and the automatic deinterlace. Not yet checked in a game after the change.

Changes made inside the PCSX2 sources
- `Host/AudioStream`: a hook (`g_audio_stream_hook`) on the Null backend returns a stream the core reads with
  `core_get_audio`, so PCSX2 no longer plays sound on its own.
- `CDVD/ChdFileReader`, `VMManager`: the game comes from the frontend's bytes (a `.chd` image named `.ps2`; `fmemopen`, virtual name `memory.chd`),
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

The extension is `chd` only.

## Layout of the core (2026-12-09)
`src/cores/sony-ps2` holds only code, `sources.zon` and `shaders/`:
```
common/ pcsx2/ ps2_core/   the PCSX2 sources that run on Linux (glue.cpp is the host, in ps2_core)
cpu/x86_64/                the host-CPU code: the x86 dynarecs of PCSX2 (iR5900, iR3000A, microVU, VIF) and
                           emitter/, the x86 instruction emitter they use (headers in src/include/sony-ps2/cpu/x86_64)
shaders/                   the Vulkan GLSL of PCSX2 (tfx, convert, present, interlace, merge, shadeboost, cas,
                           imgui, fxaa.fx, ffx_a.h, ffx_cas.h)
```
- Only x86 is supported for now (goal: Linux on x86, ARM and RISC-V). The `arm64` code, Windows, macOS, DirectX,
  OpenGL, SDL, the `RDebug` debugger and the other files that are not in `sources.zon` are deleted (the clean copy
  of PCSX2 is still in the root `pcsx2/`).
- Third-party libraries: sources in `src/libs/sony-ps2/<lib>`, headers in `src/include/sony-ps2/<lib>`, same folders
  in both (see `INFRASTRUCTURE.md`). Headers of the core: `src/include/sony-ps2/{common,pcsx2,cpu}`.
- Shaders: PCSX2 compiles its GLSL at run time with defines, so they cannot go through `glslc`. `core.zig` embeds the
  files with `@embedFile` and gives them to the core with `ps2_set_shader`; `GSDevice::ReadShaderSource` reads them
  from memory by file name. `ffx_a.h` and `ffx_cas.h` are also included as C++ headers by `GSDevice.cpp`.
- Run-time files: `GameIndex.yaml` is read from `~/.config/frontend/system/sony-ps2/` (`EmuFolders::Resources`, the
  same folder as the BIOS). `RedumpDatabase.yaml` is not used: without it PCSX2 only loses the hash check of discs.
  The fonts are gone: the ImGui code (`ImGuiManager::AddImGuiFonts`) uses ImGui's built-in font.

## Feature review (todo, see "Review of a core before it is complete" in `INFRASTRUCTURE.md`)
PCSX2 is almost complete, but this review is not done. The core still has everything the PCSX2 program had; each item
below has to be decided (remove, keep) and checked with a game after it changes. Candidates, from the folders of
`pcsx2/` and `sources.zon`:

| Feature | Where | Frontend does it? | Proposal |
|---|---|---|---|
| USB devices (wheels, mic, EyeToy, lightgun, keyboard, mouse, mass storage, printer) | `USB/usb-*` | no way to feed them | removed (2026-12-09); the OHCI controller (`USB`, `qemu-usb`, `deviceproxy`) stays |
| ImGui: OSD, FullscreenUI, settings screens | `ImGui/`, `ImGuiManager`, `GSDeviceVK` pipeline, `imgui.glsl` | yes | remove |
| RetroAchievements, Discord | `Achievements.cpp`, `rcheevos`, `discord-rpc` | yes, if wanted | remove |
| Hotkeys, input bindings, input sources | `Hotkeys.cpp`, `Input/` | yes (`BINDS.md`) | remove, keep only the pad fed by `ps2_set_input` |
| Settings files and layers | `INISettingsInterface`, `LayeredSettingsInterface` | yes (options) | remove, settings stay in memory |
| Cheats and patches (`.pnach`, widescreen) | `Patch.cpp` | not yet | decide (per-game patches) |
| Game database | `GameDatabase.cpp`, `GameIndex.yaml` in `system/` | no | decide (see below) |
| Game list, covers, downloader | `GameList.cpp`, `HTTPDownloader*`, `curl` | yes | remove |
| Input recording, GS dump replay, video and screenshot capture | `Recording/`, `GSDumpReplayer.cpp` | yes | remove |
| Debugger, disassembler, breakpoints | `DebugTools/`, `zydis` | no | remove |
| PINE (remote control socket) | `PINE.cpp` | no | remove |
| Network adapter and hard disk | `DEV9/`, `pcap` | no | decide (online games, HDD games) |
| Multitap | `SIO/` | yes | keep: plugged by the player count, port 1 with 3 to 5 players, both with 6 to 8 |
| FireWire, memory card folders | `FW.cpp`, `SIO/` | partly | decide |
| Save states | `SaveState.cpp` | yes (the frontend has `CARD` and states) | decide |
| Software renderer and texture replacement | `GS/Renderers/SW`, `GS/Renderers/HW` | no | decide (only Vulkan hardware is used today) |
| Performance statistics | `PerformanceMetrics.cpp` | yes | remove |
| Disc sources other than CHD | `CDVD/` | no (`chd` only) | decide |

## GameIndex.yaml is a per-game patch table
`GameIndex.yaml` (2.7 MB, about 12,900 games) lists for each game its serial, title and region, and the fixes PCSX2
applies to it (`gsHWFixes`, `gameFixes`, speed hacks). `INFRASTRUCTURE.md` forbids patches for specific games and says what the
running core reads is built into the core's code. Today the core still reads the file from `~/.config/frontend/system/sony-ps2/`
(`EmuFolders::Resources`, with the BIOS); without it many games run with wrong graphics.
## TODO
- TODO: `GameIndex.yaml` is read from the system folder; the rule is to build it into the core, and it is a table of per-game fixes (decide with the owner whether it stays, see above). Not done because it changes how games run.
- TODO: remove the ImGui code (OSD, FullscreenUI, `ImGuiManager`, the ImGui pipeline of `GSDeviceVK`, `shaders/imgui.glsl`), and the comments.
- TODO: video still leaves the core by CPU readback (`MTGS::SaveMemorySnapshot`) and the core has a hidden X11 window; the rule is the frontend's Vulkan device (`core_set_vulkan`). Not done because the GS renderer owns its device; see `EDEN.md` ("Vulkan mode") for the way it was done in Eden.
- TODO: delete the unused libraries (`vixl`, `glad`, `rainterface`, most of `cpuinfo` and `libzip`, the Windows and macOS files of `cubeb` and `discord-rpc`, about 60 headers); the list and the method are in `EDEN.md` ("Unused libraries").
- TODO: the other games than Ico are not tested; the `PCSX2` folder is created by PCSX2 itself in `cache/sony-ps2`.
- TODO: the feature review table above is not decided item by item.

## Files and input
- **`.save`** (`~/.config/frontend/saves/sony-ps2/<game>.save`): the memory card 1 (`Mcd001.ps2`) of the core, raw. TODO: check the size of the card and how the core handles a second card. The core writes the card from the `.save` before the game starts and gives it back when it changes.
- **System file** (`~/.config/frontend/system/sony-ps2/`): `scph77001-us.bin` (the BIOS of the console; the core refuses to start without it) and `GameIndex.yaml` (see the TODO).
- **Cache** (`~/.config/frontend/cache/sony-ps2`): `cache/sony-ps2`: the folder of the emulator (settings it generates, the BIOS copy, the memory card). Everything can be recreated.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`). Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A | CIRCLE |
| B | CROSS |
| X | TRIANGLE |
| Y | SQUARE |
| SELECT | SELECT |
| START | START |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
| L | L1 |
| R | R1 |
| L2 | L2 |
| R2 | R2 |
| L3 | L3 |
| R3 | R3 |
