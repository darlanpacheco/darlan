## Core
`src/cores/nintendo-gba`, based on mGBA (MPL-2.0), reads `.gba` files only.

## Source
```
repository    https://github.com/mgba-emu/mgba
branch        master
commit        190a68d6095d6d9ce71f0bf56a359d5db5589cfc
date          2026-11-15
version       0.11.0 in development (git describe: 0.10.0-1448-g190a68d60)
```
To update, compare this commit with the new one (`git diff 190a68d60 <new> -- src/arm src/gba src/core/timing.c`)
and port only the changes to the files the core kept.

## Kept
- **CPU** ARM7TDMI interpreter, ARM and Thumb instruction sets, banked registers, IRQ, SWI and undefined
  instruction exceptions, wait states and prefetch timing. Lives in `cpu/x86_64`.
- **Memory** BIOS area, work RAM, I/O registers, palette, VRAM, OAM, cartridge ROM, wait state control, open bus.
- **Video** software renderer: bitmap and tiled modes 0 to 5, affine backgrounds, sprites, windows, blending,
  mosaic, mid-frame register changes.
- **Audio** the two Direct Sound channels and the four Game Boy channels, mixed to stereo.
- **DMA and timers** all four DMA channels and all four timers, including timer-driven audio.
- **BIOS** the HLE BIOS replacement from mGBA. No BIOS file is ever read.
- **Saves** SRAM, Flash 64K, Flash 128K and EEPROM, detected by the per-game override table.
- **Cartridge clock** the GPIO real-time clock used by the Pokemon games.
- **Overrides** the per-game table of save types and hardware. It is data, not an option.
- **Wii U Virtual Console opcodes** ignored like mGBA does, so injected ROMs keep running.

## Cut
- Game Boy and Game Boy Color (`gb/`, `sm83/`), except the four sound channels the GBA reuses.
- Every option: BIOS choice, skip BIOS, frame skip, idle loop detection, color correction, interframe blending,
  audio buffer size, renderer choice, override editing.
- Debugger, disassembler, breakpoints (`BKPT` behaves as an undefined instruction, like the real ARM7TDMI).
- Cheats (GameShark, Action Replay, CodeBreaker).
- Save states, rewind, GameShark save import.
- Link cable, wireless adapter, multiplayer, Dolphin link, e-Reader.
- Sensors: solar (Boktai), gyroscope (WarioWare: Twisted!), tilt (Yoshi's Universal Gravitation), rumble.
- Unlicensed and bootleg cartridge mappers (Vast Fame and others).
- OpenGL renderer, tile cache, video logging, screenshots.
- Qt and SDL interfaces, scripting, configuration files, logging.

## Progress
```
cpu/x86_64 (arm7, arm, thumb)    done, tested with a small ARM and Thumb program
timing, memory, io, sio, gba     done
bios.zig, bios_data.zig          done (HLE BIOS image and every SWI mGBA emulates in HLE)
video.zig, renderer.zig          done, modes 0 to 5, sprites, windows, blending, mosaic
dma.zig, timer.zig               done
savedata.zig, gpio.zig           done (SRAM, Flash, EEPROM, cartridge clock)
overrides.zig                    done (103 games, Pokemon hacks)
audio.zig, psg.zig               done: Direct Sound A/B, the four Game Boy channels, bias, mixing to 32768 Hz
core.zig                         done, exports the core API
```
Tested headless: Super Mario Advance 2 (title screen), Pokemon Emerald (menu), Kirby: Nightmare in Dream Land
(in game). Audio checked headless on Pokemon Emerald (music in the intro, 548 samples per frame).

## Decisions
- The coprocessor instructions (`MRC`, `MCR`, `CDP`, `LDC`, `STC`) raise the undefined instruction exception
  because the GBA has no coprocessor.
- The link port behaves as if no cable is connected: transfers finish with empty data and raise their interrupt,
  so games that probe for a cable keep running.
- `BIOS skip` is cut: the HLE BIOS runs its own short start-up and jumps to the cartridge, like mGBA without a BIOS.
- The tiled background renderer (mode 0) draws pixel by pixel instead of mGBA's macro-unrolled tile loops, with the
  same rules (map lookup, flips, palettes, mosaic, out-of-range tiles).
- mGBA's dirty scanline cache is cut: every scanline is drawn every frame, same output.
- Debug features of the renderer are cut: layer highlight and layer disable.
- The cartridge clock reads the time the frontend sends with `core_set_clock`, never the system clock.
- Saves live in memory: the frontend sends the save bytes at load time and writes them back when the core reports a
  change. The clock offset mGBA stores at the end of save files is not written.
- `vbaBugCompat` (a VBA quirk mode for Pokemon ROM hacks) is cut.
- The mixer output is fixed at 32768 Hz: when a game raises the sound resolution (SOUNDBIAS), the extra samples of
  each 1/16384 s step are averaged down to two, so the frontend always receives one rate.
- The MP2K high quality mixer (an mGBA option that replaces the game's sound driver) is cut.
- Idle loop detection and the AGB print debug channel are cut: they are an optimization and a developer tool.
- The ROM is copied into a buffer the core owns. Non power of two ROMs become a 32 MiB buffer and 1 MiB ROMs
  (Classic NES) are mirrored four times, like mGBA.
- The frontend's `RESOLUTION-SCALE` and `ANISOTROPIC` do not apply: the core renders 240x160 on the CPU.

## Files and input
- **`.save`** (`~/.config/frontend/saves/nintendo-gba/<game>.save`): the save memory of the cartridge, raw, with the size of its type: SRAM 32 KB or 64 KB, Flash 64 KB or 128 KB, EEPROM 512 B or 8 KB. A game without save memory gives size 0.
- **System file** (`~/.config/frontend/system/nintendo-gba/`): none (the GBA BIOS is built in the core).
- **Cache** (`~/.config/frontend/cache/nintendo-gba`): none.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`). Buttons of `core_get_keybinds`:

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
| L | L |
| R | R |
