## Core
`src/cores/sega-master-system`, based on Mednafen's `sms` module (SMS Plus, GPL-2.0-or-later, `src/licenses/mednafen.md`),
reads `.sms` files only (a 512 byte header is skipped). The machine is an export (World) console, NTSC, or PAL for the
games of the table below.

## Source
```
repository    https://github.com/libretro-mirrors/mednafen-git
commit        f0ee9d595db68ad5247ba5ac6a8367fdced9c3fc
date          2024-07-03 (Mednafen 1.32.1)
clone         tmp/mednafen/ (never edited)
```
Files ported: `src/sms/` (`cart.cpp`, `memz80.cpp`, `pio.cpp`, `render.cpp`, `romdb.cpp`, `sms.cpp`, `sound.cpp`,
`system.cpp`, `tms.cpp`, `vdp.cpp`) and `src/hw_sound/sms_apu/`.

## Kept
- **CPU** Z80 in `cpu/x86_64`, the identical copy of the CPS2 one (checked against FB Neo's). Mednafen uses the Fuse
  Z80, which is not ported.
- **Board** 8 KB of work RAM, the memory control and I/O control ports, the open bus of unmapped ports, PAUSE as NMI.
- **Cartridge** no mapper, the Sega mapper (with its 32 KB of RAM) and the Codemasters mapper.
- **Video** VDP mode 4 (192, 224 and 240 lines), the TMS9918 modes, line and frame interrupts, the sprite overflow and
  collision flags, the V and H counters.
- **Sound** the SN76489.

## Cut
- Every option: region, FM enable, visible scanline range, palettes.
- Game Gear, SG-1000 and its Castle mapper, the Mega Drive modes of the module.
- The YM2413 FM unit: it exists only in the Japanese console and the core is an export console.
- The reset button, save states, cheats.

## Deviations from the upstream
- The SN76489 integrates its square and noise outputs over each sample at 44100 Hz and removes the DC level. The
  original synthesizes with `Blip_Buffer` (band limited), which is not ported: high notes alias a little more.
- The tiles are decoded line by line from video RAM; the pattern cache of the original is not ported (same picture).
- The frame is 256x240: the 192 lines with the backdrop color above and below, like Mednafen's default.

## Per-game table (`cart.zig`)
By CRC-32, only what the file cannot say: the Codemasters mapper and PAL for Cosmic Spacehead, Fantastic Dizzy, Micro
Machines and Excellent Dizzy, and PAL for Power Strike II.

## Tested
No commercial ROM is in the library. With free ROMs, through the core API and images checked by eye: ZEXDOC (every
instruction group shown is OK in the first 3600 frames; it was not run to the end), Arthur's Quest, The Floating
Dutchman and Scorched (menus, sprites, scroll, input). Audio only checked to be non-zero, nobody listened. One run of
10 s through `mangohud` in the frontend without error or Xid. PAL, the Codemasters mapper, the TMS modes and the
224 and 240 line modes are not tested on purpose by any of these.
Through Arcadia (`arcadia -i <library>`, `.sms` in `roms/sega-master-system`): the four free ROMs opened one by one,
5 to 30 s each, and closed with `x`, no Xid. Window checked by eye for Arthur's Quest, The Floating Dutchman and
Scorched; ZEXDOC ran but its window was not captured.

The Floating Dutchman closed by itself in 3 of 6 runs through Arcadia on 2026-12-22, with no error in the log and no core dump; the
owner was using the computer and may have closed it. 5 later runs of 45 s, same command without Arcadia, all stayed open.

## TODO
- TODO: test with commercial games. Not done because the library only has free `.sms` ROMs. To close: add the ROMs to `roms/sega-master-system`.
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
| Cartridge RAM save | core, frontend writes it | keep | `core_get_save` |
| Two controller ports, PAUSE | core | keep | |
| Codemasters mapper and PAL by CRC-32 | core | keep | what the file cannot say |
| Reset button | frontend | remove | close and open |
| YM2413 FM unit and Japanese console | core | remove | not ported; export console |
| Region setting | core | remove | export NTSC, PAL by table |
| Game Gear and SG-1000 | - | remove | other machines, other file kinds |

## Speed against Mednafen
Measured on 2026-12-25 on the same machine, milliseconds per frame, against Mednafen built in `tmp/bench/mednafen` with a timer added. The timer covers only the emulation and ours covers the whole `run`, so the two are not a direct comparison.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| arthurs-quest | 0.27 | 0.18 | +52% |
| floating-dutchman | 0.26 | 0.19 | +35% |
| scorched | 0.27 | 0.20 | +34% |
| zexdoc | 0.28 | 0.21 | +35% |
| **average of 4** | 0.27 | 0.19 | +39% |

- TODO: reach the speed of the original (today +39%). Not done: the cause was not profiled. To close: profile both on the slowest game above, fix, and measure again.
- TODO: compare picture and sound with Mednafen on the same game. Not done: only speed was measured. To close: run both and record the differences here.

## Files and input
- **`.save`** (`~/.config/frontend/saves/sega-master-system/<game>.save`): the 32 KB of cartridge RAM, raw; size 0 while the game never wrote it.
- **System file**: none (no BIOS).
- **Cache**: none.
- **Input:** two ports. Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| B | BUTTON-1 |
| A | BUTTON-2 |
| START | PAUSE |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
