## Core
`src/cores/nintendo-super`, based on Supafaust (Mednafen's `snes_faust` module, GPL-2.0, `src/licenses/supafaust.md`),
reads `.sfc` files only (a 512 byte copier header is skipped). It is built in three parts; this document describes
what exists today.

## Source
```
repository    https://github.com/libretro/supafaust
branch        master
commit        642d1d1b6684aa7e306a02a89885f3f5456a5157
date          2026-08-23
```
Files ported in part 1: `mednafen/snes_faust/` (`Core65816.inc`, `cpu_loop_body.inc`, `cpu_hlif.inc`, `cpu.cpp`,
`snes.cpp`, `dma.inc`, `input.cpp`, `cart.cpp`, and the register and timing half of `ppu_common.inc`).
Files ported in part 2: `ppu_render_common.inc` (the single thread path of `ppu_st.cpp`), `spc700.inc`, `dsp.inc`,
`apu.cpp`.

## Parts
```
1  65816, bus, DMA and HDMA, joypads, cartridge (LoROM, HiROM, ExHiROM), PPU registers and timing    done
2  PPU rendering, SPC700, S-DSP and the audio output                                                  done
3  Coprocessors: SA-1 and Super FX done and checked, S-DD1 written but untested, Cx4, DSP-1, DSP-2 not started
```

## Kept
- **CPU** the 65816 with the original's bus timing: every access costs the cycles of its region (6, 8 or 12 master
  cycles) and an internal cycle costs 6. Emulation mode is not emulated, like in the original. It lives in
  `cpu/x86_64`.
- **Bus** the A bus and B bus handler tables, the open bus reads, WRAM and its ports, the multiplier and divider.
- **Events** the linked list of events (PPU, line IRQ, DMA, cartridge) that decides when the CPU stops.
- **DMA** the eight channels, the transfer modes, HDMA direct and indirect, and the CPU halt while a DMA runs.
- **Input** up to eight joypads with the latch and the automatic read; the multitap (`input.cpp`) is plugged by the player
  count, on port 2 with 3 to 5 players and on both with 6 to 8.
- **PPU registers and timing** every register of `$2100-$213F` and `$4200-$4213`, the four phases of a scanline
  (1364 master cycles), the vblank and NMI, the H/V IRQ, the H/V counters latch and the frame that starts in vblank.
- **PPU rendering** one line at a time, at the start of the visible part of the line: modes 0 to 5 and 7, the
  backgrounds with 8x8 and 16x16 tiles, offset per tile, direct colour, the EXTBG layer of mode 7, the sprites
  (fetched in the previous hblank, up to 32 per line and 34 tiles), mosaic, the two windows with their logic, colour
  math with the half and subtract variants, pseudo hi-res, hi-res, the brightness and interlace. Mode 6 is drawn
  like mode 2, as in the original.
- **SPC700** every opcode with the original's cycle counts. The boot ROM is the original's high level replacement:
  the upload protocol is a state machine that does one bus access per step, so the timing of the handshake is the
  same. It lives in `cpu/x86_64`.
- **S-DSP** the 32 step schedule: eight voices with BRR decoding, the gaussian interpolation, ADSR and GAIN, noise,
  pitch modulation, the echo with its FIR filter, and the mute and reset flags. One cycle of the DSP runs on every
  SPC700 cycle, and the three timers run inside that schedule.
- **APU** the 64 KB of audio RAM, the four ports in each direction, the timers, and the catch up of the SPC700 to
  the main CPU on every port access and at the end of the frame.
- **Cartridge** header detection, ROM mirroring up to 8 MB, SRAM (the save) with the LoROM, HiROM and the two special
  layouts. Carts with a coprocessor that is not ported yet (Cx4, DSP-1, DSP-2) load but the chip does not answer.

## Output
- **Audio** the raw output of the DSP, about 32045 Hz (the PAL console runs it at 32041 Hz, the core reports 32045
  for both), two channels, 533 to 535 samples per frame on NTSC. The frontend resamples it. The original's own
  resampler is cut.
- **Video** 32 bit pixels. A frame has 224 lines on NTSC (the scanlines 8 to 231 of the PPU) and 239 on PAL, 448 and
  478 when interlaced (the other field is kept from the previous frame, like the original's weave). The width is 256,
  or 512 when any visible line is hi-res; the 256 pixel lines are doubled in that case. There is no horizontal filter.

## Cut
- Every option: region, the multitap setting (the multitap follows the player count), frame begin, scanline range, filters, renderer, clock rates, speculative execution.
- Cheats, save states, debugger, disassembler, MSU-1 (it reads audio files), the multithreaded renderer, the audio
  resampler, the horizontal filters and the deinterlacers.

## Progress
```
cpu/x86_64 (w65816, spc700)   done, checked against the original code
bus, dma, input, ppu          done
render, dsp, apu              done, checked against Supafaust
cart, machine, core           done
```
Checks made against Supafaust itself, built from the same commit:
- The 65816 against the original `Core65816` on 512 thousand random instruction sequences (every opcode 2000
  times): registers, flags, cycles and every memory access.
- The SPC700 against the original `spc700.inc` and its boot code on 500 thousand random programs of 6 runs each:
  registers and a hash of every bus access and internal cycle.
- The machine: Super Mario World, Donkey Kong Country 1, 2 and 3, and Chrono Trigger give the same video and the
  same audio, sample by sample, over 1200 frames (3000 for three of them). The registers and the frame cycles match
  too.
- The PPU: 1000 NTSC and 400 PAL synthetic cartridges that load random VRAM, CGRAM and OAM and random values in
  every PPU register (all modes, hi-res, interlace, overscan, mosaic, windows, colour math, sprite sizes) give the
  same frames.
- The DSP: 300 synthetic cartridges that upload a random SPC700 program and random BRR data and set random DSP
  registers (echo, noise, pitch modulation, envelopes) give the same audio for 160 frames each.

## Decisions
- The four APU ports are the real ones; they cost one fast cycle and catch the SPC700 up to the main CPU.
- The event list keeps the original's order of events with the same time.
- The scanline counter of the PPU is unsigned like in the original; a forced update after the frame wraps it on
  purpose.
- `InDMABusAccess` stays set after the HDMA initialisation until the next HDMA line, as in the original.
- When two layers tie, the original's x86 priority compare is used: the main screen compares the low byte of the
  priority word and the sub screen the high byte.
- The first interlaced frame differs from the original's: its deinterlacer has no previous field yet and copies
  the line above, while here the other field keeps whatever the buffer held (black on a fresh start) until it is
  drawn.
- The original reports the width of the first line only. Here the width is the widest line of the frame, so a few
  hi-res lines in a 256 pixel game (Donkey Kong Country) make that frame 512 pixels wide.
- SA-1 and Super FX: Kirby Super Star, Kirby's Dream Land 3 and Super Mario World 2 give the same video and audio as
  Supafaust over 1200 to 1800 frames. The Super FX runs without the instruction cache emulation (the original's default).
- The joypad buttons: B, Y, Select, Start, Up, Down, Left, Right, A, X, L and R follow the serial order of the pad;
  L and R are the frontend's bits 9 and 8 and may need to be swapped when tested by hand.

## Speed against Supafaust
Measured on 2026-12-25 on the same machine, both in a window of the same size, `run` milliseconds per frame from `dport perf` (20 s after 5 s of warm-up). The original is the `mednafen_supafaust` core of RetroArch.

| Game | ours ms | original ms | ours |
|---|---|---|---|
| donkey-kong-country-ii | 1.36 | 0.87 | +56% |
| donkey-kong-country-iii | 1.19 | 0.74 | +61% |
| kirby-iv | 2.72 | 2.22 | +23% |
| kirby-v | 2.74 | 1.96 | +40% |
| super-mario-world | 1.71 | 0.97 | +76% |
| super-mario-world-ii | 1.68 | 1.02 | +65% |
| **average of 6** | 1.90 | 1.30 | +47% |

- TODO: reach the speed of the original (today +47%). Not done: the cause was not profiled. To close: profile both on the slowest game above, fix, and measure again.

## Files and input
- **`.save`** (`~/.config/frontend/saves/nintendo-super/<game>.save`): the battery RAM of the cartridge, raw (up to 1 MB), TODO: check which coprocessor chips keep their own RAM and whether it is in these bytes.
- **System file** (`~/.config/frontend/system/nintendo-super/`): none.
- **Cache** (`~/.config/frontend/cache/nintendo-super`): none.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`). Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| B | B |
| Y | Y |
| SELECT | SELECT |
| START | START |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
| A | A |
| X | X |
| L | L |
| R | R |
