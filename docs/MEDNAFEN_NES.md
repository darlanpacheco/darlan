# nintendo-nes (port of the Mednafen `nes` module, FCE Ultra)

Source: `mednafen/src/nes`, see `src/licenses/mednafen.md`. Run without a window (a test harness that calls the core) with 19 games of mappers 0, 1, 2, 4, 5, 7, 9, 24, 25, 64, 68, 69 and 71: all loaded, gave sound and a right picture. Through Arcadia: Super Mario Bros. 3, two runs, picture checked on screen.
**Not tested:** the gamepad, sound by ear and saving.

## Files
| File | Content |
|---|---|
| `cpu/x86_64/m6502.zig` | 6502 with the undocumented opcodes |
| `ppu.zig`, `palette.zig` | picture, one dot at a time; the 64 colors of Mednafen's default palette |
| `apu.zig`, `expansion.zig` | 2A03 sound; VRC6, MMC5, Namco 163 and Sunsoft 5B sound |
| `cart.zig`, `rom.zig`, `database.zig` | cartridge memory pages; iNES loader; header corrections of `ines-correct.inc` |
| `boards.zig` | picks the board family of the mapper |
| `discrete.zig`, `counters.zig` | boards made of latches; boards with interrupt counters |
| `mmc1.zig`, `mmc3.zig`, `mmc5.zig`, `konami.zig`, `eeprom.zig` | the large board families and the Bandai serial memory |
| `machine.zig`, `core.zig` | bus, frame, core API |

## Differences from Mednafen
- Formats: only `.nes` (iNES). No FDS, NSF, UNIF or VS. UniSystem; no Zapper, Arkanoid paddle or other special pads.
- NES 2.0 headers with a mapper above 255 are refused. Unknown mappers are refused (`core_load` returns false).
- Mapper 157 (Datach barcode reader) is refused.
- VRC7 (mapper 85): the FM sound is silent.
- Some boards of single bootleg games are not ported, among them 176, 224 and 268, and the special interrupt fixes of KickMaster and Star Wars in the MMC3.
- Video always runs the whole PPU; Mednafen's choice of renderers does not exist.
- The sound unit counts the cycles and catches up when observed; with an expansion chip it runs at every instruction.
- Sound is resampled to 48000 Hz by averaging, not with Mednafen's FIR filters.
- The region comes from the file name, as Mednafen does: `(E)`, `(G)`, `(F)`, `(Europe)`, `(Germany)` and `(France)` run in PAL; `(U)`, `(USA)`, `(J)`, `(Japan)` and unmarked names run in NTSC.

## TODO
- TODO: port the VRC7 sound and the missing bootleg boards (see the review table). Not done: decided on 2026-12-24 and not written yet. To close: port each one and run a game that needs it.
- TODO: play with the gamepad, listen to the sound and check that the save comes back. Not done: the tests ran without anyone playing. To close: a session of each through Arcadia.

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
| Battery and EEPROM save | core, frontend writes it | keep | `core_get_save` |
| Two controller ports | core | keep | |
| Game database of header corrections (`ines-correct.inc`) | core | keep | mapper and mirroring, what the file says wrong |
| 8 sprites per line limit option | - | remove | the limit of the console |
| Four Score (4 players) | core | keep | plugged with 3 or more players |
| PAL region | core | keep | ported (2026-12-24), by the file name; Mednafen has no Dendy mode |
| Famicom Disk System (`.fds`) | core | remove | not ported; needs a BIOS and a second extension |
| VRC7 FM sound | core | keep | to port; today the game that uses it is silent |
| NSF music player, UNIF format, VS. UniSystem | - | remove | not ported |
| Zapper, paddles, mats, keyboards | - | remove | the frontend cannot feed them |
| Unported bootleg boards | core | keep | to port; today the core refuses them |

## Speed against Mednafen
Measured on 2026-12-25 on the same machine, milliseconds per frame, against Mednafen built in `tmp/bench/mednafen` with a timer added. The timer covers only the emulation and ours covers the whole `run`, so the two are not a direct comparison.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| super-mario-bros-iii | 1.32 | 0.32 | +309% |
| **average of 1** | 1.32 | 0.32 | +309% |

On 2026-12-26 the same game takes 0.73 ms (+129%): the background is drawn a tile at a time and the sound unit only
runs when something can see it (a register access, its interrupt, a DMC byte, the end of the frame). In a test without
a window, 8000 frames into level 1-1 give the same picture and sound, bit for bit, as before. PAL was not run.

- TODO: reach the speed of the original (today +129%). Not done: what is left is the CPU loop, the clock hooks of the
  boards and the picture, not profiled. To close: time the parts and measure again.
- TODO: compare picture and sound with Mednafen on the same game. Not done: only speed was measured. To close: run both and record the differences here.

## Files and input
- **`.save`** (`~/.config/frontend/saves/nintendo-nes/<game>.save`): battery RAM of the cartridge, raw (8 KB; 16 or 32 KB for some MMC1 and MMC5 games; 8320 bytes for Namco 163; 128 or 256 bytes for Bandai EEPROM games); size 0 without a battery.
- **System file**: none (no BIOS).
- **Cache**: none.
- **Input:** two ports. Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A | A |
| B | B |
| SELECT | SELECT |
| START | START |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
