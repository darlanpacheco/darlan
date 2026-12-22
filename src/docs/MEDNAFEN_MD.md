# Sega Mega Drive (Mednafen)

`src/cores/sega-mega-drive`, extension `.gen`.

## Source
Mednafen 1.32.1, module `md` plus `hw_sound/ym2612`, from `mednafen/` in the project root (see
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
Sega CD, SVP, Mega Mouse, 2 button pad, J-Cart, debugger, save states, cheats and settings.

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
- TODO: SVP (Virtua Racing). Not done: Mednafen's is unfinished. `md/cart/map_svp.cpp` only prints the accesses, and the
  processor (`md/cart/ssp16.c`) is left out of its build and has none of the cartridge side (`svp.h`, the registers, the
  DRAM). To close: choose a source that runs it (PicoDrive or Genesis Plus GX) and port from it.
- TODO: J-Cart (Micro Machines). Not done: Mednafen does not emulate it, so there is no source in the tree. To close:
  choose a source (Genesis Plus GX has it) and port the two extra pads of the cartridge.
- TODO: check saves in Sonic 3 and Wonder Boy. Not done: needs playing to a save point.

- TODO: close the `decide` lines of the review table. Not done: they are the owner's decision. To close: decide each one; the core is not complete before that.
- TODO: play with the gamepad, listen to the sound and check that the save comes back. Not done: the tests ran without anyone playing. To close: a session of each through Arcadia.
- TODO: compare speed, picture and sound with Mednafen on the same game and machine. Not done: the original is not installed. To close: build the clone in the project root and run `core_perf.py -r <its fps>`.

## Review table
Every feature of the original, who handles it and the decision (`INFRASTRUCTURE.md`, "Review of a core before it is complete").
`decide` lines wait for the owner; the core is not complete while one is open.

| Feature | Who | Decision | What the core does |
|---|---|---|---|
| Settings, menus, on-screen display, language | frontend | remove | no option, no interface |
| Input mapping and hotkeys | frontend | remove | receives the button mask |
| Save states, rewind, movie recording | - | remove | not ported |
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
| J-Cart | core | decide | Mednafen does not have it |
| SVP (Virtua Racing) | core | decide | not ported; the game does not run |
| Sega CD | - | decide | not ported; another file kind and a BIOS |
| Mega Mouse, 2 button pad | - | remove | the frontend cannot feed the mouse |

## Performance
Through Arcadia (`mangohud`, `FRONTEND_PROFILE=1`), 2026-12-22, two runs, 10 s of warm-up ignored. No original emulator is installed to
compare with.

| Game | Core runs/s | `run` ms | `run` max ms | draws/s |
|---|---|---|---|---|
| Sonic 2 | 59.9 | 1.2 | 2.4 | 3200-3600 |

## Files and input
- **`.save`** (`~/.config/frontend/saves/sega-mega-drive/<game>.save`): the SRAM or EEPROM, raw; size 0 for games without one.
- **System file**: none (no BIOS).
- **Cache**: none.
- **Input:** two ports. Buttons of `core_get_keybinds`: A, B, C, X, Y, Z, MODE, START and the d-pad.
