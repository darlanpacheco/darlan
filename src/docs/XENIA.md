## Core
`microsoft-360`: Xbox 360 (Xenia). The core folder is `src/cores/microsoft-360`.

## Files and input
TODO (to analyze later): this document was started only to hold this section. What the `.save` holds, the system file, the cache and the table of buttons have to be read from the code of the core.

## Audio and input (glue.cc)
- Audio: `HostAudioSystem`/`HostAudioDriver` replace the nop driver. Each guest frame (6 channels, big-endian, one after the other) is downmixed to stereo (front 1.0, center and surround 0.707, LFE 0.5), resampled to 48000 Hz if the client uses another rate, and queued as s16 (at most 200 ms). `core_get_audio` drains the queue. The semaphore is released at once; the pace comes from the audio worker's own clock. Not yet checked by ear.
- Input: `HostInputDriver` is one pad in slot 0 fed by the Core API mask (`core_set_input`, right stick by `core_set_stick_right`). Triggers are digital (L2/R2 = 255). Rumble is ignored. Keybinds: `core_get_keybinds` with the Xbox names (A B X Y BACK START D-pad LB RB LT RT L-STICK R-STICK). Not yet tested in a game menu.
