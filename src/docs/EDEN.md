## Core
`src/cores/nintendo-switch`, based on Eden (a yuzu fork, GPL-3.0). It is built in steps; this document describes what
exists today.

## Source
```
repository    https://git.eden-emu.dev/eden-emu/eden
commit        1cd2ecd562c5679c3220129259b64d3f38b862cf
date          2026-11-24
```
Files used so far: `src/core/file_sys/` (the NCA, NSP, XCI and NSO formats) and `src/core/crypto/` for the key layout, and
`src/dynarmic/` as the reference for the A64 behaviour. To update, compare this commit with the new one.

## Layout of the user files
```
~/.config/frontend/system/nintendo-switch/    prod.keys, title.keys and the firmware
~/.cache/frontend/nintendo-switch/            what the core extracts once and keeps
```
The base game (`.nsp`) is enough to start a game. Updates and DLC are not supported yet: they need the BKTR
encryption layer, which is not written.

## Steps
```
1  Open a game: PFS0 and HFS0, AES, NCA, ExeFS, NSO and LZ4                       done, checked with hashes
2  ARM64 CPU: integer, load and store, branches, FP, NEON                            done, checked against native code
3  Kernel and services                                                                 not started
4  GPU, shader recompiler                                                              not started
5  Audio                                                                               not started
```

## Step 1
- `pfs.zig` reads PFS0 and HFS0 (`.nsp` and `.xci`).
- `crypto.zig` has AES-ECB, AES-CTR and AES-XTS with the Switch tweak, and SHA-256 (the AES block and the hash come
  from the Zig standard library).
- `keys.zig` reads `prod.keys`. The derived keys are already in the file (`header_key`, `key_area_key_application_NN`,
  `titlekek_NN`).
- `nca.zig` decrypts the header (AES-XTS), finds the sections, derives the section key (key area or the title key of
  the ticket) and decrypts with AES-CTR. It checks the master hash of the ExeFS.
- `lz4.zig` and `nso.zig` decompress the segments of an NSO and check the SHA-256 of each one.

Checked with Dead Cells, Broforce, Cult of the Lamb and Cuphead: every NSO of the ExeFS decompresses with the right
hashes.

## Step 2
The A64 interpreter lives in `cpu/x86_64` (`a64.zig`, `a64fp.zig`, `a64simd.zig`, `a64core.zig`). It has the base
instruction set (including the LSE atomics, exclusives and CRC32), scalar floating point and the NEON instructions that
compilers emit: integer and floating point vector arithmetic, shifts, widening and narrowing, permutes, table lookup,
lane copies, immediates, reductions, by element forms and the load and store of structures. Not done: AES, SHA and
PMULL, half precision vector arithmetic, and the floating point rounding modes of FPCR (the default, nearest, is used).

Checked with 82 test functions in C, compiled for ARM64 at -O0 to -O3 (with the auto vectorizer) and run in the
interpreter, against the same functions compiled for x86 and run natively: 12 thousand runs per optimization level,
no difference. Floating point NaN results follow the ARM rules (default NaN, propagation of the first NaN).

## Decisions
- The cycle counter reads as one tick per instruction until the kernel provides a real clock.
- Memory is reached through a bus of functions that the kernel step will provide. A bad address is the bus's problem.
