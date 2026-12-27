## Core
`microsoft-360`: Xbox 360 (Xenia). The core folder is `src/cores/microsoft-360`.

## State (2026-12-16)
Source: Xenia Edge (`xenia-edge/`, untracked, only used to build and to take compile commands), imported with `dport import` into `src/cores/microsoft-360` (`sources.zon` from the CMake compile commands, headers in `src/include/microsoft-360`, libraries in `src/libs/microsoft-360`). `microsoft-360.so` is 37 MB (ReleaseFast); a full build takes 13 min, an edit of one file under 1 min. Needs `/usr/lib/llvm22/bin` first in PATH, and a blank line added to `builders/frontend/build.zig` after every `sources.zon` edit.

What works: Dark Souls boots, shows the autosave notice, and with Start/A reaches Create Character (tested headless with the hooks below, 60 core runs/s, `run` about 5 ms). Audio (a sink read by `core_get_audio`) and input (pad mask, right stick, keybinds) exist, and neither was heard or pressed by a person yet, only by the test hooks. The other games (Dark Souls II, GTA IV, SF IV, Elder Scrolls IV and V in `roms/microsoft-360`) are not tested.

Cleanup done: the 360 files no source includes were deleted; the UI data (ImGui fonts, window icon, locale) was cut to one byte each; capstone was cut (only `DumpMachineCode` used it). The folder went from 146 MB to 114 MB.

Layout (done 2026-12-24): the core folder holds only code, with `cpu/x86_64` (the x64 backend) and `platforms/linux` (the `*_posix.cc` and `system_gnulinux.cc` files); headers are in `src/include/microsoft-360`, third party sources in `src/libs/microsoft-360`. In `sources.zon` the two folders are `-I`, never `-isystem`: with `-isystem` the system `glslang` headers win over ours. `dport check -k microsoft-360` lists only the libraries that also exist elsewhere. Dark Souls reaches the autosave notice with the new layout; the other games were not run.

Next, in this order:
1. Generated shader bytecode as GLSL in `shaders/`, and one copy of the libraries that also exist elsewhere.
2. Cuts that change behavior and need a decision (the kernel calls them): network (`asio`, `libjuice`, `miniupnp`, `mbedtls`, `secp256k1`, `xenia/net`, about 13 MB; answer "offline" in `xam_net`, `xsession`, `xam_live`), ImGui and the UI dialogs (`imgui`, `imgui_*dialog`, `profile_dialogs`), `microprofile`, `tomlplusplus`.
3. Video: `CaptureGuestOutput` is a CPU readback; replace it with `core_set_vulkan` and `core_get_vulkan_frame` on the frontend's device.
4. Saves: written, not built or tested (see "Save" below).
5. Dialogs without a window: check the message box, device selector and achievements; the character name is always "Player" (a text input from the frontend is needed).
6. Review table of features, the license (`src/licenses`, Xenia is BSD), performance table (`dport perf`), the games above.

## Audio and input (glue.cc)
- Audio: `HostAudioSystem`/`HostAudioDriver` replace the nop driver. Each guest frame (6 channels, big-endian, one after the other) is downmixed to stereo (front 1.0, center and surround 0.707, LFE 0.5), resampled to 48000 Hz if the client uses another rate, and mixed with the other clients (SF IV registers two) in one float timeline of at most 200 ms. `core_get_audio` hands out, as s16, what every client has written; a client more than 1024 frames behind is not waited for. The semaphore is released at once; the pace comes from the audio worker's own clock. Checked by the owner in SF IV on 2026-12-24.
- Input: `HostInputDriver` has up to 4 pads, connected by `core_set_players`, each with a signed in profile ("Player", "Player 2"...), fed by the Core API mask (`core_set_input`, right stick by `core_set_stick_right`). Triggers are digital (L2/R2 = 255). Rumble is ignored. Keybinds: `core_get_keybinds` with the Xbox names (A B X Y BACK START D-pad LB RB LT RT L-STICK R-STICK). `GetKeystroke` (`XamInputGetKeystrokeEx`, which SF IV imports) is the one of `sdl_input_driver.cc`: key down, key up and repeat (400 ms, then every 100 ms), with the triggers and sticks as keys. Not ported: `DiscardKeystrokes` (the core draws no UI). A `keybinds/microsoft-360.ini` written before the core exported `core_get_keybinds` swaps A with B and X with Y: delete it and the frontend writes a new one.

## Headless dialogs and test hooks
- The core has no window and no ImGui drawer, so every XAM dialog that needs them used to crash the guest thread (read at +0x8). Dark Souls after the autosave notice calls `XamShowSigninUI`, and the screen stayed black for ever. Now: `glue.cc` creates a profile "Player" (default XUID, autologin) when none exists and logs it in before the launch; `XamShowSigninUI` without a drawer logs the first profile in and returns success; `xeXamShowDialog` returns false without a display window (the title gets a failure and no crash); `XamShowKeyboardUI` without a drawer returns the default text (the gamertag), so a character is called "Player". Other dialogs (message box, device selector, achievements) still have to be checked one by one.
- The log of the emulator is `~/.config/frontend/cache/microsoft-360/xenia.log`; `XENIA_LOG_LEVEL` is 0 error to 3 debug (default 2).
- `XENIA_TEST_PRESS=<frame>` presses A and Start for 20 frames every 240 frames after that frame, and `XENIA_TEST_DUMP=<prefix>` writes `<prefix><frame>.ppm` every 300 frames. They make a headless run possible; Dark Souls reaches Create Character and the hair menu at 5 minutes.

## Files and input
- Save (`xenia_core/save.cc`, not built or tested): the `.save` is a `.tar` of the running title's saved games
  (`content/<xuid>/<title>/00000001` and its `Headers`), its profile settings (`<title>.gpd`) and the `Account` of those
  profiles. It is checked every 2 seconds. It is restored before the
  emulator starts, only when the game has no saved games on disk: nothing on disk is deleted or overwritten. DLC and title updates are not in it.
- System file: none asked.
- Cache: `~/.config/frontend/cache/microsoft-360` (profile, content, `cache_host`, `xenia.log`).
- Buttons (`core_get_keybinds`): A B X Y, BACK, START, UP DOWN LEFT RIGHT, LB RB, LT RT (digital), L-STICK R-STICK; left stick analog, right stick by `core_set_stick_right`. Defaults are the ones of `BINDS.md` (A is Z / pad A, B is X / pad B, X is A / pad X, Y is S / pad Y).

## Internal resolution
Xenia scales by whole numbers only (`draw_resolution_scale_x` and `_y`), so the core draws at the smallest multiple of 720
lines that reaches `RESOLUTION` and the frontend keeps one pixel of each point of the height asked for: 480 is drawn at
720, 1080 at 1440. The picture has the size asked for (checked at 480 and 1080 on 2026-12-26 with Street Fighter IV), with
the cost of the bigger drawing.

## Save state (not done)

The frontend asks for `core_get_state` and `core_set_state`; this core exports neither. The original Xenia has
save states (`xenia-project/xenia`: `Emulator::SaveToFile` and `RestoreFromFile`, with `Save`/`Restore` in the
processor, graphics, audio, kernel objects and memory, about 1000 lines). `xenia-edge`, the source of this port,
removed them, and it runs guest threads as fibers (`kernel/guest_scheduler.cc`), so the thread part cannot be copied.

Steps, in order. Each one is needed before the state can be loaded in another run:

1. Stop every guest fiber in guest code: a running one at the preempt safepoint of the JIT, a waiting one with the
   address of the kernel call it is in, to be run again after loading. The original walks host stacks instead.
2. Memory heaps and page tables (`memory.cc` of the original).
3. Kernel objects and handles. The original covers events, mutants, semaphores, files, modules, listeners, links and
   threads; this port also has timers, I/O completions, enumerators, sessions and sockets.
4. State outside guest memory: GPU registers, ring buffer and EDRAM, audio clients and XMA contexts, APCs, and the
   static variables of `kernel/xboxkrnl` and `kernel/xam`.

Step 1, measured (2026-12-27, Dark Souls at the autosave notice, `XENIA_STATE_REPORT=1` logs the fibers on close):
no fiber was running, every one listed was parked in a wait (events, semaphores, delays, one wait on three
objects) with the guest return address in `lr`, and the six `XAM Task Worker` threads are host ones with no guest
code. So a load can start each game thread by running its wait call again. The report lists at most 8 parked
fibers per CPU, two CPUs reached that limit.

Dark Souls at that screen holds 1327 mutants, 62 events, 36 threads, 22 semaphores, 4 files, 3 modules, 2 notify
listeners, 2 sockets and 1 session: the objects step 3 has to cover for this title.

Guest memory (steps 2, in the running process only): `xenia_core/state_memory.cc` writes and reads the heaps with
the guest threads stopped (`GuestScheduler::Freeze`), about 175 MB, 0.26 s to write and 0.15 s to read, and tells the
GPU that all physical memory changed (without it parts of a model went missing). `XENIA_STATE_TEST=<run calls>` does
a round trip that often, `XENIA_STATE_PARTS=0|1|2` only stops, also writes, also reads. Checked: three runs of Dark
Souls with four round trips each reached character creation. Not checked: loading in another process, which needs
the threads and kernel objects.

Events, semaphores and mutants need nothing in the file: their state is mirrored in the guest memory, and
`XObject::RebuildFromGuest` sets the host side again from it. Checked the same way: nine round trips over three runs,
1450 to 1490 kernel objects each, none disagreed with the guest memory before being rebuilt. To load in another
process each one still has to be recreated, with its handle and guest address.

Threads (`XThread::Reincarnate`, `XENIA_STATE_PARTS=3`): a thread blocked in a kernel call loses its host stack and
gets a new fiber that enters the import thunk again with the same registers. `PPCContext::extern_pc` holds the thunk
address, `host_depth` excludes threads with host frames between guest ones, and the recompiler's stack records are
reset with `PrepareForReentry`. Checked: three runs, 25 to 28 of 36 to 39 threads rebuilt, up to four times per run,
and Dark Souls reached character creation.

Seen with no save state code running: in some runs guest thread 0x1D ends in a host access violation (read at 0x1C),
and in some runs the game stays at the autosave notice or the Havok logo.

