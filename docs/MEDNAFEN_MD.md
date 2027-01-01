# Sega Mega Drive (Mednafen)

`src/cores/sega-md`, extension `.md`.

## Source
Mednafen 1.32.1, module `md` plus `hw_sound/ym2612`, from `tmp/mednafen/` (see
`src/licenses/mednafen.md`). The 68000 and Z80 are copies of the ones in `capcom-cps2`, not Mednafen's.

## Files
- `machine.zig`: 68000 and Z80 buses, I/O chip, 3 and 6 button pads, frame loop.
- `vdp.zig`: ports, DMA, counters and the line events. `render.zig`: planes, window, sprites, shadow and highlight.
- `ym2612.zig`, `envelope.zig`, `psg.zig`, `sound.zig` (mix at 44100 Hz).
- `cart.zig`, `eeprom.zig`: mappers and backup memory. `tables.zig`: HV counter tables, generated from `hvc.h` and `vcnt.h`.

## Kept
NTSC and PAL, H32 and H40, V28 and V30, interlace mode 2, shadow and highlight, the three DMA kinds, the FIFO and
68000 stall, YM2612 with DAC, LFO, SSG-EG and timers, SN76489, SRAM, the EEPROM carts, SSF2, Realtec, Final Fantasy,
Rockman X3, Super Bubble Bobble and Ya-Se boards, and the header fixes of Mednafen's game table.

## Cut
Sega CD, SVP, Mega Mouse, 2 button pad, J-Cart, debugger, cheats and settings.

## Deviations
- The CPUs are not interleaved inside an instruction: the Z80 and VDP catch up after each 68000 instruction, not on
  every bus access. 68000 timing comes from this project's core (cycles per instruction), not Mednafen's bus accesses.
- No pattern cache: tiles are decoded from VRAM while the line is drawn.
- Audio is a box filter over the master clock with a DC blocker, not Blip_Buffer.
- The pad is chosen by the header: 6 buttons when the I/O support field has `6`, else 3. Mednafen has a setting.
- Region is the one of the header (overseas NTSC first), with no override.
- `TAS` on memory does not write back (`tas_memory_write` of the 68000 core), as on the console.

## Per-game table
`cart.zig`, `database`: mapper, EEPROM chip, SRAM range and region by product code or MD5, copied from
`mednafen/src/md/cart/cart.cpp`. Hardware only.

## Tested
Commercial ROMs of the user's set, through the core API, 1800 frames each with START pressed, images checked by eye:
Sonic 1, 2 and 3, Streets of Rage 2, Gunstar Heroes, Comix Zone, Contra Hard Corps, Phantasy Star IV, Wonder Boy in
Monster World, Super Street Fighter II, Castlevania Bloodlines. All reached title, menu or gameplay with non-zero audio.
Through Arcadia: Sonic 2 and Streets of Rage 2 checked on screen, Gunstar Heroes ran without its window being
captured; no Xid. Audio was not listened to. Saving (SRAM and EEPROM), PAL, interlace and the unlicensed boards were
not tested.

## TODO
- TODO: check saves in Sonic 3 and Wonder Boy. Not done: needs playing to a save point.

- TODO: play with the gamepad, listen to the sound and check that the save comes back. Not done: the tests ran without anyone playing. To close: a session of each through Arcadia.

## Review table
Every feature of the original, who handles it and the decision (`INFRASTRUCTURE.md`, "Review of a core before it is complete").
`decide` lines wait for the owner; the core is not complete while one is open.

| Feature | Who | Decision | What the core does |
|---|---|---|---|
| Settings, menus, on-screen display, language | frontend | remove | no option, no interface |
| Input mapping and hotkeys | frontend | remove | receives the button mask |
| Save states | core, frontend writes it | keep | `core_get_state`, `core_set_state` |
| Rewind, movie recording | - | remove | not ported |
| Cheats and debugger | - | remove | not ported |
| Netplay | - | remove | not ported |
| Screenshots and recording | frontend | remove | not ported |
| Video filters, scaling, aspect and overscan options | frontend | remove | raw picture |
| Audio output and resampler options | frontend | remove | hands over samples |
| SRAM and EEPROM save | core, frontend writes it | keep | `core_get_save` |
| Two ports, 3 and 6 button pads | core | keep | pad chosen by the header |
| Game table of boards, backup memory and region | core | keep | hardware only |
| Region setting | core | remove | the header decides |
| Team Player and 4 Way Play | core | keep | `multitap.zig`, plugged by the game list of `taps.zig` with 3 or more players |
| J-Cart | - | remove | Mednafen does not have it; a core follows its own emulator |
| SVP (Virtua Racing) | - | remove | left out by the owner on 2026-12-22; one game, and Mednafen's is unfinished |
| Sega CD | - | remove | not ported; another file kind and a BIOS |
| Mega Mouse, 2 button pad | - | remove | the frontend cannot feed the mouse |

## Speed against Mednafen
Measured on 2026-12-25 on the same machine, milliseconds per frame, against Mednafen built in `tmp/bench/mednafen` with a timer added. The timer covers only the emulation and ours covers the whole `run`, so the two are not a direct comparison.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| gunstar-heroes | 1.10 | 1.39 | -21% |
| sonic-ii | 1.20 | 1.43 | -16% |
| streets-of-rage-ii | 1.05 | 1.33 | -21% |
| **average of 3** | 1.12 | 1.38 | -19% |
- TODO: compare picture and sound with Mednafen on the same game. Not done: only speed was measured. To close: run both and record the differences here.

## Files and input
- **`.save`** (`~/.config/frontend/saves/sega-md/<game>.save`): the SRAM or EEPROM, raw; size 0 for games without one.
- **System file**: none (no BIOS).
- **Cache**: none.
- **Input:** two ports. Buttons of `core_get_keybinds`: A, B, C, X, Y, Z, MODE, START and the d-pad.
