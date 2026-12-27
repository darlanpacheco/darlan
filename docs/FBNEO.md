## Core
`src/cores/capcom-cps2`, based on FinalBurn Neo (FB Neo license, `src/licenses/fbneo.md`), reads `.zip` files only
(the complete romset of one CPS2 game, with its parent files and its `.key`). The frontend calls `core_set_game` with
the zip's name so the core knows which of the sets that share the same files it must run.

## Source
```
repository    https://github.com/finalburnneo/FBNeo
branch        master
commit        d2b0574f5d4edafd1970610a473b50ae423f84d0
date          2026-11-23
```
Files ported: `src/burn/drv/capcom/` (`cps.cpp`, `cps_mem.cpp`, `cps_rw.cpp`, `cps_run.cpp`, `cps_pal.cpp`, `cps_scr.cpp`,
`cps_obj.cpp`, `cps_draw.cpp`, `cpsr*.cpp`, `cpst.cpp`, `ctv*`, `cps2_crpt.cpp`, `qs*.cpp`, `d_cps2.cpp`),
`src/cpu/m68k` (Musashi), `src/cpu/z80`, `src/burn/devices/eeprom.cpp`.

## Kept
- **CPU** MC68000 (all instructions, checked against Musashi on millions of random instructions: registers, flags,
  memory and cycles) and Z80 (all instructions, including the undocumented ones, checked against FB Neo's Z80). Both
  live in `cpu/x86_64`.
- **Board** CPS-B-21 memory map, work RAM, video RAM, object RAM with its two banks, registers, the multiplier ports,
  the raster counters and the IRQ 2 (vblank), 4 (raster) and 6.
- **Video** palette, the three scroll layers with row scroll, sprites with priority levels and the Z-buffer mask, the
  layer order and priorities, registers copied for each raster slice, sprites latched one frame late.
- **Sound** QSound Z80 with its banked ROM, the shared RAM and the 252 Hz interrupt, and the DSP chip (superctr model).
- **Program decryption** the two Feistel networks of `cps2_crpt.cpp`, keyed by the `.key` file of the zip.
- **EEPROM** the 93C46 of the board, 128 bytes. It is the game's save (`CART` section).
- **Romsets** the 421 sets of `d_cps2.cpp`: every ROM is found by CRC-32 and size, so the order of the zip does not matter.

## Cut
- Every option: DIP switches, region, frame skip, volume and the volume controls, renderer settings.
- Cheats, save states, rewind, debugger, hiscore, OST packs, network, screenshots, logging, configuration files.
- CPS1, CPS Changer and the sets of `d_cps2_custom.cpp` (hacks and homebrew).
- The 68000 variants 010/020/040, the A68K assembly core, the Z80 daisy chain and the Spectrum contention code.
- **Per game changes of behavior of `d_cps2.cpp`**: `Sfa2ObjHack` (hides two sprites of Street Fighter Alpha 2),
  the reduced 68000 clock of the Super Street Fighter II Turbo and Ultra Street Fighter II sets (10.8675 and 11.8 MHz),
  `Xmcota`'s input mapping, `Pzloop2` and `Ecofght` paddles and spinners, `Mvscjsing` volume, the `Phoenix` bootleg
  write handlers and the audio amplifier of `ddsom`.
- The sprite alpha blend table (per game).

## Progress
```
cpu/x86_64 (m68000, z80)           done, checked against the original cores
decrypt, rom, zip, sets            done (kinds 1, 5, 10, 12 and 15 checked with real games;
                                   kinds 2, 6, 7, 8, 9, 13 and 14 written but not checked, there is no ROM for them)
machine, video, eeprom             done
sound, qsound                      done
core                               done, exports the core API
```
Tested with real games, 3600 frames each, frames checked as images: Street Fighter Alpha, Alpha 2 and Alpha 3,
Super Street Fighter II Turbo, Marvel vs. Capcom and Marvel Super Heroes vs. Street Fighter (attract mode, stages,
fights). Inputs and audio were tried by the user in the frontend.

## Decisions
- The frontend sends the file's name with `core_set_game`: the non-merged zips of a clone hold the files of its parent,
  so the contents alone do not say which set to run.
- Hardware layouts of a few sets are data of the set, not changes of behavior: `quirks` in `sets.zig` holds the scroll 3
  graphics offset of the Super Street Fighter II family (bit 0), and the scroll 3 tile code remap of the Turbo and
  Xmcota sets (bits 1 and 2). They come from `Ssf2Init`, `Ssf2tInit`, `Usf2Init` and `XmcotaInit` of `d_cps2.cpp`.
- The program ROM is kept as the zip stores it (little-endian 16-bit words). The 68000 reads opcodes, the reset
  vector and PC-relative data from the decrypted copy (`fetch16`) and every other access from the original.
- QSound runs at its own rate (24038 Hz, the DSP's) and the frontend receives that rate; there is no resampling.
  The gain is 1.0 (FB Neo sets the volume to 39 of 39).
- Interrupts of the 68000 are asserted before a scanline and released after it, so a masked interrupt is lost like in
  FB Neo (`CPU_IRQSTATUS_AUTO`).
- The cycles of the 68000 are the hardware's, not Musashi's, for the line A and F exceptions (34), TRAP and TRAPV
  (34), CHK (40) and a divide by zero (38).
- Inputs: one joypad per player, up to 4 in the CPS1 and CPS2 games made for them: `players.zig`, generated from the input
  lists of `d_cps1.cpp` and `d_cps2.cpp`, says which port and bit each button is, and in CPS1 also the "Play Mode" DIP
  switch, which follows the number of players connected. Select is the coin and Start is start. Y, X and R are the three punches, B, A and R2
  are the three kicks. Only the six button layout is mapped.
- The screen is 384x224 and 4:3, at 59.63 Hz (11.8 MHz / 197884 cycles per frame).

## CPS1
`src/cores/capcom-cps1`, based on FinalBurn Neo (FB Neo license, `src/licenses/fbneo.md`), reads `.zip` files only (the
complete romset of one CPS1 game, with its parent files). The sets are found by CRC-32 and size; `core_set_game` gives the
zip's name to choose between sets that share files. The 169 sets and their 26 CPS-B chips and 42 graphics mappers in
`sets.zig` and `boards.zig` were generated from `d_cps1.cpp` and `cps_config.cpp`.

```
commit        7a64724af8c5e0bf0828dc0dfe5899d0882ecad3
```
Files ported: `src/burn/drv/capcom/` (`d_cps1.cpp`, `cps.cpp`, `cps_config.cpp`, `cps_draw.cpp`, `cps_run.cpp`,
`cps_rw.cpp`, `cps_mem.cpp`, `cps_obj.cpp`, `cps_scr.cpp`, `cpsr.cpp`, `cpsrd.cpp`, `cpst.cpp`, `ctv_do.h`, `cps_pal.cpp`,
`ps.cpp`, `ps_z.cpp`, `ps_m.cpp`, `qs*.cpp`, `kabuki.cpp`), `src/burn/snd/ym2151.c`, `msm6295.cpp`.

### Kept
- **CPU** the same MC68000 and Z80 as CPS2 (identical copies in `cpu/x86_64`). The Z80 reads prefix and second opcode bytes
  as opcodes (`opcode8`), not as operands, a fix made on 2026-12-22 in every copy of it. For the QSound games the Z80 reads opcodes
  and operands from two different decodings (Kabuki).
- **Board** the memory map, the CPS-B identification and multiplier protection of each chip, the graphics mappers, the
  Pang! 3 program decryption, the Kabuki decryption, the graphics layouts of Forgotten Worlds and Pang! 3.
- **Video** palette, three scroll layers with row scroll, sprites, layer order and the sprite-over-background priority,
  the two star fields, vertical games rotated to 3:4.
- **Sound** Z80 with YM2151 (at 55930 Hz) and OKI MSM6295, or the QSound board (24038 Hz).
- **EEPROM** 128 bytes: the QSound games (8 bit words) and Pang! 3 (16 bit words). It is the game's save.

### Cut and simplified
- Every option: DIP switches (the defaults of the set are used), region, layer toggles, volume.
- Bootlegs with their own hardware, hacks and homebrew; the sets `cps1demo`, `ganbare`, `gulunpa`, `mpumpkin` and
  `pang3r1a` are not in the list.
- The 68000 runs a whole frame and the screen is drawn once at its end: a register changed in the middle of a frame is
  not shown line by line.
- The `sfzch` sets whose mapper FB Neo does not define (`SFZ63B`) use the mapper of `sfzch`.
- The rotary control of Forgotten Worlds is two buttons (`L` and `L2`) that turn at a fixed speed.
- The audio mix is a fixed gain per chip (YM2151 0.35, OKI 0.30) with linear interpolation of the OKI samples.
- The YM2151 busy flag is not emulated (FB Neo does not either).

### Tested
168 of the 169 sets (there is no `cawingjr` zip), 2700 frames each with coin and start: all load and run, pictures checked
in montages. Through Arcadia: Final Fight, two runs, picture checked on screen. The sound was not listened to; saving was not checked.

## Neo Geo
`src/cores/snk-neogeo`, based on the same FinalBurn Neo commit, reads `.zip` files only (the complete romset of one
cartridge). The BIOS is a system file: the frontend loads `~/.config/frontend/system/snk-neogeo/neogeo.zip` through
`core_get_system` and `core_set_system` before `core_load`, and `core_set_game` gives the set's name. The machine is an
MVS with the Asia/S3 BIOS (Ver 6).

Files ported: `src/burn/drv/neogeo/` (`neo_run.cpp`, `neo_sprite.cpp`, `neo_text.cpp`, `neo_palette.cpp`,
`neo_upd4990a.cpp`, `neo_decrypt.cpp`, `neogeo.cpp`, `d_neogeo.cpp`), `src/cpu/m68k`, `src/cpu/z80`,
`src/burn/snd/burn_ym2610.cpp`, `src/burn/snd/fm.c`, `ymdeltat.c`, `ay8910.c`.

### Kept
- **CPU** the same MC68000 and Z80 as CPS2 (identical copies in `cpu/x86_64`, a core carries its own).
- **Board** cartridge map with the 1 MB bank window, the BIOS and game vector tables, work RAM, the 64 KB backup RAM
  (the save, `CART` section), the 4 input ports, the uPD4990A calendar, the IRQ 1 (vblank), 2 (raster) and 3 (reset),
  the watchdog (the system resets when the 68000 does not kick it for 8 frames) and the Z80 communication latch.
- **Video** the 380 sprite banks with zoom, the fix layer, the two palette banks and the dark mode, rendered by raster
  slice, with the text layer banks of Garou, Metal Slug 3 and 4, and of KOF 2000 and Metal Slug 5.
- **Sound** the YM2610 (4 FM channels, 3 SSG channels, ADPCM-A and ADPCM-B) at 55555 Hz, clocked from the Z80 so that
  its timers and IRQ are in step with the program. The frontend receives that rate.
- **Cartridge chips** CMC42 and CMC50 graphics decryption (and the fix layer extracted from the C ROMs), the CMC50 M1
  decryption, the SMA protection (KOF 99, Garou, Metal Slug 3, KOF 2000: program scramble, bank switch, random number
  generator), the KOF 98 overlay, the PVC of Metal Slug 5, the P ROM descramble of KOF 2002 and Metal Slug 5, and the PCM2
  sound decryption of KOF 2002, Metal Slug 4 and 5.
- **Romsets** the sets of `d_neogeo.cpp` found by CRC-32 and size. The sets whose chips are not ported (the other
  SMA, CMC and PCB games, 32-bit sprite ROMs) are refused by `core_load`.

### Cut
- Every option, Neo Geo CD, AES mode, the memory card, the other BIOS versions and the BIOS selection, cheats, save
  states, hiscore, IPS patches, bootlegs and hacks with their own callbacks.
- The per game callbacks of the sets that are only patches (`Mslug2PatchCallback` and the like).

### Progress
```
cpu/x86_64 (m68000, z80)       done
rom, zip, sets, decrypt, sma   done
machine, video, rtc            done
ym2610                         done, SSG-EG of register 0x9x is not bit exact with fm.c
core                           done, exports the core API
```
Tested in a harness against a build of FinalBurn Neo itself, 900 frames each with the same inputs: mslug, mslug2,
mslug3, mslug4, mslug5, fatfury1, fatfury2, fatfury3, rbff1, garou, kof98, kof99, kof2000, kof2001 and kof2002. The
frame at 900 is pixel identical on 13 of them, and differs by under 1% on Metal Slug and Metal Slug 5 (the attract mode
is one frame apart). The audio has the same loudness (within 2%) and an envelope correlation of 0.97 to 1.00.

### Decisions
- The BIOS is data of the system, not of the game: one file for the whole core.
- The sound CPU runs inside the sample loop: every 72 Z80 cycles the timers advance and the chip produces one sample.
- The program ROM is kept as the zip stores it, like in CPS2; the SMA and PVC chips decrypt it in place at load.
- The big ROM buffers are zero initialised (`.bss`): a debug build writes `undefined` globals as 0xAA bytes into the
  file, which made the core 455 MB.

## CPS3
`src/cores/capcom-cps3`, based on the same FinalBurn Neo commit, reads `.zip` files only (the complete romset of one
CPS3 game; the SH-2 BIOS is inside the zip). `core_set_game` gives the set's name. The 64 sets of `d_cps3.cpp` are in
`sets.zig`, found by CRC-32 and size, with the keys, the region byte and the BIOS test addresses of each one.

Files ported: `src/burn/drv/cps3/` (`cps3run.cpp`, `cps3snd.cpp`, `d_cps3.cpp`) and `src/cpu/sh2/sh2.cpp`.

### Kept
- **CPU** the SH-2 (all instructions, delay slots, the illegal slot exception, interrupts, the divide unit, the free
  running timer, the watchdog and the DMA controller of the chip), in `cpu/x86_64`. It was checked against FB Neo's
  `sh2.cpp` on 460 thousand random instruction sequences (registers, flags, cycles, every memory access).
- **Board** the memory map with its mirrors, the flash chip commands, the program and BIOS decryption, the character
  DMA (three compression modes), the palette DMA with fade, the sprite list DMA, the character RAM banks, the EEPROM
  (the save, `CART` section), the inputs and the frame loop with its four slices and the IRQ 10 and 12.
- **Video** the zoomed sprite lists with alpha, the tilemap sprites with line scroll, the full screen zoom, the 8x8 text
  layer with row scroll and the wide mode (496 pixels).
- **Sound** the 16 voice PCM chip, at its own rate (37287 Hz).

### Cut
- Every option: DIP switches (the region of the set is used), reset button, SOCD cleaning, layer toggles and the
  "less sprite lag" mode.
- The per game speed up hacks (`cps3_speedup_*`, `Sh2BurnUntilInt`): a generic loop skip replaces them ("Loop skip").
- The "all attacks" button of JoJo, cheats, save states, hiscore, OST packs, logging and the serial link and external
  DMA requests of the SH-2 (only used by the 32X).

### Loop skip
The game waits for the next interrupt in its task scheduler, counting the passes in RAM. `skip_idle_loop` in `sh2.zig`
takes a snapshot (registers and every RAM word written since) at a backward branch and, when the registers come back the
same and the only words that changed are up to two counters that grow by the same amount in the same number of cycles,
it advances whole passes at once and adds what the counters would have gained. Interrupts, DMA, the chip's registers and
any I/O stop it. There is no table per game.

### Progress
```
cpu/x86_64 (sh2)           done, checked against the original core
rom, zip, sets             done
machine, video, sound      done
core                       done, exports the core API
```
Tested against a build of FinalBurn Neo itself with Street Fighter III 3rd Strike (sfiii3n), 900 frames: the frame is
within 1% of the original (the character cursor is one step apart), the audio has the same loudness (within 2%) and an
envelope correlation of 0.97. The other 63 sets share the code and are not tested, there are no ROMs.

### Decisions
- The machine always boots from the game flash (the original driver reaches the same branch for every set).
- Memory is kept as 32 bit words with the SH-2's byte order; the few places where FB Neo reads the raw little endian
  bytes (the raw copy mode of the character DMA and the BIOS region patch) do the same.
- The palette DMA converts colors like the palette writes (bit replication), FB Neo drops the replication there.

## Open items
- **Skip the hardware intro in every arcade core.** The Neo Geo core already skips the BIOS intro (commit 6b2ac6d).
  CPS2 and CPS3 should go straight to the game too, and the Neo Geo core should keep doing it.
- TODO: CPS1: play with the gamepad, listen to the sound and check that the save comes back. Not done: the tests ran without anyone playing. To close: a session of each through Arcadia.
- TODO: run `capcom-cps2` and `snk-neogeo` through Arcadia after the Z80 fix of 2026-12-22. Not done: only CPS1 was run. To close: one game of each.

## Review table of CPS1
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
| CPS1: EEPROM save | core, frontend writes it | keep | `core_get_save` |
| CPS1: DIP switches (difficulty, lives, coins, free play) | - | remove | fixed at the defaults of the set |
| CPS1: service and test menu | - | remove | no button for it |
| CPS1 and CPS2: players 3 and 4 | core | keep | `players.zig` |
| CPS1: region, layer toggles, volume | - | remove | fixed |
| CPS1: high score saving (`hiscore.dat`) | - | remove | not ported |
| CPS1: bootlegs, hacks, homebrew | - | remove | not in the set list |

## CPS1 against FB Neo
Measured on 2026-12-25 on the same machine, both in a window of the same size, `run` milliseconds per frame from `dport perf` (20 s after 5 s of warm-up). The original is the `fbneo` core of RetroArch.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| 1941 | 1.01 | 0.78 | +29% |
| cadillacs-and-dinosaurs | 1.15 | 1.01 | +14% |
| captain-commando | 1.01 | 0.78 | +29% |
| forgotten-worlds | 0.90 | 0.83 | +8% |
| ghouls-n-ghosts | 0.75 | 0.77 | -3% |
| knights-of-the-round | 0.98 | 0.79 | +24% |
| punisher | 1.16 | 1.03 | +13% |
| sf-ii | 1.03 | 0.84 | +23% |
| sf-ii-champion-edition | 1.06 | 0.94 | +13% |
| strider | 0.98 | 0.93 | +5% |
| warriors-of-fate | 1.06 | 1.05 | +1% |
| **average of 11** | 1.01 | 0.89 | +14% |

- TODO: reach the speed of the original (today +14%). Not done: the cause was not profiled. To close: profile both on the slowest game above, fix, and measure again.

## CPS2 against FB Neo
Measured on 2026-12-25 on the same machine, both in a window of the same size, `run` milliseconds per frame from `dport perf` (20 s after 5 s of warm-up). The original is the `fbneo` core of RetroArch.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| marvel-vs-capcom | 1.40 | 1.12 | +25% |
| marvel-vs-sf | 1.41 | 1.11 | +27% |
| sf-alpha | 1.41 | 1.15 | +23% |
| sf-alpha-ii | 1.34 | 1.13 | +19% |
| sf-ii | 1.46 | 1.12 | +30% |
| sf-pocket | 1.40 | 1.14 | +23% |
| **average of 6** | 1.40 | 1.13 | +24% |

- TODO: reach the speed of the original (today +24%). Not done: the cause was not profiled. To close: profile both on the slowest game above, fix, and measure again.

## CPS3 against FB Neo
Measured on 2026-12-25 on the same machine, both in a window of the same size, `run` milliseconds per frame from `dport perf` (20 s after 5 s of warm-up). The original is the `fbneo` core of RetroArch.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| sfiii3 | 7.26 | 0.84 | +769% |
| **average of 1** | 7.26 | 0.84 | +769% |

On 2026-12-26, with the loop skip and the code page cache of the fetch, `sfiii3` takes 1.70 ms (+103%) in the same
measurement. In a test without a window, 12000 frames into a fight give the same picture and sound, bit for bit, as
before the change, and the time per frame goes from 7.3 to 2.3 ms.

- TODO: reach the speed of the original (today +103%). Not done: what is left is the interpreter and the video, not
  profiled (no `perf` on the machine). To close: time the parts and compare with `sh2.cpp` and the video of FB Neo.

## Neo Geo against FB Neo
Measured on 2026-12-25 on the same machine, both in a window of the same size, `run` milliseconds per frame from `dport perf` (20 s after 5 s of warm-up). The original is the `fbneo` core of RetroArch.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| fatal-fury | 0.98 | 0.92 | +7% |
| fatal-fury-ii | 1.24 | 1.08 | +15% |
| fatal-fury-iii | 1.22 | 1.00 | +22% |
| fatal-fury-iv | 1.03 | 0.93 | +11% |
| fatal-fury-v | 0.92 | 1.03 | -11% |
| kof-ix | 0.97 | 1.02 | -5% |
| kof-v | 0.88 | 0.99 | -11% |
| kof-vi | 0.98 | 1.03 | -5% |
| kof-vii | 1.00 | 1.06 | -6% |
| kof-viii | 1.02 | 1.07 | -5% |
| ms | 1.11 | 0.86 | +29% |
| ms-ii | 1.08 | 0.83 | +30% |
| ms-iii | 1.33 | 0.90 | +48% |
| ms-iv | 0.92 | 0.72 | +28% |
| ms-v | 1.07 | 0.80 | +34% |
| **average of 15** | 1.05 | 0.95 | +11% |

- TODO: reach the speed of the original (today +11%). Not done: the cause was not profiled. To close: profile both on the slowest game above, fix, and measure again.
- TODO: compare picture and sound with FB Neo on the same game. Not done: only speed was measured. To close: run both and record the differences here.

## Files and input
- **`.save`** (`~/.config/frontend/saves/<core>/<game>.save`, with `<core>` = `capcom-cps1`, `capcom-cps2`, `capcom-cps3` or `snk-neogeo`): the 128 bytes of the EEPROM of the board, raw (`capcom-cps1`, only the QSound games and Pang! 3; `capcom-cps2`); the 0x200 bytes of the EEPROM of the board (`capcom-cps3`); the 64 KB of backup RAM of the cabinet (`snk-neogeo`). The core says it changed when the bytes differ from the last ones it handed over.
- **System file** (`~/.config/frontend/system/<core>/`): only `snk-neogeo` has one: `neogeo.zip` (the BIOS). The frontend loads it and gives it to `core_set_system`; without it the core refuses to start. CPS1, CPS2 and CPS3 have no system file, the game file holds everything.
- **Cache** (`~/.config/frontend/cache/<core>`): none. Games come as `.cps1`, `.cps2`, `.cps3` and `.neo` files and nothing is extracted at run time.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`); CPS1, CPS2 and CPS3 use the six fight buttons shown (CPS1 also `L` and `L2` to turn in Forgotten Worlds), Neo Geo uses A B C D (on the buttons `B`, `A`, `Y`, `X`) plus COIN and START. Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| Y | LIGHT-PUNCH |
| X | MEDIUM-PUNCH |
| R | HEAVY-PUNCH |
| B | LIGHT-KICK |
| A | MEDIUM-KICK |
| R2 | HEAVY-KICK |
| SELECT | COIN |
| START | START |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
