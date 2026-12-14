## Core
`src/cores/sony-ps1`, planned, based on the `psx` module of the original Mednafen (GPL-2.0-or-later). Nothing is ported yet:
the folder only holds an empty `cpu/x86_64`. The core reads `.chd` discs (the same kind of file as `sony-ps2`).

## Source
The original Mednafen, not Beetle PSX (the libretro fork). Mednafen has no public git repository: it is released as a tarball.
```
release       1.32.1 (ChangeLog "-- 1.32.1: --", the psx files are dated 2024-04-05)
file          https://mednafen.github.io/releases/files/mednafen-1.32.1.tar.xz
sha256        de7eb94ab66212ae7758376524368a8ab208234b33796625ca630547dbc83832
downloaded    2026-12-14
clone         mednafen/ in the project root (the tarball unpacked, clean copy, never edited, like pcsx2/)
module        mednafen/src/psx/ (C++), with the disc code of mednafen/src/cdrom/
license       GPL-2.0-or-later (every file header says "version 2 of the License, or (at your option) any later
              version"; COPYING is the GPL-2.0 text); copy both to src/licenses/mednafen-psx.md when the port starts
```
Why the original and not Beetle: Beetle (https://github.com/libretro/beetle-psx-libretro, commit b647f741 of 2026-12-14) is
a fork already converted to C that carries lightrec, PGXP, a GPU thread, HDR and an `rhi` layer of about 50 thousand lines
(with `parallel-psx`). The original has none of it, so there is nothing to throw away, and it is the real design the port
rules ask for ("Faithfulness" in `INFRASTRUCTURE.md`). The price is C++ instead of C. Beetle stays as a reference for how
Mednafen's code was changed to run a hardware renderer.

Same family as Supafaust (`SUPAFAUST.md`): the same author's code style, so that port is the reference for the work
(C++ to Zig, the rules of `INFRASTRUCTURE.md`, and the Zig trap `&`, `^` and `|` have the same precedence).

## Why this emulator
Chosen on 2026-12-14 after comparing PCSX-ReARMed, Beetle PSX, SwanStation and DuckStation; the original Mednafen was picked over Beetle the same day.
- Best compatibility of the candidates: CPU, GTE, CD-ROM and SPU follow the hardware closely.
- Small and clean: the `psx` module is about 22 thousand lines of C++ (measured below), with a software GPU only, no user
  interface and no libretro layer.
- Discarded: DuckStation (CC BY-NC-ND since 2024, derivative works are not allowed), SwanStation (GPL-3.0, Vulkan ready
  but over 100 thousand lines with its UI and recompiler), PCSX-ReARMed (HLE BIOS but lower accuracy and no Vulkan).
- **No HLE BIOS.** HLE was dropped as a requirement: its compatibility ceiling is lower than a real BIOS. The core names
  the BIOS with `core_get_system` and the frontend reads it from `~/.config/frontend/system/sony-ps1/`. The file is
  decided when the port starts (`scph5501.bin` or `scph1001.bin`). If a BIOS file becomes a problem, the OpenBIOS of
  PCSX Redux (GPL-2.0) embedded in the core is the fallback, and costs few lines.

## Measured on the original (2026-12-14)
Lines of `mednafen/src/psx/` (the whole folder is 21,984 lines with `.cpp`, `.h` and `.inc`):
```
cpu.cpp 2824 + cpu.h 280                     R3000A interpreter, with the scratchpad, cache and the delay slots
gte.cpp 1697                                 geometry engine
gpu.cpp 1704, gpu_polygon.cpp 637, gpu_line.cpp 299, gpu_sprite.cpp 274, gpu_common.inc 424, gpu.h 276   software GPU
spu.cpp 1666 + spu_reverb.inc 217 + spu_fir_table.inc 256 + spu.h 355                                      sound
cdc.cpp 2567 + cdc.h 298                     CD-ROM controller
mdec.cpp 889        dma.cpp 804        timer.cpp 547        irq.cpp 174        sio.cpp 131
psx.cpp 2469                                 memory map, boot, the main loop, settings (a part is the driver and is cut)
frontio.cpp 1091 + frontio.h 202 and input/ 4254 (nine devices)    pad and memory card only: about 2.3 thousand kept
debug.cpp 730, dis.cpp 421                   cut
```
`mednafen/src/cdrom/` is 11,211 lines of image formats (CUE, CCD, audio files, EDC and ECC recovery) that we do not need:
the frontend reads the CHD and the core only decodes its sectors. The part that is kept is the sector layout of
`CDUtility.cpp` (368 lines).
Without the debugger, the disassembler, seven of the nine input devices and the driver code of `psx.cpp`, the part we port is
about 17 to 18 thousand lines of C++. Converted to Zig, about 15 to 17 thousand plus the Vulkan renderer: the 30 thousand limit holds with room.
The renderer in the original is a software rasterizer in the `gpu_*` files, which is the exactness reference.

## Plan
Goal: under 30 thousand lines of Zig. The counts of the source are in the section above; the table below is the estimate of
the Zig result.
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
- Everything of the Mednafen driver (outside `src/psx`): settings, the file browser, the CD player and its
  menus, save states, rewind, cheats, the debugger, logging and screenshots.
- Disc formats other than CHD (`.cue`, `.bin`, `.iso`, `.pbp`, `.m3u`), the multi-disc switching and the SBI/subchannel
  files. The frontend hands over one CHD.
- Peripherals other than the pad and the memory card: multitap, mouse, light gun, GunCon, NeGcon, link cable, PSX
  expansion cards.
- Every video and audio filter and every option: the core outputs the raw picture, the frontend does the effects.
- Per-game tables and patches: none, like every other core.

## Checks to do before the first line
1. Done: the module is GPL-2.0-or-later (headers of cpu.cpp and the others). If the Vulkan renderer only follows the design of SwanStation (GPL-3.0) and is
   written new, no SwanStation code is copied, so there is no GPL-2 and GPL-3 conflict.
2. Done: line counts above.
3. Whether `core_get_vulkan_needs` is needed (the renderer should run with the frontend's default feature list).
4. The BIOS file and region (NTSC-U, NTSC-J, PAL) and how the core picks the video standard (50 or 60 Hz) from the disc.

## Progress
```
nothing written
```
