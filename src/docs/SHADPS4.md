## Core
`src/cores/sony-ps4` (not started: this file is the plan and the measurement), based on shadPS4 (GPL-2.0-or-later,
`src/licenses/shadps4.md`). The method is "How to port an emulator" in `INFRASTRUCTURE.md`. The root `shadPS4/` folder holds
the clean clone and is never edited.

## Source
```
repository    https://github.com/shadps4-emu/shadPS4
branch        main
commit        e2481d4d6d130297877919270f458fbc2b470e99
date          2026-12-14
```
The AppImage used for the first test (`Shadps4-sdl.AppImage`, v0.21.0, revision 11557f2) is older than this clone. A PKG is
extracted with `src/tools/ps4_pkg.py` (`PS4PKG.md`) and can be packed into a read-only `.tar` with `src/tools/folder_tar.py`.

## Size after the cuts (measured 2026-12-14)
Lines of `.cpp`, `.h`, `.inc` and GLSL under `shadPS4/src` (comments and blank lines included), by folder:
```
whole src                                   324,921
cut: imgui 8,003, sdl_window and main 882, input 2,600 (frontend), shadnet 1,759, core/net 5,813,
     core/devtools 8,709, core/ipc 262                                              28,028
cut: core/libraries with no use in a game run (np 41,595, ime 18,514, network 8,438, net 7,133, usbd 3,646,
     camera, hmd, move, vr_tracker, voice, remote_play, share_play, companion, live streaming, screenshot,
     video recording, content export, the dialogs, mouse, keyboard, music, gesture, razor, rudp)  92,320
kept                                        204,571
  shader_recompiler                          39,959
  video_core (amdgpu 6,822, renderer_vulkan 13,044, texture_cache 4,795, buffer_cache 2,414,
              host_shaders GLSL 4,548)       32,735
  core/libraries kept                        93,237   (kernel 18,948, font 16,807, system 10,114, audio 5,820, save_data 4,566,
                                                       ngs2 4,404, gnmdriver 4,304, videodec 4,091, audio3d 4,063, ajm 3,755,
                                                       avplayer 3,250, libc_internal 2,348, the rest 15,000)
  core (kernel 11,900, file_sys 4,751, loader 1,366, file_format 1,534, aerolib, top files 7,362)   27,051
  common                                     10,489
  emulator                                    1,100
```
Pushing the cuts as far as they go (no `font`, no `system` dialogs, no `audio3d`, no `videodec`, no `avplayer`) still leaves
about 165,000 lines, more than five times the 30,000 of the rule. **Decision: C++ compiled by `zig c++`, like Eden, PCSX2 and
Xenia, with no size limit.** What is written is the glue (`ps4_core/glue.cpp`, about 700 lines like Eden's) and `core.zig`. This
follows the decision of the project owner for Eden and PCSX2 and needs the owner's confirmation for the PS4.

Compiled third-party code of the CMake build (2,430 compile commands in all, 456 of them the emulator): `zydis`, `sirit`,
`xxhash`, `zstd`, `pugixml`, `miniz`, `LibAtrac9`, `aacdec` (fdk-aac), `libpng`, `zarchive`, `tracy`, `spdlog`, `fmt`, `zlib`,
and FFmpeg for the video decoders. Not needed in a core: SDL3 (302 files), OpenAL, libusb, libressl (514), protobuf (400),
abseil (152), miniupnp, hwinfo, freetype, imgui, glslang (shaders are compiled at build), CLI11, ImGuiFileDialog, discord-rpc.

## State
- Done: the clone, its 46 submodules (`git submodule update --init --depth 1`; `externals/sirit` needs `--recursive`), the
  CMake configure (`-G Ninja`, clang from `/usr/lib/llvm22/bin`, `-DENABLE_DISCORD_RPC=OFF -DENABLE_UPDATER=OFF`) with
  `compile_commands.json`, the host shader headers (`ninja host_shaders`) and the header closure of every source (`clang -M -MG`,
  977 headers of `src` and 41 of `ffmpeg-core`). Nothing is copied into `src/cores/sony-ps4` yet.
- First run of South Park: The Stick of Truth (CUSA04768) with the shadPS4 AppImage reaches the "Startup Movies" thread and spins
  on `sceUltReaderWriterLockLockRead` and `sceUltReaderWriterLockUnlockRead`. shadPS4 has no libSceUlt, so those imports are
  stubs that return zero. A game that needs it will not boot in the core either until the library exists (new code, not a
  port).

## Host CPU (`cpu/x86_64`, `cpu/arm64`, `cpu/riscv64`)
The PS4's CPU is x86-64 and shadPS4 runs the game's code natively, so only x86-64 hosts can run this core. Everything that
depends on the architecture goes in `cpu/x86_64` (found by searching `xbyak`, `__x86_64__`, `rdtsc` and intrinsics): the guest
code patcher `core/cpu_patches.cpp` (3,281 lines, Xbyak and Zydis), `core/tls.cpp` and `core/signals.cpp` (TLS and signal
contexts), `common/rdtsc.*`, `common/spin_lock.cpp`, `common/native_clock.*`, `common/signal_context.cpp`,
`core/libraries/kernel/threads/stack_asm.cpp`, `core/libraries/fiber/fiber_context.cpp` and the x86 parts of
`core/kernel/self_patches.cpp`. `cpu/arm64` and `cpu/riscv64` stay empty: a PS4 on those hosts needs an x86-64 guest
emulator, which is new code, not a port. Other architectures do not exist in shadPS4's tree to delete; its Windows, macOS and
Android code is deleted with the rest of the non-Linux code.

## Plan
1. Core folder: `core.zig` with the Core API, `sources.zon` generated from `compile_commands.json` for the kept sources and
   the compiled libraries above, `ps4_core/glue.cpp`. Generated files (host shaders, `scm_rev.cpp`, `cmrc`) are fixed copies.
2. Replace `sdl_window.cpp`, `main.cpp` and the SDL audio and input with the frontend: a hidden window for the Vulkan surface,
   an audio sink for `core_get_audio`, a pad fed by the button mask and the right stick, the options of the frontend.
3. The game: the frontend maps the file, so the core reads the PS4 folder from memory (a `.tar`; the extension is an open
   decision, `tar` is generic) and mounts it as `/app0` through a memory file system. `param.sfo` gives the title.
4. Video: shadPS4's Vulkan renderer uses the frontend's device (`core_set_vulkan`); it needs the extensions listed in
   `INFRASTRUCTURE.md` plus the ones shadPS4 asks for. The first version may read the picture back.
5. Cuts: the feature review table of the core (np, trophies, save data dialogs, ime, network, camera, VR, USB, the debugger and
   the developer tools), each one decided and built before and after. A cut library leaves a stub that returns an error code
   the game can handle, never zero for a service that has to answer.
6. Open for the owner: whether `font`, `ngs2`, `audio3d`, `ajm`, `videodec` and `avplayer` stay (games use them; ~45,000 lines),
   FFmpeg as system libraries (like Eden) or built from `externals/ffmpeg-core`, and the libSceUlt implementation.
