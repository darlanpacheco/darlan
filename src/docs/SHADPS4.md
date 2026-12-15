## Core
`src/cores/sony-ps4` (running South Park in the frontend, see "Restart of the core"), based on shadPS4 (GPL-2.0-or-later,
`src/licenses/shadps4.md`). The method is "How to port an emulator" in `INFRASTRUCTURE.md`. The root `shadPS4/` folder holds
the clean clone and is never edited.

## Restart of the core (2026-12-15)
The first `sony-ps4` was removed (it is in the git history, commit `a9510ec0`, as `sony-ps4-old`); the sections below describe it. The new `src/cores/sony-ps4` starts again from the clean clone, one step at a
time, testing the game in the frontend after each step (`frontend --core builds/linux/cores/sony-ps4.so <game>.tar`).
The game is the `.tar` (make it with `src/tools/folder_tar.py`).

- **Step 1, build as it is: done.** `src/tools/port_sources.py` makes the core from the CMake build of the clone: it reads
  `compile_commands.json`, finds the headers of each source with `clang -M -MG`, copies sources to `src/cores/sony-ps4`, headers to
  `src/include/sony-ps4` and third-party code to `src/libs/sony-ps4`, and writes `sources.zon`. It is for the first import only:
  it copies the upstream over every file, and refuses to run on an existing core without `--force`. Last call (from the root, with
  the CMake build of the clone in `<build>`; `-a` adds our own sources):
  `python3 -I src/tools/port_sources.py -u shadPS4 -b <build> -c sony-ps4 -s libressl -s sdl3 -s openal-soft -s glslang -s miniupnp=/usr/include/miniupnpc -s libusb=/usr/include/libusb-1.0 -t protobuf=libprotobuf -t protobuf=utf8_range -t protobuf=utf8_validity -x src/imgui/renderer/generated_fonts -x externals/glslang -x externals/imgui/misc -d include -a src/cores/sony-ps4/ps4_core/glue.cpp -l SDL3 -l openal -l avformat -l avcodec -l avutil -l swscale -l swresample -l ssl -l crypto -l usb-1.0 -l uuid -l miniupnpc`
- **Step 2, boot through the frontend: done.** South Park: The Stick of Truth reaches its first picture.
- **Step 3, connect to the frontend: video, audio and input done; options, save and system files left.**
  - Video: `Instance` takes the frontend's instance and physical device (`core_get_vulkan_needs`: the extensions and the feature
    chain it computes), adopts the device on `core_set_vulkan` and submits on the second queue. `Presenter` has no swapchain and no
    ImGui: `Present` leaves the frame in `SHADER_READ_ONLY_OPTIMAL` and keeps the three newest frames out of the free queue (6 frames);
    `core_get_vulkan_frame` returns the newest whose fence is signaled.
  - Audio: `core/libraries/audio/frontend_audio_out.cpp` is the only backend. Each port mixes to stereo (the PS4 7.1 downmix), the
    guest waits one buffer period in `Output`, and `core_get_audio` reads the mix (100 ms at most per port). The PadSpk port is dropped.
  - Input: `ps4_set_input` and `ps4_set_stick_right` write the buttons and axes to the first controllers, ignored until the guest has
    loaded its libraries (the frontend sends input from the first frame, before the emulator has its clock). The frontend no longer
    sends the left stick as D-pad bits to a core that exports `core_set_stick_right`.
  - Options: `ps4_set_options` keeps the anisotropic level, which replaces the game's for the samplers that ask for anisotropy
    (`video_core/texture_cache/sampler.cpp`). The resolution scale is ignored: the guest renders at the size it chooses and the
    upstream has no upscaling.
  - Data folder: `~/.config/frontend/cache/sony-ps4` (`common/path_util.cpp`), the only path; the save and trophy migration
    dialog of the upstream is deleted.
  - Game: the `.tar` the frontend maps is the game. `core/file_sys/backends/tar_fs.cpp` (`TarBackend`, read-only, pax and GNU long
    names, `MmapPolicy::Copy` like the `.zar` backend) serves `/app0` and `/hostapp` from those bytes; `ps4_load` hands them to
    `SetMemoryGame` and `Emulator::Run` boots `memory:game.tar/eboot.bin`. `PS4_GAME_DIR` is gone.
  - SDL: the core does not link SDL3 any more (`nm -D` shows no `SDL_` symbol, `ldd` no `libSDL`). What took its place:
    - Window: `window.cpp` (`Frontend::Window`) has only the size, the end of the run and a thread that polls the 4 pads every 4 ms.
    - Pad: `GameController` has no `SDL_Gamepad`; no rumble, light bar, battery or gyro from a device (the frontend sends buttons and
      sticks). `GameControllers::TryOpenControllers` connects the first user's pad.
    - Keyboard and mouse: `sceKeyboardReadState` returns no key, the mouse library takes no events, the key-binding
      files (`input/input_handler.cpp`, `input/input_mouse.cpp`) are deleted; the IME keyboard API (`ime_keyboard.cpp`) opens and
      answers but lists no keyboard.
    - ImGui: `imgui_impl_sdl3.cpp` is replaced by `imgui_impl_frontend.cpp` (display size, time, and the first user's pad as the
      navigation); the `big_picture` UI (its own SDL renderer) is deleted.
    - Audio: the microphone is silence (`frontend_audio_in.cpp`); trophy, notification and music-player sounds go through
      `PlayFrontendEffect` into the same mix the frontend reads; `sdl_audio_out.cpp` is deleted.
    - Camera: none attached. IPC (`core/ipc`), `main.cpp`, the swapchain and the "Config Migration" message box are deleted.
  - Save: `ps4_core/save_tar.cpp`. The frontend's save file is one `.tar` of the game's `<user>/savedata/<title id>` folders
    (title id read from the game's `param.sfo`). `ps4_load` restores it over the data folder; `ps4_get_save` repacks every 2 seconds
    and reports `changed` when the bytes differ. Trophies are not in it. Checked: change a file while running, the frontend
    writes it; delete the folder, the next run recreates it.
- **Left (2026-12-15), in order:**
  - Step 3: system files (`core_get_system`): `sys_modules` stays empty (the game runs on shadPS4's HLE libraries). The fonts
    are Sony's and cannot be shipped; the log warns "No dumped system fonts". `core_get_system` makes the file mandatory, so
    it is not used; the fonts are read from `~/.config/frontend/cache/sony-ps4/fonts` if the user puts them there. Decision to confirm.
  - Step 3: clean exit (2026-12-15): `ps4_unload` now calls `std::quick_exit(0)` (`Emulator::Shutdown` runs from `at_quick_exit`),
    because the frontend unmaps the core and the `.tar` right after `core_unload` while the guest threads still run. Built, not
    tested by closing the window (ESC) yet.
  - Step 3: the game is only a `.tar` made from the extracted folder. A `.pkg` is not read by the core: port `ps4_pkg.py`
    (PKG header, AES-XTS PFS, PFSC) into the core so the frontend can open the `.pkg` itself, then test it on a real fPKG.
  - Step 3: checked by running only: video, audio, the game from the `.tar`, the save. Not checked by hand after the SDL cut:
    buttons, left and right stick in the PS4 menus, audio.
  - Step 4, cuts. Done (2026-12-15): `core/devtools` and the whole `imgui/` folder are deleted; the dialogs (message, save data,
    error, invitation, NP profile, game custom data, commerce), the trophy and system notifications and the IME are the versions of
    the first core (`808d1ecf^`, `sony-ps4-old`): they keep their state and answer by themselves, with no drawing (the IME is
    only its API, the keyboard, dictionary and composition files are deleted); `font_internal.cpp` has no bundled fallback fonts and
    only logs a warning; `np_handler/shadnet_notify.h` has no-op `ShadNetNotify` and `InvitationPrompt`; `DebugState` stays with
    no window. `PublishStats` of the staging pool is gone. Built and South Park compiled 16 pipelines and ran 40 s with no error.
  - Step 4, online cut (2026-12-15, "no online" decided by the owner): `shadnet/` (client, probe, generated protobuf) is deleted.
    `NpHandler` keeps its whole public interface (540 call sites) but `np_handler.cpp` is one file that answers offline, with the
    answers the upstream gives when no shadNet session exists: `ORBIS_NP_ERROR_SIGNED_OUT` for score, TUS, friends and
    authorization, empty lists, `false`, no-op for trophies and invitations; `IsPsnSignedIn` is always false. The nine other
    `np_handler_*.cpp` files are deleted. `np_matching2_mm.cpp` is the same: every `Mm*` request returns
    `ORBIS_NP_MATCHING2_ERROR_CONTEXT_NOT_STARTED`; the `shadnet::` payload builders of `np_matching2_internal` are deleted.
    OpenAL is cut: `openal_audio_out.cpp`, `audio3d_openal.cpp`, `AudioBackend::OpenAL` and `-lopenal` are gone (`audio3d` uses the
    frontend's ports). Built; South Park ran 40 s with 16 pipelines and no error.
  - Step 4, left: the P2P and socket layer of `sceNet` (`core/net`, `net_upnp`, `net_p2p`, `net_discovery`, `net_translate`) is
    kept, because `net.cpp`, `net_kernel`, `net_resolver` and `equeue` are built on `guest_net`; cutting it means rewriting the
    `sceNet` socket calls to answer "no network" (decide). `http`, `ssl` and `netctl` stay for the same reason (the NP toolkit of the
    game calls them). The shadNet settings (`shadnet_*`, `enable_upnp`, `p2p_port`) are still in `emulator_settings.h` and `user_manager.h`.
    The whole `AudioSettings` group (`audio_backend`, `sdl_*`, `openal_*`, the HRTF and output mode enums) and `mouse_sdl_handles`
    are deleted: no `SDL` name is left in the core. Still linked: `libssl`, `libusb`, `miniupnpc`.
    Window title code in `emulator.cpp`, Discord and the trophy server not looked at yet. Review table not written.
  - `core_clean.py -r` bug found: it deletes files that other files include by name (`.c` unity files of FreeType, `.ipp` of
    Boost.Asio, `.S` of zstd, `spirv.hpp11`). 127 were restored from git. The tool must keep every file named in an `#include`.
  - Open (2026-12-15), the core loses the GPU. Run through Arcadia (`mangohud frontend --core sony-ps4.so south-park.tar`): the
    game reaches 0 to 25 pipelines in 40 s and the log shows `Device lost during submit` / `during waiting for a frame` in about half
    of the runs (and once the process ended by itself: exit 133). The kernel logs NVIDIA `Xid 13` (Graphics Exception, class
    0xc7c0, compute) or `Xid 32` (corrupted push buffer) for `frontend` at those times. Measured:
    - control: the `nintendo-gba` core under `mangohud`, 6 runs of 15 s: no Xid, no device lost. The frontend alone is fine.
    - the blank frames are not the cause: with `DrawBlankFrame` off the device was lost in 3 of 6 runs, the same as with it on
      (3 of 6). With it off the game always reached 14 pipelines (with it on, most runs stayed at 0), and the loss happens on the
      `GpuComm` thread, that is, on the game's own GPU work, right after the pipelines of the first scenes are compiled. (An earlier
      note here said the fault came before the game drew anything; that was wrong, the blank frames hid the game's work.)
    - the guest's address ranges do not overlap any mapping of the NVIDIA driver (checked in `/proc/<pid>/maps` of the frontend,
      with and without `mangohud`).
    - it is not the frontend reading the frames: with `core_get_vulkan_frame` returning nothing, 3 of 6 runs still lost the device
      (3 of 6 with frames too).
    - the queue is now locked with one mutex in `Instance` (`GetQueueMutex`), shared by `Scheduler::SubmitExecution` and the
      `bindSparse` of `BufferCache::SubmitPendingArenaBinds` (the only two users of the queue; the upstream has no lock). It did not
      remove the fault: 4 of 8 runs still lost the device afterwards.
    - with a `waitIdle` after every submit, 4 of 8 runs lost the device, always before any game pipeline was bound (no draw or
      dispatch of the game yet), at tick 1, 9, 34 and 48 on different schedulers. So it is not a game draw or dispatch; it is
      other work of the core (the first submits).
    Not found yet: what in the core makes the GPU fault so early. No validation layer is installed on the test machine. Next: find what the
    first submits contain (texture and buffer cache setup, the fault manager's compute pass, the blank frames) by turning each
    off in turn; the core does not use `VK_EXT_external_memory_host`. The owner saw the picture on 2026-12-15; it freezes at some moment (the device loss).
  - Step 5, layout: `core_clean.py -c sony-ps4`, `strip_comments.py`.
  - Step 6, speed: `FRONTEND_PROFILE=1`, `core_perf.py`; the `.tar` is mapped whole and `Map` copies each range into the guest.
  - Last: check the license files (`src/licenses/shadps4.md`, `sony-ps4-notices.md`).
- **Deviations from the upstream:** AVX-512 off in zlib-ng; the generated ImGui font files are stubs; `ajm_aac.cpp` and
  `libpng/intel/*.c` include `"externals/..."` rewritten; protobuf is only `libprotobuf` and `utf8_*`; OpenAL, OpenSSL,
  libusb, miniupnpc and FFmpeg are the system's; `Emulator::Run` returns instead of `quick_exit`; guest threads leave with
  `_longjmp` (`core/thread.cpp`, both the guest-stack and the plain start); `SetObjectName` does nothing when the frontend's
  instance has no `VK_EXT_debug_utils`; the SDL parts listed above are cut.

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
and FFmpeg for the video decoders. Not needed in a core: SDL3 (302 files), OpenAL, imgui, glslang (shaders are compiled at build), CLI11, ImGuiFileDialog, discord-rpc.
(Later in the same day libusb, libressl, miniupnp, protobuf, abseil and hwinfo turned out to be needed: see "Link state".)

## State
- Done: the clone, its 46 submodules (`git submodule update --init --depth 1`; `externals/sirit` needs `--recursive`), the
  CMake configure (`-G Ninja`, clang from `/usr/lib/llvm22/bin`, `-DENABLE_DISCORD_RPC=OFF -DENABLE_UPDATER=OFF`) with
  `compile_commands.json`, the host shader headers (`ninja host_shaders`) and the header closure of every source (`clang -M -MG`,
  977 headers of `src` and 41 of `ffmpeg-core`). Nothing is copied into `src/cores/sony-ps4` yet.
- First run of South Park: The Stick of Truth (CUSA04768) with the shadPS4 AppImage reaches the "Startup Movies" thread and spins
  on `sceUltReaderWriterLockLockRead` and `sceUltReaderWriterLockUnlockRead`. shadPS4 has no libSceUlt, so those imports are
  stubs that return zero. A game that needs it will not boot in the core either until the library exists (new code, not a
  port).

## Stage 1 state (2026-12-14)
`builds/linux/cores/sony-ps4.so` (35 MB, ReleaseFast) builds and exports the Core API. All 754 sources of `sources.zon` compile and link
with `zig c++`. The glue (`src/cores/sony-ps4/ps4_core/glue.cpp`) is an empty skeleton: it loads nothing, runs nothing and returns
no video, no audio and no save. It still has the SDL window, the SDL audio and the SDL input of the original inside the sources.
Done: `src/cores/sony-ps4` (sources, `sources.zon` with the flag groups of `compile_commands.json`, `core.zig`), headers in
`src/include/sony-ps4/src`, third-party code in `src/include/sony-ps4/<lib>` and `src/libs/sony-ps4/<lib>`, the GLSL in `shaders/`,
the compiled shader headers in `src/include/sony-ps4/generated`. Every comment was removed with `src/tools/strip_comments.py` and the
license headers are kept in `src/licenses/sony-ps4-notices.md` (833 unique notices).
Shared copies used without a copy: `xbyak`, `vulkanmemoryallocator`, `vulkanheaders`. The shared `vulkanheaders` was updated from
345 to 363 (the version the system has, needed for `vulkan.hpp`); `boost` is the core's own 1.92 in `src/include/sony-ps4/boost`
(the shared one is 1.84 and lacks headers).
Flags changed from the original build (the Zig driver looks in `/usr/include` before `-isystem`): every `-isystem` became `-I`,
`-Isrc/include` is last, `-fPIE` became `-fPIC`, `-iquote` replaces the `-I` of the folder of each source (the kernel `errno.h`
hid the one of libc++), `-Wno-date-time` (fdk-aac).
Deviations from the original (all to document in the final review): zlib-ng has no AVX-512 code (the Zig driver ignored `-mavx512*`; it
falls to AVX2), `ffmpeg`/`avcodec` stay as system libraries (the 7 files of `np` that include `shadnet.pb.h` were restored, see "Link state").
Not done: `core_clean.py -c sony-ps4 -r` (1,151 unused files, 20.5 MB): run it after the glue is real, because the glue will use
headers that look unused now (the emulator entry points, the pad, the video out).
Missing for a first picture: libSceUlt (South Park stops there; it is new code, not a port), the Vulkan of the frontend (no window,
no surface, no swapchain: `core_set_vulkan` gives the instance, device and queue, the core renders in its own image and hands it over
with `core_get_vulkan_frame`, as the N64 core does; the files to change are `vk_instance`, `vk_platform`, `vk_swapchain` and
`vk_presenter`), the audio out to the frontend, the pad from the mask of the frontend, the file system of the game.
To unify (`core_clean.py -s`): `fmt`, `half`, `imgui`, `miniupnp`, `pugixml`, `renderdoc`, `sirit`, `stb`, `xxhash`, `zarchive`,
`zlib-ng`, `zstd`, `zydis`, `boost`, which other cores keep in their own folders.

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

## Files and input
- **`.save`** (`~/.config/frontend/saves/sony-ps4/<game>.save`): TODO: decide. Today the glue is an empty skeleton.
- **System file** (`~/.config/frontend/system/sony-ps4/`): TODO: decide.
- **Cache** (`~/.config/frontend/cache/sony-ps4`): TODO: decide.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`). Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A (east) | CIRCLE |
| B (south) | CROSS |
| X (north) | TRIANGLE |
| Y (west) | SQUARE |
| SELECT | SHARE |
| START | OPTIONS |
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

## TODO
- TODO: the game format of the PS4 core. Idea: one read-only archive that is only the files of the extracted game folder joined (`src/tools/folder_tar.py` already makes this: an uncompressed tar, fixed dates, read-only). The game file never holds a cache, a save or a setting; those live in `~/.config/frontend/saves/sony-ps4` and `cache/sony-ps4`. Not done now because the format is not decided (the owner will define it) and the core does not read any game yet. To close it: decide the format, and how the core reads it. A PS4 game is about 5 GB (South Park: 5.2 GB). The frontend maps the game file (`api.file.map` in `native.zig`) and gives the core a pointer, so the core reads the archive in place and no copy is made; check that the mapping works for a file this size.
- TODO: the `vulkanheaders` upgrade 345 to 363 touches every core that uses it (Eden, PCSX2). Not checked because only the PS4 core was built. To close: rebuild `nintendo-switch` and `sony-ps2` and run one game each.

## UI removed from the core (2026-12-14)
The emulator's own interface does not belong in a core (the frontend has the window, the menus and the input). Done in the sources:
- `core/devtools` (the debug windows) and the whole ImGui layer (`imgui/`) are gone. The frame dump of `debug_state.cpp` stays without a window.
- The dialogs keep their HLE state and answer by themselves when they open, because there is nothing to click: message dialog (button OK),
  save data dialog (OK), error dialog (finished), invitation, NP profile and game custom data dialogs (canceled by the user), commerce dialog
  (canceled), PS Store icon (no-op). Progress bars stay open until the game closes them.
- Trophy and system notifications are no-ops (`AddTrophyToQueue`, `AddNotificationToQueue` and the others only return).
- The IME is only its API: every `sceIme*` returns `NOT_OPENED` or `OK` and `sceImeDialog*` finishes as canceled. The on-screen keyboard, the
  dictionaries, the composition and the keyboard layouts (about 14,000 lines) are removed.
- The bundled fallback fonts (23 MB of Noto Sans data that came with ImGui) are not copied; `font_internal.cpp` has the table with empty entries.

## TODO
- TODO: text input. With the IME cut a game cannot ask the player for text (names, search). Not done now because the frontend has no text input
  and the Core API has no call for it. To close: decide whether the frontend gets a text input call (`core_get_text_request` and
  `core_set_text`) and write the IME on it.
- TODO: fonts. The `sceFont` library found no system font and used the bundled Noto Sans; now it finds none. To close: decide whether the
  fonts come as system files in `~/.config/frontend/system/sony-ps4/` (PS4 system fonts) and read them from there.
- TODO: notifications and trophy popups. The game's popups (trophy unlocked, friend online) are dropped. To close: decide whether the Core API
  gets a message call so the frontend can show them.
- TODO: the second queue. The frontend gives the core a second queue of the same family only when the family has two or more; on a GPU with
  one queue in the family (some integrated GPUs) both use the same queue, and the draw threads of shadPS4 can submit while the frontend
  submits. To close: a lock the frontend and the core share, or a device with a second family.
- TODO: pacing of the frames. The core keeps the latest finished frame and the frame the frontend is reading (5 frames in all), and the frontend
  waits for the fence of the frame before it reads it. The frontend must not read the image after the next `core_run_frame` starts; check how
  many frames the frontend keeps in flight (`gpu.zig` has one fence).
- TODO: frame size. The frame has the size of the video out buffer (1920x1080, 1280x720, 3840x2160); `core_get_info` says 1920x1080 and 16:9
  only. To close: decide whether the Core API reports the aspect of every frame.
- TODO: input devices. Mouse, keyboard and camera are cut (the libraries answer "no device"), there is no rumble, no lightbar, no gyro and no
  touchpad (the Core API has no call for them), and the pad has the 16 buttons and 4 stick axes of the mask. To close: decide which of them
  the Core API gets.
- TODO: audio. The core plays 48 kHz stereo only: the ports downmix 7.1 with the PS4 formula, and the frontend reads 800 frames per call
  (60 per second). Ports that open at another sample rate are not resampled; the music player resamples. To close: resample every port and read
  as many frames as the frontend needs (`core_get_audio` has no argument for it).
- TODO: the launcher. `ipc` (the connection with the shadPS4 launcher), `input_handler` (key bindings, hotkeys, config of the pad) and the
  migration questions of old shadPS4 configs are removed. `Emulator::Relaunch` (the restart of the process for `sceSystemServiceLoadExec`)
  still re-executes the process, which a core must not do. To close: decide what a restart does inside the frontend.
- TODO: online. `np_handler`, `shadnet`, the `net` upnp, `ssl` and `http` are in the core and link, but nothing was tested online. Decide whether online is cut (the `np` services answer offline) or kept.

## Architecture of the core (2026-12-14)
- **Vulkan.** `core_get_vulkan_needs` runs `Instance::PlanDevice` on the physical device of the frontend: it lists the extensions and builds the
  chain of feature structs that `CreateDevice` of shadPS4 built, and the frontend creates the device. `Instance` receives the handles
  (`FrontendContext`) and owns none of them (the destructor releases the handles). `vk_platform.cpp` (instance, surface and debug messenger) and
  `vk_swapchain.cpp` are removed; the Tracy GPU context and the Vulkan debug messenger are not created.
- **Frames.** `Presenter` has no window, swapchain or ImGui. `PrepareFrame` draws the game with the post processing pass into one of 5 frames of
  the size of the video out buffer (B8G8R8A8_UNORM); `Present` moves it to `SHADER_READ_ONLY_OPTIMAL`, signals the fence of the frame and
  publishes it as the latest. `core_get_vulkan_frame` waits the fence of the latest frame and pins it until the next `core_run_frame`.
  `PrepareLastFrame` returns null and `Present` of a reused frame does nothing (they only refreshed the overlay of the window). The splash
  image of the game is not shown; HDR is off.
- **Pad.** `ps4_set_input` turns the mask into `GameController::Button` and `Axis` calls (`input/controller.cpp` has no SDL); the port connects
  to the user of the same player index when the first state arrives.
- **Audio.** `core/libraries/audio/frontend_audio_out.cpp` replaces the SDL and OpenAL backends: each port converts the guest buffer to stereo
  and keeps it in a ring (the guest thread still waits one period, as the SDL backend did) and `PullFrontendAudio` mixes the rings and the music
  player streams. Audio in is a silent null device. `audio3d` uses the same ports (the OpenAL audio3d is removed).
- **Not done here.** `ps4_load` does not load the game (the game format is a TODO), `ps4_get_save` returns nothing, `ps4_set_options` ignores the
  resolution scale and the anisotropy, and `Emulator::Run` is not called by anyone yet.
- TODO: the game format. `ps4_load` reads the temporary environment variable `PS4_GAME_DIR` (a folder with `eboot.bin`) and calls `Emulator::Run`; the content received by `core_load` is ignored. Remove the variable when the game format exists.
- TODO: debug names of Vulkan objects. `SetObjectName` does nothing because the frontend creates the device without `VK_EXT_debug_utils`; add the extension to `core_get_vulkan_needs` to bring the names back for RenderDoc.
- TODO: thread exit. `NativeThread::Exit` leaves a guest thread with `_longjmp` to the point saved in `StartOnGuestStack`, because `pthread_exit` unwinds with the system libgcc_s and the core carries the libunwind of zig c++, so the contexts mix and the thread jumps to garbage. C++ destructors of the host frames between the guest and `Exit` do not run; check that no HLE function holds a lock there.

## Link state (2026-12-14)

The core links with no undefined symbol outside the system libraries and `dlopen` passes. What changed from the first cut:

- System libraries (`.libs`): `avformat`, `avcodec`, `avutil`, `swscale`, `swresample`, `ssl`, `crypto` (OpenSSL 3, the headers of `/usr/include/openssl`, not the libressl ones), `usb-1.0`, `uuid`, `miniupnpc`. The `abseil` and `protobuf-lite` sources are compiled in the core (`src/libs/sony-ps4/{abseil-cpp,protobuf}`, headers in `src/include/sony-ps4`); `flags`, `random`, `log/flags`, `log/initialize` and the gtest matchers of `abseil` are left out.
- `shadnet/shadnet.pb.cc` and `include/sony-ps4/generated/shadnet.pb.h` were generated with the system `protoc` 36.2 and then edited to match the vendored runtime (36-dev): `PROTOBUF_VERSION` 7036000 and `TcParser::GenericFallbackLite` instead of `MpUnknownFields`. Regenerating them needs the same two edits.
- Restored from upstream: `np_handler/*.cpp` (10 files), `np_matching2_*.cpp`, `shadnet/{client,server_probe}.cpp`, `hwinfo` (`src/libs/sony-ps4/hwinfo`).
- `core/amd_tables.cpp` replaces `cmrc` (the zstd tables of `rcp` and `rsqrt` as arrays; `cpu_patches.cpp` reads `AmdTables`).
- `np_handler/shadnet_notify.h`: `ShadNetNotify::Push` and `InvitationPrompt::{Push,Dismiss}` do nothing (the ImGui layers are gone). Friend, invitation and online notices are lost.
- `-Isrc/include` must be the last flag of every group: before it, `vulkan/vulkan.h` of the shared folder (old) hides the one of `vulkanheaders`.
- The temporary game: `ps4_load` reads `PS4_GAME_DIR`, so a `.tar` of the arcadia is accepted by the frontend but not read.

## Running in the frontend (2026-12-14)

- The frontend executable must be PIE (`exe.pie = true` in `builders/build_desktop.zig`): the guest maps 0x400000 to 0x54FFFFFFFFFF with `MAP_FIXED`, and a non-PIE executable at 0x1000000 was overwritten (the heap broke). It applies to every core.
- A guest thread leaves with `_longjmp` (see the TODO on thread exit), never with `pthread_exit`.
- State: South Park (CUSA04768) boots, compiles pipelines and the presenter publishes 1920x1080 frames, but the window stayed one dark grey (15,15,15). It is not known if that is the frontend background or the first frame of the game; the game loops on the `sceUltReaderWriterLock*` stubs (libSceUlt is not ported).

## Firmware modules (`sys_modules`)

shadPS4 can load some PlayStation 4 firmware modules. They are not part of the repository or of the core: each owner dumps them from a legally owned PlayStation 4 (the shadPS4 wiki explains how) and places them in the `sys_modules` folder. The core mounts that folder at `/system/common/lib` and at `/<sandbox>/common/lib` (`emulator.cpp`). The supported modules are:

| | | | |
| --- | --- | --- | --- |
| `libSceAt9Enc.sprx` | `libSceAudiodec.sprx` | `libSceAudiodecCpu.sprx` | `libSceAudiodecCpuDdp.sprx` |
| `libSceAudiodecCpuDtsHdLbr.sprx` | `libSceAudiodecCpuHevag.sprx` | `libSceAudiodecCpuM4aac.sprx` | `libSceAvPlayer.sprx` |
| `libSceAvPlayerStreaming.sprx` | `libSceBeisobmf.sprx` | `libSceBemp2sys.sprx` | `libSceCesCs.sprx` |
| `libSceFont.sprx` | `libSceFontFt.sprx` | `libSceFreeTypeOl.sprx` | `libSceFreeTypeOptOl.sprx` |
| `libSceFreeTypeOt.sprx` | `libSceJpegDec.sprx` | `libSceJpegEnc.sprx` | `libSceJson.sprx` |
| `libSceJson2.sprx` | `libSceLibcInternal.sprx` | `libSceNgs2.sprx` | `libScePngEnc.sprx` |
| `libScePsmKitSystem.sprx` | `libSceRtc.sprx` | `libSceRudp.sprx` | `libSceSystemGesture.sprx` |
| `libSceUlt.sprx` | `libSceWkFontConfig.sprx` | `libSceXml.sprx` | `libSceDepth.sprx` |
| `libScePadTracker.sprx` | `libSceMoveTracker.sprx` | | |

- **`libSceUlt.sprx` is on the list.** South Park loops on the `sceUltReaderWriterLock*` stubs because the module is missing; with the dumped module in `sys_modules` the game may pass that point without any libSceUlt code in the core. Not tried yet (the test machine has no dumped modules).
- TODO: the `sys_modules` folder. `GetSysModulesDir` falls back to `~/.local/share/shadPS4/sys_modules` (the user path of shadPS4), but the frontend keeps what belongs to a core in `~/.config/frontend/saves/sony-ps4` and `cache/sony-ps4`. Decide where the modules live (the user path of the core is still the shadPS4 one for every folder: `sys_modules`, `log`, `savedata`, `trophy`, `shader cache`) and make `GetUserPath` follow the frontend folders. To close: change the user root in `common/path_util.cpp` and document the final path here.
- TODO: try the dumped modules (`libSceUlt` first) and record which ones South Park loads.
- The firmware is the property of Sony: never put it in the repository, in a game `.tar` or in a release.

## TODO after the first run

- TODO: know whether the video reaches the frontend. `core_get_vulkan_frame` returns a 1920x1080 frame on every `core_run_frame`, but the window stayed one grey (15,15,15). To close: count the `Presenter::Present` calls with `is_game_frame` (temporary, remove after) or read one published frame back, and compare with the frontend background.
- TODO: the PIE executable and `vulkanheaders` 363 were only tried with the PS4 core. To close: build `nintendo-switch` and `sony-ps2` with `-Doptimize=ReleaseFast` and run one game of each.
- TODO: clean the core. The files copied after the strip (`np_handler`, `shadnet`, `hwinfo`, `abseil-cpp`, `protobuf`, `amd_tables.cpp`, `glue.cpp`) still have comments and the unused-file list is old. To close: `src/tools/strip_comments.py -c sony-ps4`, then `src/tools/core_clean.py -c sony-ps4 -u` and `-r`, then build again and check `nm -D --undefined-only`.
- TODO: `sources.zon` has no generator. It was rebuilt by hand from `closure.json` after a script broke it (it is in git only since the first sony-ps4 commit, so the old copy was lost). To close: keep the script that writes it in `src/tools` or document the groups.
