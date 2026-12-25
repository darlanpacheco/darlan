# Mednafen PSX

## Core
`src/cores/sony-ps1`, PlayStation, in Zig (about 8 thousand lines), based on Beetle PSX, libretro's Mednafen PSX (the `mednafen/psx` folder,
GPL-2.0-or-later, `src/licenses/mednafen-psx.md`). The graphics chip, the CD controller and the controller port follow the original Mednafen, which
has the same logic without the additions of Beetle. It reads `.ps1` files (`.chd` discs under that name) and draws on the CPU (`VIDEO_MODE_CPU`).

## Source
```
repository    https://github.com/libretro/beetle-psx-libretro   (the module is mednafen/psx/)
commit        b83abfeae6f02c1580200a18a4f667ac5c1746fc
date          2026-12-22
clone         beetle-psx-libretro/ in the project root (never edited)
reference     mednafen/ in the project root (the original, src/psx/)
license       GPL-2.0-or-later
```

## Files
```
core.zig, machine.zig      the core interface and the frame loop
cpu/x86_64/r3000.zig, gte.zig    R3000A interpreter and geometry engine
bus.zig, events.zig, irq.zig, timer.zig, dma.zig    memory map, scheduler, interrupts, timers, DMA
gpu.zig, raster.zig        graphics commands, display timing and software rasterizer
spu.zig, gauss.zig         sound
mdec.zig                   video decompression
cdc.zig, cdaudio.zig       CD controller, CD-DA and CD-XA audio
disc.zig, chd.zig, flac.zig    disc tracks and .chd reader (LZMA, deflate, Zstandard, FLAC)
pad.zig, controller.zig, card.zig, sio.zig    controller port, DualShock, memory card, serial port
```

## Why this emulator
Chosen on 2026-12-14 after comparing PCSX-ReARMed, Beetle PSX, SwanStation and DuckStation.
- Best compatibility of the candidates: CPU, GTE, CD-ROM and SPU follow the hardware closely.
- Small and clean: the `psx` module is about 25 to 30 thousand lines of C++ without the hardware renderers, no user
  interface and no libretro layer inside it.
- Discarded: DuckStation (CC BY-NC-ND since 2024, derivative works are not allowed), SwanStation (GPL-3.0, Vulkan ready
  but over 100 thousand lines with its UI and recompiler), PCSX-ReARMed (HLE BIOS but lower accuracy and no Vulkan).
- **No HLE BIOS.** HLE was dropped as a requirement: its compatibility ceiling is lower than a real BIOS. The core names
  the BIOS with `core_get_system` and the frontend reads it from `~/.config/frontend/system/sony-ps1/`. The file is
  decided when the port starts (`scph5501.bin` or `scph1001.bin`). If a BIOS file becomes a problem, the OpenBIOS of
  PCSX Redux (GPL-2.0) embedded in the core is the fallback, and costs few lines.

## Size
The original `src/psx` of Mednafen is about 26 thousand lines of C++; Beetle's `mednafen/psx` is about 32 thousand lines of C with
its additions (measured on 2026-12-14). The port is 8373 lines of Zig:
```
core root      6883    (cdc 1068, gpu 903, spu 742, raster 591, mdec 452, chd 361, dma 357, the rest under 280 each)
cpu/x86_64     1495    (r3000 895, gte 600)
```

## Kept
R3000A and GTE, memory map and access timings, interrupts, timers, the seven DMA channels, the GPU commands with VRAM, texture
cache and display timing, SPU with reverb, CD controller with its commands, CD-DA and CD-XA, MDEC, controller port with
DualShock, memory card, serial port registers.

## Cut
Settings, libretro layer, save states, rewind, cheats, debugger, PSF player, CD player, disc formats other than `.chd`,
lightrec, PGXP, GPU thread, hardware renderers, mouse, light guns, NeGcon, dance pad, link cable.

## State (2026-12-22)
Compiled and run without a window (a test harness that calls the core). With `scph5501.bin` it boots the BIOS, shows the Sony and PlayStation
screens with sound, reads a small test disc made for this (`SYSTEM.CNF` and a program of a few instructions) and runs it, at about 200 frames per
second. The disc reader gave the same data as `chdman` on the first 4000 sectors of a real image and on generated audio.

Resident Evil II runs through Arcadia; without a window it goes through the opening video (MDEC), the title menu and the demo
inside the police station.

**Not tested:** playing with the gamepad, saving on the memory card, sound by ear, other commercial games.

## Differences from Beetle and Mednafen
- **NTSC only.** The video clock is the NTSC one and the BIOS is the American one; European and Japanese discs are reported with their region and
  the BIOS refuses them.
- **Software rasterizer only**, at the native resolution. Resolution scale and anisotropic filtering do nothing. The Vulkan renderer of the plan is
  not written.
- **Interpreter only**, without the recompiler, overclock, PGXP, the GPU thread or the other additions of Beetle.
- **Discs:** one `.chd` with raw tracks (`MODE1_RAW`, `MODE2_RAW`, `AUDIO`). A `.chd` with 2048 byte tracks (made from an `.iso`) is refused, and so
  is every other format. There is **no disc change**: a game of more than one disc cannot go past the first.
- **Subchannel Q is made from the track table**, not read from the image: games protected by LibCrypt (PAL) do not work.
- **No error correction** of the sectors: the image is taken as right. The sync bytes and the ECC that the `.chd` leaves out are not rebuilt (a
  game only sees the ECC if it reads the whole sector).
- **One memory card**, in slot 1.
- **Controllers:** up to 8 DualShocks, starting in digital mode. No rumble, mouse, light gun or NeGcon.
- **Multitap** (`multitap.zig`, from `input/multitap.cpp`): plugged by the player count, on port 1 with 3 to 5 players and on both
  with 6 to 8, where Mednafen has a setting per port. The memory card stays on the first slot of port 1.
- **No HLE BIOS**, save states, cheats, options or per-game settings.

## TODO
- TODO: port disc change, European and Japanese discs and LibCrypt subchannel files (see the review table). Not done: decided on 2026-12-24 and not written yet. To close: port each one and run a game that needs it.
- TODO: play with the gamepad, listen to the sound and check that the save comes back. Not done: the tests ran without anyone playing. To close: a session of each through Arcadia.
- TODO: compare speed, picture and sound with Mednafen on the same game and machine. Not done: the original is not installed. To close: build the clone in the project root and run `core_perf.py -r <its fps>`.
- TODO: try more commercial games. Not done: only Resident Evil II was run. To close: run the other discs of `roms/sony-ps1` and record each one here.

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
| Memory card of slot 1 | core, frontend writes it | keep | `core_get_save` |
| BIOS choice | frontend reads the file | keep | `scph5501.bin` only |
| HLE BIOS | - | remove | decided on 2026-12-14 |
| Disc change (games of 2 or more discs) | core | keep | to port; today such a game stops at the end of disc 1 |
| Memory card of slot 2 | core | remove | not ported |
| Rumble | frontend | remove | not ported; the frontend does not send rumble |
| European and Japanese discs (PAL, other BIOS) | core | keep | to port; today the BIOS refuses them |
| Multitap (up to 8 players) | core | keep | `multitap.zig` |
| Vulkan renderer and resolution scale | core | remove | software renderer at native resolution |
| Subchannel files (`.sbi`, LibCrypt) | - | keep | to port; today LibCrypt games do not work |
| Mouse, light guns, NeGcon, dance pad, link cable | - | remove | the frontend cannot feed them |
| Overclock, PGXP, recompiler, CD speed up | - | remove | not ported |

## Performance
Through Arcadia (`mangohud`, `FRONTEND_PROFILE=1`), 2026-12-22, two runs, 10 s of warm-up ignored. No original emulator is installed to
compare with.

| Game | Core runs/s | `run` ms | `run` max ms | draws/s |
|---|---|---|---|---|
| Resident Evil II, 150 s | 58.6 (one second at 32) | 5.1 | 838 | 2700 |
| Resident Evil II, 40 s | 58.8 (one second at 31) | 4.5 | 501 | 2400 |

**Stalls.** The long frames come from reading the disc: the game is on a USB hard disk and the frontend maps the file, so each new
part is read while the emulation waits. Without a window, with the whole file in memory, 9000 frames had none above 16 ms; with the
file mapped and out of the cache, 10 frames took 66 to 695 ms.

- TODO: read the game ahead of the core (`madvise` with `WILLNEED` on the mapping, in the frontend). Not done: it changes the
  frontend for every core. To close: add it, run Resident Evil II from the USB disk with a cold cache and compare the maximum.

## Files and input
- **`.save`** (`~/.config/frontend/saves/sony-ps1/<game>.save`): the memory card of slot 1, raw, 128 KB (the `.mcr` of other emulators).
- **System file:** `~/.config/frontend/system/sony-ps1/scph5501.bin` (512 KB, the BIOS of the American console, SHA-1
  `0555c6fae8906f3f09baf5988f00e55f88e9f30b`). Without it the game does not open.
- **Cache:** none.
- **Game file:** `.ps1`, a `.chd` image with that name (`chdman createcd`); `.ps2` is the same for the PlayStation 2 core.
- **Input.** Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A | Circle |
| B | Cross |
| X | Triangle |
| Y | Square |
| SELECT, START | SELECT, START |
| UP, DOWN, LEFT, RIGHT | directions |
| L, R | L1, R1 |
| L2, R2 | L2, R2 |
| L3, R3 | L3, R3 |

The left stick moves the directions in digital mode and is the left stick in analog mode; the right stick is the right stick. Games that use the
sticks switch the controller to analog mode by themselves; SELECT + L3 + R3 does the work of the Analog button.
