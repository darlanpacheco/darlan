## Core
`microsoft-360`: Xbox 360 (Xenia). The core folder is `src/cores/microsoft-360`.

## Files and input
TODO (to analyze later): this document was started only to hold this section. What the `.save` holds, the system file, the cache and the table of buttons have to be read from the code of the core.

## Audio and input (glue.cc)
- Audio: `HostAudioSystem`/`HostAudioDriver` replace the nop driver. Each guest frame (6 channels, big-endian, one after the other) is downmixed to stereo (front 1.0, center and surround 0.707, LFE 0.5), resampled to 48000 Hz if the client uses another rate, and queued as s16 (at most 200 ms). `core_get_audio` drains the queue. The semaphore is released at once; the pace comes from the audio worker's own clock. Not yet checked by ear.
- Input: `HostInputDriver` is one pad in slot 0 fed by the Core API mask (`core_set_input`, right stick by `core_set_stick_right`). Triggers are digital (L2/R2 = 255). Rumble is ignored. Keybinds: `core_get_keybinds` with the Xbox names (A B X Y BACK START D-pad LB RB LT RT L-STICK R-STICK). Not yet tested in a game menu.

## Headless dialogs and test hooks
- The core has no window and no ImGui drawer, so every XAM dialog that needs them used to crash the guest thread (read at +0x8). Dark Souls after the autosave notice calls `XamShowSigninUI`, and the screen stayed black for ever. Now: `glue.cc` creates a profile "Player" (default XUID, autologin) when none exists and logs it in before the launch; `XamShowSigninUI` without a drawer logs the first profile in and returns success; `xeXamShowDialog` returns false without a display window (the title gets a failure and no crash); `XamShowKeyboardUI` without a drawer returns the default text (the gamertag), so a character is called "Player". Other dialogs (message box, device selector, achievements) still have to be checked one by one.
- The log of the emulator is `~/.config/frontend/cache/microsoft-360/xenia.log`; `XENIA_LOG_LEVEL` is 0 error to 3 debug (default 2).
- `XENIA_TEST_PRESS=<frame>` presses A and Start for 20 frames every 240 frames after that frame, and `XENIA_TEST_DUMP=<prefix>` writes `<prefix><frame>.ppm` every 300 frames. They make a headless run possible; Dark Souls reaches Create Character and the hair menu at 5 minutes.
