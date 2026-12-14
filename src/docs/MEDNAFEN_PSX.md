## Core
`src/cores/sony-ps1`, planned, based on Beetle PSX, libretro's Mednafen PSX (the `mednafen/psx` folder, GPL-2.0-or-later). Nothing is ported yet: the
folder only holds an empty `cpu/x86_64`. The core reads `.chd` discs (the same kind of file as `sony-ps2`).

## Source
```
repository    https://github.com/libretro/beetle-psx-libretro   (the module is mednafen/psx/)
branch        master
commit        e255beeca1860b593ca8f3f6909e8bc0946e1b3a
date          2026-12-14
clone         beetle-psx-libretro/ in the project root (clean copy, never edited, like pcsx2/)
license       GPL-2.0-or-later (the file headers say "version 2 ... or (at your option) any later version");
              copy it to src/licenses/mednafen-psx.md when the port starts
```
Beetle PSX is a fork of the `psx` module of the original Mednafen (tarball 1.32.1,
https://mednafen.github.io/releases/files/mednafen-1.32.1.tar.xz, C++, no lightrec, PGXP or hardware renderers). The original
was looked at on 2026-12-14 (22 thousand lines in `src/psx`) and left: the project follows libretro's tree, like Supafaust, and
Beetle is already C. The original stays as the reference to read when Beetle's change to a function is not clear.

Same family as Supafaust (`SUPAFAUST.md`): the same author's code style, so that port is the reference for the work
(C++ to Zig, the rules of `INFRASTRUCTURE.md`, and the Zig trap `&`, `^` and `|` have the same precedence).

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

## Measured on the clone (2026-12-14, commit b647f741 of the same day; the user's clone is e255beec, recount when the port starts)
The Beetle tree is already C, not C++, and it carries much more than the `psx` module (lightrec, PGXP, a GPU thread, HDR
and an `rhi` layer of 50 thousand lines that includes `parallel-psx`). Lines of `mednafen/psx/*.c` plus `*.h`:
```
cpu.c 3409 + cpu_run.h 2249     gte.c 2019        spu.c 2129       cdc.c 3029 (+ mednafen/cdrom 10767, mostly formats we cut)
gpu.c 4646, gpu_polygon.c 2420, gpu_sprite.c 751, gpu_line.c 361, gpu_polygon_sub.c 448, gpu_raster.h 1241,
gpu_common.h 1620, gpu_update.h 708, gpu_thread.c 1242 (cut)
dma.c 1341      mdec.c 973 (+ mdec_idct.h 266)      timer.c 505      sio.c 875      irq.c 102
frontio.c 6562 (the pad, memory card and all other peripherals: most of it is cut)
vcd.c 979 (cut: the CD player)
```
About 32 thousand lines in total before cutting. After cutting `frontio.c` down to the digital pad, DualShock and memory
card, and removing `gpu_thread.c`, `vcd.c`, lightrec, PGXP, the save state code and the options, the part we port is
about 18 to 22 thousand lines of C, so the Zig estimate below holds. The `psx` folder has no `.cpp`: the port source is C.
Not in `psx/`: `mednafen/state*.c`, `mempatcher*`, `settings*` and `video/` are not ported.

## Plan
Goal: under 30 thousand lines of Zig, estimated at about 21 thousand (the table is an estimate; the real counts of the
source are in the section above).
```
CPU R3000A (interpreter, no recompiler)                  4 k    cpu/x86_64
GTE                                                      2 k
GPU commands and VRAM (1024x512, 16 bit)                 2 k
GPU renderer, Vulkan (plus GLSL in shaders/)             3-4 k
SPU (ADPCM, reverb)                                      2.5 k
CD-ROM controller and sector reading from the CHD        2.5 k
MDEC                                                     1 k
DMA, timers, interrupts, pad, memory card                3 k
```
- **Video.** First a software rasterizer from the Mednafen `psx/gpu*` files, sent as pixels (`VIDEO_MODE_CPU`, the same
  exception the Nintendo 64 core took, see `MUPEN64PLUS.md`). Then a small Vulkan renderer written in Zig, following the
  design of the SwanStation hardware renderer (VRAM as one image, triangles with paletted 15-bit textures, blending,
  resolution scale and anisotropic filtering from the frontend). It does **not** port `parallel-psx` (Beetle HW): it
  depends on Granite, a large library. The software rasterizer stays as the exactness reference while the Vulkan one is written.
- **CPU.** Interpreter only. A 33 MHz R3000 runs at full speed on any host, so there is no recompiler in the first
  version. The interpreter is plain code; `cpu/x86_64` holds it like the other Zig cores, and arm64 and riscv64 start
  from a copy.
- **Saves.** Memory cards as `CARD` sections (slots "1" and "2"), the kind already listed in `INFRASTRUCTURE.md`.
- **Input.** Digital pad first, then DualShock sticks (left stick in bits 16 to 31 of the mask and `core_set_stick_right`
  for the right one). The button table goes into this document when the core exists.

## Cut
- Everything of the Mednafen driver and of Beetle's libretro layer: settings, the file browser, the CD player and its
  menus, save states, rewind, cheats, the debugger, logging and screenshots.
- Disc formats other than CHD (`.cue`, `.bin`, `.iso`, `.pbp`, `.m3u`), the multi-disc switching and the SBI/subchannel
  files. The frontend hands over one CHD.
- Peripherals other than the pad and the memory card: multitap, mouse, light gun, GunCon, NeGcon, link cable, PSX
  expansion cards.
- Every video and audio filter and every option: the core outputs the raw picture, the frontend does the effects.
- Per-game tables and patches: none, like every other core.

## Checks to do before the first line
1. Done: the module is GPL-2.0-or-later. If the Vulkan renderer only follows the design of SwanStation (GPL-3.0) and is
   written new, no SwanStation code is copied, so there is no GPL-2 and GPL-3 conflict.
2. Done: line counts above. Still to check: the lines of `gpu.c` that are really the PS1 GPU and not Beetle's thread,
   PGXP and HD texture code.
3. Whether `core_get_vulkan_needs` is needed (the renderer should run with the frontend's default feature list).
4. The BIOS file and region (NTSC-U, NTSC-J, PAL) and how the core picks the video standard (50 or 60 Hz) from the disc.

## Progress
```
nothing written
```
