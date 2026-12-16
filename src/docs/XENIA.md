## Core
`microsoft-360`: Xbox 360 (Xenia). The core folder is `src/cores/microsoft-360`.

## State (2026-12-16)
Source: Xenia Edge (`xenia-edge/`, untracked, only used to build and to take compile commands), imported with `port_sources.py` into `src/cores/microsoft-360` (`sources.zon` from the CMake compile commands, headers beside the sources, `third_party` inside the core). `microsoft-360.so` is 37 MB (ReleaseFast); a full build takes 13 min, an edit of one file under 1 min. Needs `/usr/lib/llvm22/bin` first in PATH, and a blank line added to `builders/build_desktop.zig` after every `sources.zon` edit.

What works: Dark Souls boots, shows the autosave notice, and with Start/A reaches Create Character (tested headless with the hooks below, 60 core runs/s, `run` about 5 ms). Audio (a sink read by `core_get_audio`) and input (pad mask, right stick, keybinds) exist, and neither was heard or pressed by a person yet, only by the test hooks. The other games (Dark Souls II, GTA IV, SF IV, Elder Scrolls IV and V in `roms/microsoft-360`) are not tested.

Cleanup done: the 360 files no source includes were deleted; the UI data (ImGui fonts, window icon, locale) was cut to one byte each; capstone was cut (only `DumpMachineCode` used it). The folder went from 146 MB to 114 MB.

`checker.py -c microsoft-360` still lists: 1,707 headers inside the core folder (to `src/include/microsoft-360` and `src/include/<lib>`), `third_party` still inside the core (to `src/libs/<lib>`), no `platforms/` folder, 160 folders deeper than `core/x/x` (`build/generated/.../vulkan_spirv` is depth 8, `src/xenia/...` is 4 to 5), and the files in the core root are only `core.zig` and `sources.zon` (already right). Vulkan-Headers (350 here, 363 shared), VulkanMemoryAllocator and xbyak differ from the shared copies in `src/include`; change them together with the layout, because every `-I` of `sources.zon` changes then (a full rebuild).

Next, in this order:
1. Layout: headers and libraries out of the core folder, `platforms/` and `cpu/` with their code, generated shader bytecode as GLSL in `shaders/`, depth 3, regenerate `sources.zon`, full rebuild, run the games.
2. Cuts that change behavior and need a decision (the kernel calls them): network (`asio`, `libjuice`, `miniupnp`, `mbedtls`, `secp256k1`, `xenia/net`, about 13 MB; answer "offline" in `xam_net`, `xsession`, `xam_live`), ImGui and the UI dialogs (`imgui`, `imgui_*dialog`, `profile_dialogs`), `microprofile`, `tomlplusplus`.
3. Video: `CaptureGuestOutput` is a CPU readback; replace it with `core_set_vulkan` and `core_get_vulkan_frame` on the frontend's device.
4. Saves: `core_get_save` is empty; the profile and the game's content are in the cache folder. Needs a `FILE` section.
5. Dialogs without a window: check the message box, device selector and achievements; the character name is always "Player" (a text input from the frontend is needed).
6. Review table of features, the license (`src/licenses`, Xenia is BSD), performance table (`core_perf.py`), the games above.

## Files and input
- Save: none yet (`core_get_save` returns empty). The guest profile "Player" and the content live in `~/.config/frontend/cache/microsoft-360`.
- System file: none asked.
- Cache: `~/.config/frontend/cache/microsoft-360` (profile, content, `cache_host`, `xenia.log`).
- Buttons (`core_get_keybinds`): A B X Y, BACK, START, UP DOWN LEFT RIGHT, LB RB, LT RT (digital), L-STICK R-STICK; left stick analog, right stick by `core_set_stick_right`. Defaults are the ones of `BINDS.md` (A is Z / pad A, B is X / pad B, X is A / pad X, Y is S / pad Y).

## Audio and input (glue.cc)
- Audio: `HostAudioSystem`/`HostAudioDriver` replace the nop driver. Each guest frame (6 channels, big-endian, one after the other) is downmixed to stereo (front 1.0, center and surround 0.707, LFE 0.5), resampled to 48000 Hz if the client uses another rate, and queued as s16 (at most 200 ms). `core_get_audio` drains the queue. The semaphore is released at once; the pace comes from the audio worker's own clock. Not yet checked by ear.
- Input: `HostInputDriver` is one pad in slot 0 fed by the Core API mask (`core_set_input`, right stick by `core_set_stick_right`). Triggers are digital (L2/R2 = 255). Rumble is ignored. Keybinds: `core_get_keybinds` with the Xbox names (A B X Y BACK START D-pad LB RB LT RT L-STICK R-STICK). Not yet tested in a game menu.

## Headless dialogs and test hooks
- The core has no window and no ImGui drawer, so every XAM dialog that needs them used to crash the guest thread (read at +0x8). Dark Souls after the autosave notice calls `XamShowSigninUI`, and the screen stayed black for ever. Now: `glue.cc` creates a profile "Player" (default XUID, autologin) when none exists and logs it in before the launch; `XamShowSigninUI` without a drawer logs the first profile in and returns success; `xeXamShowDialog` returns false without a display window (the title gets a failure and no crash); `XamShowKeyboardUI` without a drawer returns the default text (the gamertag), so a character is called "Player". Other dialogs (message box, device selector, achievements) still have to be checked one by one.
- The log of the emulator is `~/.config/frontend/cache/microsoft-360/xenia.log`; `XENIA_LOG_LEVEL` is 0 error to 3 debug (default 2).
- `XENIA_TEST_PRESS=<frame>` presses A and Start for 20 frames every 240 frames after that frame, and `XENIA_TEST_DUMP=<prefix>` writes `<prefix><frame>.ppm` every 300 frames. They make a headless run possible; Dark Souls reaches Create Character and the hair menu at 5 minutes.
