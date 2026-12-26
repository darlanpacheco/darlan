## Core
`src/cores/nintendo-64`, based on Mupen64Plus (GPL-2.0-or-later), reads `.z64` files only (big-endian, first word
`0x80371240`). `.n64` and `.v64` are refused by the frontend; converting them is not the core's job.

## Source
```
repository    https://github.com/mupen64plus/mupen64plus-core
branch        master
commit        daae68e2cc871cef4ac76e162c173894d052a28d
date          2026-11-10
```
The RSP (`mupen64plus-rsp-cxd4`) comes from `parallel-n64` and the RDP from ParaLLEl-RDP:
```
repository    https://github.com/libretro/parallel-n64
commit        3b0a88f1244653c87378265490a2749bdcdea72a
date          2026-12-22
repository    https://github.com/Themaister/parallel-rdp-standalone
commit        388d70f5835b352d841d9d9e5a08c5de01470f41
date          2024-11-09
```
The clones were made on 2026-12-22, after the first port; the exact commits used then were not recorded.

## Plan
- **CPU** the R4300i interpreter (`pure_interp.c`), no recompiler. A recompiler may come later and lives in
  `cpu/x86_64`.
- **RCP** MI, VI, AI, PI, SI, RI and RDRAM from `src/device`.
- **RSP** LLE, ported from `mupen64plus-rsp-cxd4` (the HLE of `mupen64plus-rsp-hle` only hands display lists to a video plugin; the RDP needs the RSP microcode to run). No microcode file is read.
- **PIF** boot done by the core itself, no PIF ROM file.
- **RDP** ParaLLEl-RDP ported to Zig with its compute shaders (`renderer.zig`, `shaders/`), on the frontend's Vulkan device.
- **Saves** `CART` section (EEPROM, SRAM, Flash) and `CLOK` for the cartridge clock.

## Cut
- Plugin system, configuration (`api/config.c`), every option.
- Save states, netplay, debugger, cheats, screenshots, logging.
- 64DD (`dd/`), Game Boy cartridge (`gb/`), Transfer Pak.
- Recompilers (`new_dynarec`, `x86`, `x86_64` dynarec) in the first version.

## Progress
```
cpu/x86_64/r4300.zig             done: integer instructions, branches and delay slots, loads and stores, multiply and
                                 divide, CP0, TLB instructions, exceptions, CP2 latch. Tested with two small MIPS programs
cpu/x86_64/tlb.zig               done
cpu/x86_64/interrupt.zig         done: the event queue and the interrupt dispatch
cpu/x86_64/cp1.zig               done: single and double arithmetic, conversions, comparisons, branches, loads and stores,
                                 FR bit, rounding modes through MXCSR. Tested with a small program
memory.zig, device.zig           done: the 64 KiB region table, the physical map, power on and the interrupt handlers
rdram.zig, ri.zig, mi.zig        done
pi.zig, si.zig                   done: registers, DMA timing and interrupts. The cart and PIF sides are hooks (part 3)
vi.zig, ai.zig                   done: registers, timing, the vertical interrupt and the audio DMA FIFO
cart.zig                         done: the ROM, the header, the PI DMA, EEPROM 4K/16K, SRAM and Flash with one save buffer
pif.zig, controller.zig, joybus.zig  done: PIF RAM and channels, the CIC challenge, the HLE boot, the standard controller
overrides.zig                    done: the save type of each game from the Mupen ini
rsp.zig, rsp_tables.zig          done: LLE RSP from mupen64plus-rsp-cxd4 (scalar unit, vector unit, reciprocal table, loads and stores,
                                 SP registers, both DMAs, the task and interrupt logic of the Mupen core). Tested with
                                 small RSP programs
rdp.zig                          registers (DPC, DPS) and a command list walker that raises the DP interrupt on
                                 SYNC_FULL and calls the renderer through `rdp.execute_command`
core.zig                         done: load and HLE boot, one frame per call, VI scan-out to XRGB8888, audio resampled
                                 to 44100 Hz, input (buttons plus stick), save. Tested end to end with a synthetic ROM
vk.zig, output.zig               done: Vulkan function loader fed by the frontend's context, and the output image the core hands back
renderer.zig, scanout.zig        the RDP renderer (ParaLLEl-RDP compute shaders in `shaders/`) and the VI scan-out; TODO: write the state of each game here
```
Tested with a synthetic ROM: the HLE boot running the IPL3 code from DMEM, a PI DMA from the ROM, the controller and
EEPROM read through the PIF and SI, an EEPROM write that shows in the save buffer, and a DMA into SRAM. Before that,
with MIPS programs on the real map: the VI interrupt through the idle loop, RDRAM and MI reads and masked
writes, a PI DMA through a fake handler and the audio samples the AI FIFO produces.

## Decisions
- The only accepted extension is `z64`.
- The reported frame rate is 60.0 even for PAL games (the VI clock is 50 Hz there); pacing for PAL is not done.
- The VI scan-out only reads the framebuffer: no anti-aliasing, dither, divot or gamma. The frontend's FXAA covers part of it.
  The picture size comes from the VI scale registers and snaps to 240 or 480 lines.
- Video: the core reports `VIDEO_MODE_VULKAN` and renders on the frontend's device.
- Input: the frontend sends the left stick in bits 16 to 31 of the button mask (see INFRASTRUCTURE.md). The core maps
  A, B, Start, D-pad, L, R to the N64 buttons, L2 to Z, X, Y, R2 and R3 to C-Up, C-Left, C-Right and C-Down. Up to 4 controllers,
  connected by the player count (`core_set_players`).
- The CPU folder knows nothing about the rest of the core: the bus (`read_word`, `write_word`, `interrupt_pending`)
  and the device interrupt handlers are function pointers the core sets, like the GBA's memory table.
- `CountPerOp` is fixed at 2 and its denominator at 0 (Mupen64Plus defaults). Only the pure interpreter exists, so the
  cached interpreter, the dynarec and their block invalidation are not ported.
- The interrupt queue keeps Mupen's 16 node pool and event order; savestate, reset and NMI jobs and the 64DD events are
  cut, and their handlers are empty.
- `LLD` and `SCD` stop the CPU, as in Mupen (not implemented).
- `TLBWR` with a Random value past the 32 entries does nothing instead of reading out of bounds.
- COP1 arithmetic always runs with the host rounding mode taken from FCR31 (SSE MXCSR, set by inline assembly in
  `cp1.zig`, restored with `cp1.restore_host()` after each frame). Float to integer conversions that overflow return
  the x86 "indefinite" value (INT_MIN), like Mupen on x86. Exceptions, flags and the unimplemented operation traps
  are not emulated (Mupen's default build), except DCFC1 and DCTC1.
- The RSP is LLE. The RSP source ported is `mupen64plus-rsp-cxd4` (inside `parallel-n64`): scalar unit, vector unit and DMA. It also runs
  the audio microcode, so no audio HLE is needed.
- The bus is a table of 0x2000 regions of 64 KiB (the CPU only sends physical addresses below 0x20000000). Every
  device is a module with `read_*(address)` and `write_*(address, value, mask)` functions, there is no `opaque`
  pointer because each device exists once.
- The PI and SI do not know the cart and the PIF: they call hooks (`pi.dma_handler_for`, `si.pif`) that parts 3 and 4
  fill. Until then a PI DMA is ignored and an SI DMA moves zeros.
- The RDRAM is 8 MiB (with the Expansion Pak), the Mupen default.
- The SI and PI interrupt jitter (`RandomizeInterrupt`, on by default in Mupen) uses a fixed-seed xorshift generator, so
  runs are repeatable. `SiDmaDuration` is fixed at 0x900 and the AI DMA modifier at 1.0 (Mupen defaults).
- The AI does not talk to an audio backend: the samples it plays are appended to a buffer (left is the high half of
  the word, right the low half) at the DAC rate it reports in `ai.sample_rate`. Resampling to the single rate the
  frontend receives is done in the core glue.
- The VI clock is NTSC (48681812 Hz, 60 Hz) until the cart reports the region (`vi.set_standard`).
- IS-Viewer, the 64DD mappings and the framebuffer hooks (`pre_framebuffer_read`, `post_framebuffer_write`) are cut.
- The ROM is copied into a 64 MiB buffer the core owns (the largest cart). It must start with the `.z64` word
  `0x80371240`; the frontend already refuses other extensions.
- `overrides.zig` is generated from `mupen64plus.ini` and keeps only the save type of each ROM, because the ROM cannot
  say which save it uses. `CountPerOp`, `DisableExtraMem`, `SiDmaDuration` and `AiDmaModifier` were per-game changes of
  behavior and are cut: the core runs every game with `CountPerOp` 2 and an SI DMA of 0x900. Rumble,
  Controller Pak, Transfer Pak and cheats are cut. An unknown ROM gets a 4K EEPROM, like Mupen.
- There is no BIOS: the PIF ROM does not exist, the core runs Mupen's HLE boot (the CPU starts in DMEM at
  `0xA4000040` with the IPL3 code copied from the ROM). The CIC type comes from the sum of the IPL3 words.
- One save buffer: EEPROM when the table says so, otherwise SRAM or Flash, picked by the first access (or by the size
  of the save the frontend sends: 32768 is SRAM, 131072 is Flash). The bytes are in N64 order, like raw `.eep`,
  `.sra` and `.fla` files. Flash is the MX29L1100.
- Cut for now because the core API returns one save block: the Controller Pak, the Animal Forest clock and the
  Rumble, Transfer and Bio paks. They come back with the sections of the save format.
- Up to 4 controllers. The joybus answers with the four raw bytes of the N64 controller (buttons, X, Y); the glue converts
  the frontend input to them.
- The RSP yields to the CPU when a microcode polls SP_STATUS (the first time after 32767 reads, then after 16), the way the
  Mupen core expects from cxd4; the task is resumed by the SP interrupt event.
- Vector load/store variants not covered by cxd4 (LFV, SWV, LWV) do nothing; LPV and LUV with an element other than 0 use
  the rotated byte order.

## Tested with real ROMs
Headless, 900 frames each, before the renderer existed (the RDP walked the command list and drew nothing). TODO: repeat with the renderer and write the picture state of each game:
```
Super Mario 64       runs: the RSP runs the real F3DEX task, ~574 thousand RDP commands, audio and input work
Zelda Ocarina        runs: ~632 thousand RDP commands
Zelda Majora's Mask  runs: ~564 thousand RDP commands
Donkey Kong 64       passes its boot check and plays audio, but stops asking for graphics tasks after ~250 frames
```
Bugs found with these ROMs and fixed in the core, none of them per game:
- A stale `CHECK_INT` event raised an interrupt exception when the interrupt was already masked or served
  (`check_int_handler` now checks IE, EXL, ERL and the pending bits again). It corrupted thread contexts.
- `check_interrupt` queued one `CHECK_INT` per call, and 19 SYNC_FULL in a single task exhausted the 16-node event pool,
  dropping the RSP end-of-task event. It now keeps one `CHECK_INT` at most and the pool has 32 nodes.
- `ldmxcsr` was loading the wrong operand in optimized builds.
- The RSP runs inside the CPU's write to SP_STATUS, so a microcode that waits for the CPU to release the semaphore never
  saw it released. The RSP now yields when it reads a semaphore that is held (like it already does when it polls
  SP_STATUS). The 6105 IPL3 needs this: its RSP routine writes a block to RDRAM that Donkey Kong 64 checks at boot.
- The sizes of the shaded and textured RDP triangle commands were wrong (22 and 20 dwords, not 26 and 24), which
  desynchronized the command list after the first one.

Open problem: Donkey Kong 64 keeps running its OS threads and audio, but no graphics task is issued after about frame
250. The cause is not found. No game specific change was made for it.

## Video filters

The VI filters of the console (edge anti-aliasing, bilinear scale, divot filter, dither filter and gamma dither) are
turned off in `scanout.zig`. The core hands over the raw image and every effect belongs to the frontend.

## Files and input
- **`.save`** (`~/.config/frontend/saves/nintendo-64/<game>.save`): the memory of the cartridge, raw: EEPROM (512 B or 2 KB), SRAM (32 KB) or Flash (128 KB), by what the game uses; size 0 when it has none. TODO: check whether the Controller Pak is saved.
- **System file** (`~/.config/frontend/system/nintendo-64/`): none.
- **Cache** (`~/.config/frontend/cache/nintendo-64`): none.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`); the left stick comes in the same call. Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A | A |
| B | B |
| L2 | Z |
| START | START |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
| L | L |
| R | R |
| X | C-UP |
| R3 | C-DOWN |
| Y | C-LEFT |
| R2 | C-RIGHT |

## Performance (2026-12-22, Super Mario 64 under `mangohud`, RTX 3050)
- 57 to 59 core runs per second, about 16.5 ms per run (it was 40 and 24 ms).
- What made the difference: no wait for the GPU when RDRAM is uploaded, the ring of 4 submits, CPU-cached readback memory.
  The RSP on 8 lanes and the split shaders of ParaLLEl-RDP gave no measurable change on this machine.
- The RSP vector instructions are identical to the previous lane by lane code on 4 million random operations.
- The GPU stays in a low power state (about 470 of 2100 MHz), so every wait for it is longer than it needs to be.
- Goal (owner): performance comparable to the original emulator, not just 60 per second.
- TODO: compare with the original (RetroArch `parallel_n64` with ParaLLEl-RDP, the cxd4 RSP and the dynamic recompiler),
  both uncapped, same game and machine. Not done: the owner asked for it after the recompiler. To close: measure the time per
  frame of both; then finish the recompiler and make the scalar part of `rsp.zig` cheaper until they are comparable.
- TODO: ParaLLEl-RDP imports the RDRAM as the GPU buffer (`VK_EXT_external_memory_host`); the core still copies 8 MB. To
  close: ask for the extension in the frontend and import `rdram.dram`.

## Deviations of the renderer from ParaLLEl-RDP
- No subgroup operations (`SUBGROUP 0`), a path the original also has for devices without them.
- A specialized rasterizer pipeline is compiled when its state first appears, and the frame waits for it. The original
  compiles it on another thread and uses the generic pipeline meanwhile.

## Recompiler (`new_dynarec`, rewritten in Zig; owner decision 2026-12-22)
From `mupen64plus-core` `daae68e2`, `src/device/r4300/new_dynarec`, into `cpu/x86_64/`.
1. x86-64 encoder: the `emit_*` functions of `x64/assem_x64.c`. Done (`cpu/x86_64/assem.zig`, state in
   `state.zig`): 157 functions, the same bytes as the original C (`-fwrapv`) in 2.9 million random cases. Not used by the
   core yet. `fake_pc` in `HotState` is a placeholder until stage 4.
2. `new_dynarec.c`: decode, register allocation and liveness passes. Started: pass 1 (decode) is done
   (`cpu/x86_64/decode.zig`), with the same arrays as the original C on 2.76 million random instructions. Not used
   by the core yet. Pass 2 (liveness, `liveness.zig`) is done too, with the same branch targets and unneeded-register
   masks as the original on 2.78 million instructions. Pass 3 (register allocation, with the 32-bit guess pass:
   `alloc.zig`, `regalloc.zig`) is done too, with the same register maps, dirty and 32-bit masks, constants and cycle
   counts as the original on 2.70 million instructions. Two places where the original reads before its arrays (a block
   entered at a delay slot) treat the missing instruction as absent. Passes 4 to 7 (unused host registers `cull.zig`,
   pre-allocation `prealloc.zig`, clean/dirty `clean.zig`, 32-bit registers `narrow.zig`) are done too, compared on the
   same blocks. The pass 4 lines of the original that index one past the eight host registers have no effect and are
   left out. The zig build of the core does not import these files yet.
   Stage 3 is done too: the write-back, load and address-generation helpers (`writeback.zig`) emit the same 5.3 MB of x86
   code as the original on random register states. The integer ALU, immediate, shift, move and multiply/divide
   instructions (`assemble.zig`) emit the same 36 MB of code as the original on allocated random blocks. Loads, stores,
   unaligned and float memory accesses (`memory.zig`), COP0 and SYSCALL (`system.zig`), COP1 and the float operations
   (`floating.zig`) and their slow-path stubs (`stubs.zig`) emit the same 126 MB, with 1.28 million stubs.
   Jumps, branches, delay slots, cycle counting and page-spanning branches (`branches.zig`) with the assembly and
   linker passes 8 and 9 (`block.zig`, `linker.zig`) emit whole blocks identical to the original: 154 MB in 357,000
   blocks.
   The block tables, hash table, block linking and invalidation (`blocks.zig`) and the whole recompile function with
   the dirty stubs and pass 10 (`recompiler.zig`) match the original on random runs of 83,000 operations (33,000 blocks
   recompiled, linked, invalidated, restored and expired): the same code and the same tables. Block copies and table
   entries use `malloc`, as in the original.
3. `new_dynarec.c` and `x64/assem_x64.c`: instruction assembly (`*_assemble`), stubs, block linking and invalidation.
4. `x64/linkage_x64.asm` (nasm syntax) as GNU assembly, the memory handlers, interrupts, and the switch from the interpreter.
Each stage up to 3 is checked by comparing the bytes produced with those of the original C on the same input.

Stage 4 is done (2026-12-24): `cpu/x86_64/linkage.s` and `runtime.zig`; the CPU state lives in the
recompiler's `HotState` and the interpreter was removed. Super Mario 64 and both Zeldas run; frame times below are
uncapped through the frontend, against RetroArch `parallel_n64` (ParaLLEl-RDP, cxd4, its Hacktarux recompiler):
Mario 11.2 ms against 9.1 ms, Ocarina of Time 7.6 ms against 6.3 ms. Donkey Kong 64 stalls as it did with the
interpreter. Unlike the original, a TLB page that maps outside RDRAM is not put in `memory_map` (the handlers read it).

- TODO: the frame time is still about 20% above the original.

## Internal resolution
The RDP draws twice: once at the console's size into RDRAM, which the game reads, and once at a whole factor into its own
buffers, which the screen reads (the upscaling of parallel-rdp, ported to Zig). The factor is the smallest one whose 240
lines reach `RESOLUTION`, up to 9x (2160); the frontend keeps one pixel of each point of the exact height asked for.

Seen with Super Mario 64 on an RTX 3050, 6 GB (2026-12-26): 1440 (6x) runs at full speed, 11 to 12 ms per frame; 2160 (9x)
draws correctly but runs a little under 60 frames per second (54 to 59 in the title screen), with about 2.6 GB of video
memory. 480, 720, 960, 1080, 1440 and 2160 were looked at in the title screen.

- TODO: full speed at 2160. Not done: only the feature was asked for. To close: find where the time goes at 9x.
- TODO: the first use of a shader variant stalls (also with the option off). Not done: not part of this feature. To close:
  build the pipelines ahead or cache them on disk.
