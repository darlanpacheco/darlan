## Core
`microsoft-360`: Xbox 360 (Xenia). The core folder is `src/cores/microsoft-360`.

## State (2026-12-16)
Source: Xenia Edge (`xenia-edge/`, untracked, only used to build and to take compile commands), imported with `dport import` into `src/cores/microsoft-360` (`sources.zon` from the CMake compile commands, headers in `src/include/microsoft-360`, libraries in `src/libs/microsoft-360`). `microsoft-360.so` is 37 MB (ReleaseFast); a full build takes 13 min, an edit of one file under 1 min. Needs `/usr/lib/llvm22/bin` first in PATH, and a blank line added to `builders/frontend/build.zig` after every `sources.zon` edit.

What works: Dark Souls boots, shows the autosave notice, and with Start/A reaches Create Character (tested headless with the hooks below, 60 core runs/s, `run` about 5 ms). Audio (a sink read by `core_get_audio`) and input (pad mask, right stick, keybinds) exist, and neither was heard or pressed by a person yet, only by the test hooks. The other games (Dark Souls II, GTA IV, SF IV, Elder Scrolls IV and V in `roms/microsoft-360`) are not tested.

Cleanup done: the 360 files no source includes were deleted; the UI data (ImGui fonts, window icon, locale) was cut to one byte each; capstone was cut (only `DumpMachineCode` used it). The folder went from 146 MB to 114 MB.

Layout (done 2026-12-24): the core folder holds only code, with `cpu/x86_64` (the x64 backend) and `platforms/linux` (the `*_posix.cc` and `system_gnulinux.cc` files); headers are in `src/include/microsoft-360`, third party sources in `src/libs/microsoft-360`. In `sources.zon` the two folders are `-I`, never `-isystem`: with `-isystem` the system `glslang` headers win over ours. `dport check -k microsoft-360` lists only the libraries that also exist elsewhere. Dark Souls reaches the autosave notice with the new layout; the other games were not run.

Next, in this order:
1. The rest of the generated shader bytecode as GLSL in `shaders/` (the ones of the internal resolution are done, see "Internal resolution"), and one copy of the libraries that also exist elsewhere.
2. Cuts that change behavior and need a decision (the kernel calls them): network (`asio`, `libjuice`, `miniupnp`, `mbedtls`, `secp256k1`, `xenia/net`, about 13 MB; answer "offline" in `xam_net`, `xsession`, `xam_live`), ImGui and the UI dialogs (`imgui`, `imgui_*dialog`, `profile_dialogs`), `microprofile`, `tomlplusplus`.
3. Video: done on 2026-12-28 (see "Video" below).
4. Saves: built and used with Dark Souls; restoring a save into an empty folder is still to check (see "Save" below).
5. Dialogs without a window: check the message box, device selector and achievements; the character name is always "Player" (a text input from the frontend is needed).
6. Review table of features, the license (`src/licenses`, Xenia is BSD), performance table (`dport perf`), the games above.

## Audio and input (glue.cc)
- Audio: `HostAudioSystem`/`HostAudioDriver` replace the nop driver. Each guest frame (6 channels, big-endian, one after the other) is downmixed to stereo (front 1.0, center and surround 0.707, LFE 0.5), resampled to 48000 Hz if the client uses another rate, and mixed with the other clients (SF IV registers two) in one float timeline of at most 200 ms. `core_get_audio` hands out, as s16, what every client has written; a client more than 1024 frames behind is not waited for. The semaphore is released at once; the pace comes from the audio worker's own clock. Checked by the owner in SF IV on 2026-12-24.
- Input: `HostInputDriver` has up to 4 pads, connected by `core_set_players`, each with a signed in profile ("Player", "Player 2"...), fed by the Core API mask (`core_set_input`, right stick by `core_set_stick_right`). Triggers are digital (L2/R2 = 255). Rumble is ignored. Keybinds: `core_get_keybinds` with the Xbox names (A B X Y BACK START D-pad LB RB LT RT L-STICK R-STICK). `GetKeystroke` (`XamInputGetKeystrokeEx`, which SF IV imports) is the one of `sdl_input_driver.cc`: key down, key up and repeat (400 ms, then every 100 ms), with the triggers and sticks as keys. Not ported: `DiscardKeystrokes` (the core draws no UI). A `keybinds/microsoft-360.ini` written before the core exported `core_get_keybinds` swaps A with B and X with Y: delete it and the frontend writes a new one.

## Headless dialogs and test hooks
- The core has no window and no ImGui drawer, so every XAM dialog that needs them used to crash the guest thread (read at +0x8). Dark Souls after the autosave notice calls `XamShowSigninUI`, and the screen stayed black for ever. Now: `glue.cc` creates a profile "Player" (default XUID, autologin) when none exists and logs it in before the launch; `XamShowSigninUI` without a drawer logs the first profile in and returns success; `xeXamShowDialog` returns false without a display window (the title gets a failure and no crash); `XamShowKeyboardUI` without a drawer returns the default text (the gamertag), so a character is called "Player". Other dialogs (message box, device selector, achievements) still have to be checked one by one.
- The log of the emulator is `~/.config/frontend/cache/microsoft-360/xenia.log`; `XENIA_LOG_LEVEL` is 0 error to 3 debug (default 2).
- `XENIA_TEST_PRESS=<frame>` presses A and Start for 20 frames every 240 frames after that frame, and `XENIA_TEST_DUMP=<prefix>` writes `<prefix><frame>.ppm` every 300 frames. They make a headless run possible; Dark Souls reaches Create Character and the hair menu at 5 minutes.

## Video
- The core draws on the frontend's Vulkan device (`ui/vulkan/vulkan_external.cc`), queue 0 of the graphics family. After each swap the guest output is copied to one of five images and `core_get_vulkan_frame` hands out the newest finished one. There is no CPU readback.
- A title that falls behind (Dark Souls when the GPU cannot keep up, at any scale) swaps to a front buffer it did not draw again, and the screen jumped back and forth. The command processor now keeps the picture when the front buffer of a swap had no resolve since its last swap and is not the one shown.
- `XENIA_TEST_DUMP` still reads the picture back through the CPU.
- After a state load Dark Souls halts one guest thread (access violation, guest tid 0x1D). Not fixed.

## Files and input
- Save (`xenia_core/save.cc`): the `.save` is a `.tar` of the running title's saved games
  (`content/<xuid>/<title>/00000001` and its `Headers`), its profile settings (`<title>.gpd`) and the `Account` of those
  profiles. It is checked every 2 seconds and packed again only when a file changed. It is restored before the
  emulator starts, only when the game has no saved games on disk: nothing on disk is deleted or overwritten. DLC and title updates are not in it.
- System file: none asked.
- Cache: `~/.config/frontend/cache/microsoft-360` (profile, content, `cache_host`, `xenia.log`).
- Buttons (`core_get_keybinds`): A B X Y, BACK, START, UP DOWN LEFT RIGHT, LB RB, LT RT (digital), L-STICK R-STICK; left stick analog, right stick by `core_set_stick_right`. Defaults are the ones of `BINDS.md` (A is Z / pad A, B is X / pad B, X is A / pad X, Y is S / pad Y).

## Internal resolution
The core draws at exactly the height of `RESOLUTION`, any from 120 to 4320, with the width in proportion: 1080 is 1920x1080, 1500 is 2667x1500, 480 is 853x480. Nothing is drawn bigger and reduced afterwards.

One pipeline serves every height, 720 included. The scale is the fraction height / 720 (`draw_resolution_scale.h`):
- A host pixel belongs to the guest pixel its center falls in. Images, viewports, scissors, clears, transfers and resolves all use that one mapping (`ToHost`, `ToGuest`). A whole scale gives the usual square blocks.
- EDRAM and resolved data in buffers keep a grid of `Layout()` x `Layout()` cells per guest pixel, the scale rounded up. Below 720 that is one cell, which holds the nearest host pixel.
- The cells of a group are in the order of the console's tiled memory. With one cell (720 and below) the resolved data is byte for byte guest memory, so it is written there and the processor, vertex fetch and linear textures read it directly. Above 720 it has its own memory and a reduced copy goes to guest memory (`resolve_downscale.comp`).
- The shaders receive the fraction as specialization constants 0 and 1. Everything that depends on it is in `shaders/scaled_address.glsl` and, for generated SPIR-V, `draw_resolution_scale_spirv.h`.
- A screen rectangle with MSAA is moved to whole host pixels (`SnapToHostPixels`), or a height that is not a multiple of 720 shows a line at its edge.

The resolve, clear, host depth and scaled texture load shaders are GLSL in `shaders/`. The build compiles them with `glslc` through the `shaders` line of `.modules` in `sources.zon`, and `gpu/scaled_shaders.zig` exports them to the C++. Textures the processor wrote have no scale and still use the compiled headers in `shaders_bytecode_vulkan_spirv`, the same at every height.

Limits:
- 2160 does not fit in 6 GB of video memory: Dark Souls runs out in game and the picture breaks. It was the same before this pipeline.
- Below 720 a guest pixel without a host pixel of its own is not drawn, so a pixel shader that exports to memory skips it.
- Between two render targets that share EDRAM at different positions, a height that is not a multiple of 720 can move the data by up to one host pixel.

Performance (2026-12-28, Dark Souls gameplay, RTX 3050 6 GB, Ryzen 5 4600G; new game pictures per second, the game is capped at 30). Noisy numbers: other programs were using the GPU.

| `RESOLUTION` | fps |
|---|---|
| 720 | 30 |
| 1080 | 21 to 25 |
| 1440 | 12 to 18 |
| 1500 | about 9 |

- TODO: full speed above 720. Not done: the GPU is the limit and no profile was made. 1500 costs much more than 1440, probably because its buffers use 3 x 3 cells per guest pixel instead of 2 x 2 (not confirmed). To close: profile the GPU time of 1080 and 1500 and reduce the most expensive passes.

## Save state

`core_get_state` and `core_set_state`, used by `AUTO-SAVE-STATE` and `AUTO-LOAD-STATE`. About 210 MB a game.

- `xenia_core/state_memory.cc`: the guest heaps, and the GPU is told all physical memory changed.
- `xenia_core/state_kernel.cc`: the object table with the same handles and guest addresses, and the guest threads.
  A thread is saved while it waits in a kernel call and is rebuilt by making that call again on a new host stack, so
  a save waits for a moment when every thread does. Events, semaphores and mutants are set from guest memory. The
  objects the new process made on its boot are kept where the file has the same one and dropped, never destroyed,
  where it does not.
- `xenia_core/state_gpu.cc`: the audio and GPU threads held meanwhile, the GPU registers and ring buffer, and the XMA
  contexts in use.
- `glue.cc`: a loaded state waits until run call 300, when the title is up.

Not saved: EDRAM and the bound shaders (redrawn each frame), sockets and timers the new process does not have, file
completion ports. A state of one build is refused only by `kStateVersion`: bump it when the format changes.

Checked with Dark Souls only, at the title screen and in character creation, never in gameplay: close, reopen on the
same screen, play on, close, reopen.

Seen with no save state code running: in some runs guest thread 0x1D ends in a host access violation (read at 0x1C),
and in some runs the game stays at the autosave notice or the Havok logo.
