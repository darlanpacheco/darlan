## Core
`src/cores/sony-ps4` (runs South Park in the frontend, see "State by step"), based on shadPS4 (GPL-2.0-or-later,
`src/licenses/shadps4.md`). The method is "How to port an emulator" in `INFRASTRUCTURE.md`. The `tmp/shadPS4/` folder holds
the clean clone and is never edited.

## State by step (2026-12-15)
The core was restarted from the clean clone and built one step at a time (the first one is in git as `sony-ps4-old`, commit `a9510ec0`),
testing the game in the frontend after each step (`frontend --core ../builds/linux/cores/sony-ps4.so <game>.tar`).
The game is the `.tar` (make it with `dgame tar`).

- **Step 1, build as it is: done.** `dport import` makes the core from the CMake build of the clone: it reads
  `compile_commands.json`, finds the headers of each source with `clang -M -MG`, copies sources to `src/cores/sony-ps4`, headers to
  `src/include/sony-ps4` and third-party code to `src/libs/sony-ps4`, and writes `sources.zon`. It is for the first import only:
  it copies the upstream over every file, and refuses to run on an existing core without `--force`. Last call (from the root, with
  the CMake build of the clone in `<build>`; `-a` adds our own sources):
  `dport import -u shadPS4 -b <build> -k sony-ps4 -s libressl -s sdl3 -s openal-soft -s glslang -s miniupnp=/usr/include/miniupnpc -s libusb=/usr/include/libusb-1.0 -t protobuf=libprotobuf -t protobuf=utf8_range -t protobuf=utf8_validity -x src/imgui/renderer/generated_fonts -x externals/glslang -x externals/imgui/misc -d include -a src/cores/sony-ps4/ps4_core/glue.cpp -l SDL3 -l openal -l avformat -l avcodec -l avutil -l swscale -l swresample -l ssl -l crypto -l usb-1.0 -l uuid -l miniupnpc`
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
      sticks). `GameControllers::TryOpenControllers` connects the first user's pad; `ps4_set_players` connects up to 4 and logs in a user for each.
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
  - Step 3: the game is only a `.tar` made from the extracted folder. A `.pkg` is not read by the core: port `dgame pkg`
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
  - `dport clean -r` bug found: it deletes files that other files include by name (`.c` unity files of FreeType, `.ipp` of
    Boost.Asio, `.S` of zstd, `spirv.hpp11`). 127 were restored from git. The tool must keep every file named in an `#include`.
  - Step 5, layout: `dport clean -k sony-ps4`, `dport strip`.
  - Step 6, speed: `FRONTEND_PROFILE=1`, `dport perf`; the `.tar` is mapped whole and `Map` copies each range into the guest.
  - Last: check the license files (`src/licenses/shadps4.md`, `sony-ps4-notices.md`).
- **Deviations from the upstream:** AVX-512 off in zlib-ng; the generated ImGui font files are stubs; `ajm_aac.cpp` and
  `libpng/intel/*.c` include `"externals/..."` rewritten; protobuf is only `libprotobuf` and `utf8_*`; OpenAL, OpenSSL,
  libusb, miniupnpc and FFmpeg are the system's; `Emulator::Run` returns instead of `quick_exit`; guest threads leave with
  `_longjmp` (`core/thread.cpp`, both the guest-stack and the plain start); `SetObjectName` does nothing when the frontend's
  instance has no `VK_EXT_debug_utils`; the SDL parts listed above are cut.

## Fixed 2026-12-22: the core lost the GPU under Arcadia
MangoHud submitted its overlay to the queue the core uses (cause and fix in `EDEN.md`, "Vulkan mode"). Test: South Park under
`mangohud`, 2 of 2 runs of 60 s kept running (13,000 log lines; before, it stopped at 1,800), no `Xid`, no device loss. The
picture was not looked at. The history follows.

## History: the core loses the GPU under Arcadia
The core loses the GPU (2026-12-15). Run through Arcadia (`mangohud frontend --core sony-ps4.so south-park.tar`): the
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

## Source
```
repository    https://github.com/shadps4-emu/shadPS4
branch        main
commit        e2481d4d6d130297877919270f458fbc2b470e99
date          2026-12-14
```
The AppImage used for the first test (`Shadps4-sdl.AppImage`, v0.21.0, revision 11557f2) is older than this clone. A PKG is
extracted with `dgame pkg` (`PS4PKG.md`) and can be packed into a read-only `.tar` with `dgame tar`.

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

## Host CPU (`cpu/x86_64`, `cpu/arm64`, `cpu/riscv64`)
The PS4's CPU is x86-64 and shadPS4 runs the game's code natively, so only x86-64 hosts can run this core. Everything that
depends on the architecture goes in `cpu/x86_64` (found by searching `xbyak`, `__x86_64__`, `rdtsc` and intrinsics): the guest
code patcher `core/cpu_patches.cpp` (3,281 lines, Xbyak and Zydis), `core/tls.cpp` and `core/signals.cpp` (TLS and signal
contexts), `common/rdtsc.*`, `common/spin_lock.cpp`, `common/native_clock.*`, `common/signal_context.cpp`,
`core/libraries/kernel/threads/stack_asm.cpp`, `core/libraries/fiber/fiber_context.cpp` and the x86 parts of
`core/kernel/self_patches.cpp`. `cpu/arm64` and `cpu/riscv64` stay empty: a PS4 on those hosts needs an x86-64 guest
emulator, which is new code, not a port. Other architectures do not exist in shadPS4's tree to delete; its Windows, macOS and
Android code is deleted with the rest of the non-Linux code.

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

## TODO
- TODO: the second queue. With one queue in the family the frontend and the core submit on the same `VkQueue`. To close: a lock the frontend and the core share, or a device with a second family.
- TODO: `sources.zon` has no generator; it was rebuilt by hand from `closure.json` after a script broke it. To close: keep the script in `tools` or document the groups.
- TODO: the `.pkg` is not read by the core. To close: port `dgame pkg` into the core so the frontend opens the `.pkg`, then test on a real fPKG.
- TODO: the system fonts and `sys_modules` folder. `sceFont` finds no system font (the fonts are Sony's and cannot be shipped) and `GetSysModulesDir` falls back to `~/.local/share/shadPS4/sys_modules`. To close: decide where they live (the core's cache folder) and try `libSceUlt` first.
- TODO: text input. With the IME cut a game cannot ask for text. To close: decide whether the Core API gets a text input call.
- TODO: notifications and trophy popups are dropped. To close: decide whether the Core API gets a message call.
- TODO: frame size. `core_get_info` says 1920x1080 and 16:9 only; the frame follows the video out buffer (1280x720, 3840x2160). To close: decide whether the Core API reports the aspect of every frame.
- TODO: input devices. Mouse, keyboard and camera are cut, there is no rumble, lightbar, gyro or touchpad. To close: decide which the Core API gets.
- TODO: audio. Only 48 kHz stereo; ports at another rate are not resampled and `core_get_audio` reads 800 frames per call. To close: resample every port and let the frontend ask for the count.
- TODO: `Emulator::Relaunch` (for `sceSystemServiceLoadExec`) re-executes the process, which a core must not do. To close: decide what a restart does inside the frontend.
- TODO: `SetObjectName` does nothing because the frontend creates the device without `VK_EXT_debug_utils`; to close: add it to `core_get_vulkan_needs`.
- TODO: the cuts of step 4 that are left: the `sceNet` P2P and socket layer, `http`, `ssl` and `netctl` (decide), the review table, the window title code in `emulator.cpp`.
- TODO: unify with the shared libraries (`dport clean -s`): `half`, `imgui`, `miniupnp`, `renderdoc`, `sirit`, `stb`, `zarchive`, `zydis`, `boost`. `fmt`, `pugixml`, `xxhash`, `zlib-ng`, `zstd`, `xbyak`, VulkanMemoryAllocator and the Vulkan headers are already the shared ones (`src/include/<lib>`, `src/libs/<lib>`). The headers of the core have flattened folder names (include depth 2): `a/b/c` became `a/b_c`.

## Internal resolution
Below the size the game draws at, the frontend keeps one pixel of each point of the height asked for. Above it, the core
draws the render targets and depth of the screen's size at a whole multiple (the smallest that reaches `RESOLUTION`, up to
4x), with viewports, scissors and fragment coordinates scaled; what goes to the game's memory is scaled back, so the game
reads the sizes it expects. The original has no such scaling: this is this project's own, and it is experimental.

Checked on 2026-12-26 with South Park: 1080 reaches character creation as before; at 2160 the screen targets are created
at 2x and the boot reaches "Press X to Begin" with no error in the log.

- TODO: images of other sizes (half-size effects, 960x540) stay at their size, and shaders that address a scaled image by
  pixel (`texelFetch`, `imageLoad` in compute) are not adjusted. Not done: first version. To close: scale those
  coordinates in the shader recompiler when a game shows the fault.

## Files and input
- **`.save`** (`~/.config/frontend/saves/sony-ps4/<game>.save`): one `.tar` of the game's `<user>/savedata/<title id>` folders (`ps4_core/save_tar.cpp`), repacked every 2 seconds; trophies are not in it.
- **System file** (`~/.config/frontend/system/sony-ps4/`): none asked. The firmware modules and fonts are read from the cache folder (see "Firmware modules").
- **Cache** (`~/.config/frontend/cache/sony-ps4`): the emulator's data folder (`common/path_util.cpp`), including `sys_modules` and `fonts` if the user puts them there.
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

## Save state (not done, later)

The core exports no `core_get_state` or `core_set_state`, and no original to port was found. Guest code runs natively
on host threads, so a thread can be stopped with guest and emulator frames mixed in one stack, which cannot be written
to a file and read in another run. Left for later by the owner (2026-12-27).
