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
- Inputs: one joypad per player. Select is the coin and Start is start. Y, X and R are the three punches, B, A and R2
  are the three kicks. Only the six button layout is mapped.
- The screen is 384x224 and 4:3, at 59.63 Hz (11.8 MHz / 197884 cycles per frame).
