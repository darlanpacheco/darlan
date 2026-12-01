## Core
`src/cores/nintendo-switch`, based on Eden (a yuzu fork, GPL-3.0). It is built in steps; this document describes what
exists today.

## Source
```
repository    https://git.eden-emu.dev/eden-emu/eden
commit        1cd2ecd562c5679c3220129259b64d3f38b862cf
date          2026-11-24
```
Files used so far: `src/core/file_sys/` (the NCA, NSP and NSO formats) and `src/core/crypto/` for the key layout, and
`src/dynarmic/` as the reference for the A64 behaviour. To update, compare this commit with the new one.

## Layout of the user files
```
system/nintendo-switch/                       prod.keys, title.keys and the firmware
cache/nintendo-switch/                        what the core extracts once and keeps
```
The base game (`.nsp`) is enough to start a game. Updates and DLC are not supported yet: they need the BKTR
encryption layer, which is not written.

## Now
State on 2026-12-01 (details of the older notes below are kept as history)
```
Video          Enter the Gungeon shows its real frames in the frontend (loading icon, tip screen, Devolver logo), through
               render.zig (Vulkan: pipelines, textures with page write tracking, render targets, blend per target, the
               depth range fix z = (z + w) / 2 in the vertex shader, FLIP_V applied when the frame is presented) and
               dma.zig (the copy engine). Shaders still lack control flow, integer and half ops, other TEX forms
CPU            a64jit.zig, a64native.zig and x86emit.zig: an x86-64 block JIT with chained blocks, an indirect branch
               table, an inline TLB and native integer, branch, flag, load/store, scalar FP and common NEON code. The
               interpreter runs what is not translated. The verify mode (VERIFY, VERIFY_AT in the harness) compares
               every block with the interpreter. About 10 fps in the Gungeon intro, the CPU is the limit
Services       pctl:a/s/r, ssl, friend:u, set, irs, hwopus (accepts packets, returns silence), audren:u (answers
               RequestUpdate with the right section sizes, no sound), hid (hid.zig: one Pro Controller on Player 1
               from core_set_input, libretro bit order), a library applet that completes at once (controller support)
Not done       real audio output, the firmware zip (needs a frontend API change, ask first), memory that does not
               copy the whole NSP, multi threaded guest cores, the cleanup list below
```
Priority: video first, then compatibility. Nothing else until a game shows a frame. Not the cleanup, not the core shell,
not the other services.
```
Current part   4 (GPU and video). The Gungeon runs about 10 s of guest time without an abort, with 14 QueueBuffer calls
               in the first 5 s (black frames) and then loads for a long time: the main thread is running, not blocked
               (8 worker threads end, the audio mixer waits on its event, as it should)
Done in 4      the Maxwell 3D macro engine (gpu.zig: the MME instruction ram at methods 0x45 to 0x48, the macros at
               0xE00, the interpreter of Eden's macro.cpp without the HLE replacements and without the JIT). Per 5 s the
               Gungeon runs 484 macros, 14 clears and 28 draw.begin / draw.end pairs (draw.end is method 0x585, draw.begin
               0x586 with the topology, clear_surface 0x674; the register indices are the byte offsets of Eden's
               ASSERT_REG_POSITION divided by 4). The clear is executed (black, alpha 255); the draws are ignored
Shaders        shader.zig translates Maxwell code (the words after the 0x50 byte header, the scheduling word of every
               fourth slot skipped) to SPIR-V, straight line code with the guard predicate only: ALD, AST, IPA, MUFU,
               FADD, FMUL, FFMA, FMNMX, FSETP, FSET, MOV, MOV32I, TEXS (2D, 2D.LZ, 2D.LL, F32), KIL, EXIT. The opcode
               table is generated from Eden's maxwell.inc (16 bit mask and value, most specific first). Registers are
               u32 function variables, a constant buffer is a uvec4 array (set 0 vertex or 1 fragment, binding = the
               cbuf index, textures at binding 32 + slot), the generic attribute word w is location (w - 32) / 4 and
               component (w - 32) % 4, word 28 to 31 is the position (FragCoord in the fragment stage), the color
               output is R0 to R3 at EXIT. IPA of a generic attribute is multiplied by FragCoord.w (the shader later
               multiplies by its reciprocal). The 4 programs of the first Gungeon draws (2 vertex, 2 fragment, 23 to
               62 instructions each) translate with no unsupported instruction and pass spirv-val for Vulkan 1.1.
               The result is the SPIR-V words plus Info (input and output location masks, cbuf mask, the cbuf byte
               offsets of the texture handles). Not done: control flow (BRA with a target, SSY, PBK), integer and
               half precision instructions, the other TEXS and TEX forms, flat and no perspective inputs from the
               header, geometry, tessellation and compute
Next task      read the draw state from the registers (render targets, vertex arrays and attributes, index buffer,
               viewports, blending, the program region and the pipeline offsets 0x800 + 16 * stage), the constant
               buffers (the inline upload is method 0x8E4 and the bind is in bind_groups), the textures (TIC and TSC),
               then the Vulkan renderer (the build script needs "nintendo-switch" in vulkan_cores: ask before
               touching builders), then the core shell
Speed          the interpreter does about 35 million instructions per second (the console about 1.2 billion per core),
               so 5 s of guest time cost about 3 minutes: use setsid nohup for long runs. A one page cache in
               memory.zig gave 17 percent. Samples of the host stack (gdb under the program, interrupt after N seconds)
               show the time in the instruction fetch and the load and store: a faster interpreter needs decoded
               instruction blocks or a JIT (not wanted for now)
Fixed now      the stall of the Gungeon had three causes, all in this core. The counter CNTPCT_EL0 read as 0 (only
               CNTVCT_EL0 existed): the Unity audio loop computes its steps from it and never ran. The audout:u
               answers did not zero the output buffer of GetReleasedAudioOutBuffers: the guest function at c2405b8
               returns the first word of that buffer without reading the count, so a stale value on the stack made
               its release loop run forever while it held the audio mutex (Eden copies the whole output array, with
               zeros, back to the guest). Buffers are now released one by one, each after size / 4 samples at 48 kHz.
               Then the game asked for the launch parameter of kind 2 (the preselected user, a 0x88 byte IStorage:
               magic 0xC79497CA, is_account_selected 1, the user id), and for acc:u0 ListAllUsers, ListOpenUsers,
               GetLastOpenedUser, GetProfile and GetBaasAccountManagerForApplication, and for the save data
               (fsp-srv OpenSaveDataFileSystem and an IFileSystem with IFile): the save is an in memory file system
               (savefs.zig) with no persistence yet. The game also asks for csrng (command 0 fills the output buffer) and tries pctl:a, pctl:s and pctl:r, which it can do without. A game that asserts through SetTerminateResult 0x2a2 is
               UserlandAssert (module 162): look at the last IPC calls with the test program
Test program  not in the repository. It is in ~/.cache/switch-harness (boot.zig and a symlink core to the core
               folder); build it with zig build-exe -OReleaseSafe -lc boot.zig, run it with NSP, KEYS and BUDGET
               (instructions) and PEEK (hex address to dump 48 words). It prints the threads with their wait
               addresses and the frame chains. Rewrite it if the folder is gone
Reference     Eden 0.2.1 is installed as a Flatpak (dev.eden_emu.eden) with the user's keys, so a game can be run in it to
               get the real sequence of calls. Steps: close Eden, edit ~/.var/app/dev.eden_emu.eden/config/eden/qt-config.ini
               (log_filter default=false, log_filter="*:Debug", flush_line default=false, flush_line=true; Eden rewrites the
               file when it closes, so edit it with Eden closed and start it at once), then
               flatpak run --filesystem=<roms folder>:ro dev.eden_emu.eden -g <game.nsp>. The log is
               ~/.var/app/dev.eden_emu.eden/data/eden/log/eden_log.txt (a Debug level gives every service call with its
               arguments, the nvdrv ioctls, the VI and buffer queue calls). Stop it with flatpak kill dev.eden_emu.eden.
               Compare the order of the ioctls with the test program (first 1000 are kept): they are the same for Dead Cells
               up to the 109th, where Eden waits on the fence of the 2nd submit and this core tears the window down
Dead Cells    2nd round: with the Eden answers for the resolution (1920x1080 docked), the address space (big page 0x10000,
               start 0x4000000, split 1<<34, end 1<<37), the fence model (syncpoint min behind max, EventWait gives Timeout and
               the kernel event is signaled a little later), the 109 first ioctls are the same as Eden's and the window is
               still torn down after the 2nd submit. Ruled out: the GPU semaphore memory is never read by the game before the
               teardown, resolution, address space, Query values, SetMemoryAttribute. Eden runs the game with 2D blits
               (fermi_2d) and a Maxwell3D firmware call 4 (sets scratch 0xd00 to 1) in those command lists, this core ignores
               the 2D engine: the next thing to try is to execute the blit of the 2D engine and the copy of the DMA engine
Dead Cells    3rd round: the teardown is the game's own EGL code. The chain at the first unmap ioctl (index 109) goes
               through e9a41c4 and e9a5ae8, a function that returns EGL_BAD_SURFACE (0x300d) and ends in eglDestroySurface:
               the first eglSwapBuffers fails and the game recreates the surface, about 90 times. Eden at that point does
               EventWait(10) and goes on creating resources (nvmap and MapBufferEx) until the first QueueBuffer, about 0.37 s
               later. This core tears down right after the 5th submit (ioctl 108), before EventWait(10). Ruled out too:
               ReceiveMessage calls (none), the first value of the tick counter, the signaled state of the vsync and buffer
               events, the number of entries of the submit. Tools: the CPU keeps a ring of the last 8192 program counters
               (a64.ring, switch it on in the test program and off in nvdrv at ioctl chain_at), the kernel keeps 262144
               svcs, the test program prints the frame chain at an ioctl number. All of it is debug code to remove
Dead Cells    4th round, corrected: the main loop of the game (8941dec) calls the frame step (8454750) on every iteration,
               which calls 84501cc, which calls 8ded6e0. That function starts with a call that looks like a guard of a function
               local static (a call through a lazy PLT slot, then tbz w0,#0), and its body does eglMakeCurrent with no
               surface, eglDestroySurface (e9454f4), the create function 8ded3e0 and, at 8ded510, a call that looks like
               eglCreateWindowSurface (when it returns 0 the game logs an error and aborts: that is how every run ends, when
               the heap is gone). So the window is created and torn down again and again, the same once in Eden; Eden does it
               one time and then goes on creating GPU resources until the first QueueBuffer. Chasing the PLT slots by hand
               does not converge (each slot leads to another stub); do not repeat it. What is known for sure: the vi calls
               (Connect, Query, 3 SetPreallocatedBuffer, Dequeue, Request) are the same as Eden's, the ioctls are the same as
               Eden's up to the 108th, and this core tears down right after the 5th submit while Eden waits on its fence
Dead Cells    5th round: done and kept because the Eden code does it: the GPU is asynchronous (the command lists of a submit
               run after about 1 ms of guest time, the syncpoint min follows the max, EventWait gives Timeout until then and the
               kernel event is signaled when the fence is reached), the submit answer has flags set to 0, the counter
               cntvct_el0 is the system counter shared by all threads (ticks of 19.2 MHz) and not a count per core. None of
               them changed the result. New fact: between the 5th submit (ioctl 108) and the first unmap (ioctl 109) the main
               thread runs a loop of about 9100 iterations that calls svc 0x0b (SleepThread with -1, a yield) and reads the
               same memory each time (no value changes, nothing is written by other threads in that range, the object at
               0x200399a7f8 is written only once at init), so the loop ends by itself (a count or a time limit) and then the
               window is torn down. Nothing in the loop depends on a memory value that this core could set
Broforce      6th round (Unity 2017.4.7, NVN direct, no EGL): Eden runs it (2065 ioctls, 485 QueueBuffer in 30 s). This core
               makes the same first 89 ioctls and the same first 109 RomFS reads (offsets and sizes), then the game aborts:
               its own log shows "[Switch] Found 3 available cores", "Forcing GfxDevice: Nintendo Switch (NVN)", "GfxDevice:
               creating device client; threaded=1", "Initialize engine version: 2017.4.7f1", "UnloadTime", then "AbortObserver
               called" with empty strings, and the code falls on the trap word 0xe7ffdefe (a deliberate crash after the abort
               observers ran, not a missing instruction). The abort comes from Mono managed to native thunks (8b60160, 836cf7c)
               whose callees are lazy PLT stubs, so the native function that decides cannot be named. The next RomFS read of
               Eden after the 109th is offset 0x160f66f0 size 0x4d0c. The data read is self consistent (AES CTR checked with
               reads cut in pieces of 100 bytes). Debug tools added (all to remove): bp_pc breakpoint with registers in
               a64.zig, read histogram and write watch in kernel.zig, cntvct fix, storage log in services.zig
Other games   3 billion instructions each, after the changes of this session. Broforce and Cuphead (Unity): open the display and
               the swapchain, then end like the Gungeon, in the audio loop (the last service is audout:u command 8);
               Cuphead's main thread is running, not blocked. Exit the Gungeon: stops at fsp-srv after the
               swapchain is not even created (result 6, thread 2 in sync_wait). Cult of the Lamb and Hades II: fatal
               very early (result 2) with no service call, so the cause is in the kernel (a svc or a memory fault),
               not in a service. Dead Cells: the window teardown loop
Cult of the Lamb  now past sm: (it uses TIPC, command type 16 and above: no SFCI and SFCO headers, no 16 byte
               alignment, the command id is the type minus 16, the answer starts with the result), ectx:aw,
               MapPhysicalMemory (svc 0x2c maps only the free pages of the range and skips the others, like Eden) and
               SetCpuBoostMode. It reads its RomFS and then every thread is blocked (deadlock): the main thread
               waits on a condition variable (chain f987af8, 83d5680, 8073510, 8054c18), thread 4 (the last one
               created, entry f993fc0) waits on another one (83d579c, 80d1e7c, 8057690), thread 3 waits for work
               and thread 2 waits for the GPU error event (applet command 130, never signaled, correct). The whole
               run makes no SignalProcessWideKey call (svc 0x1d), so some thread that should run and signal is
               missing or never got its turn. Next: find who should signal the condition variable at 0x1105040980
               (the code at 8054c18 and 8057c18). Seen since: 83d5680 and 83d579c are thin wrappers of an
               event wait, thread 4 waits with a timeout of 49 days (an idle thread), thread 2 is the only one
               that waits on kernel events and only on the GPU error event, so the event the main thread waits
               for probably comes from a kernel event that nobody waits on or that never fires: check the applet
               messages (Eden starts with FocusStateChanged only) and the other events of the services.
               GetCurrentProcessorNumber (svc 0x10) now returns the ideal core of the thread
Kernel fixes of this session, keep them: a timeout of a condition variable wait does not take the mutex again (the
               guest does it); the monitor of load and store exclusive is cleared at every thread switch; time is
               computed without overflow and a wait that ends later than 10 minutes of guest time is a deadlock;
               svc 0x2c, 0x2d, 0x13, 0x14, 0x32, 0x33 exist
Audio done    audout:u now follows Eden: the device is named DeviceOut, the state is Stopped at open, the queue holds 32
               buffers and fails with 0x1099 after that, GetReleased returns the tags one by one, played sample
               count follows the guest time. None of it changed the stall, so the cause is not the audio output
Dead Cells     second priority, after the Gungeon shows a frame (the window teardown loop, see Missing)
```

## Games
State on 2026-12-01, tested with the harness (JIT, one frame per run call, 5 to 10 billion instructions) and, where
noted, in the frontend with MangoHud. Speed is about 8 to 10 fps, the CPU is the limit
```
Game                   State
Enter the Gungeon      Loading icon, tip screen and Devolver logo drawn correctly in the frontend. No sound
Shovel Knight          Yacht Club logo and the colored title menu. Input is wired, play was not tested
Broforce               The autosave warning screen with its text. The spinner icon in the middle samples the wrong
                       texture (garbled glyphs); the ring is right, so ASTC is fine. Not past that screen
Exit the Gungeon       Runs and presents frames but every draw goes to a null 4K target (address 0), no color yet
Katana ZERO            Runs without a service error but stays loading textures ("Texture #3"), no frame
Dead Cells             Runs, never presents (the blocker listed in Missing)
Hollow Knight          Harness: runs, 2252 frames and 20000 draws, images not looked at. Frontend: loads the 3.8 GB
                       file, frees it and exits without a message, the window never opens. Cause not found
Cuphead                Harness: 41 frames, 139 draws, 91 textures rejected. Images not looked at
Cult of the Lamb       Deadlock at boot: every thread waits on a condition variable, one waits on the GPU error
                       event of am (IApplicationFunctions 130). Cause not found
Hades                  Ends by itself at 2 million ticks (SetTerminateResult), cause not found
Mina the Hollower      Ends by itself at 0.5 million ticks, cause not found
Kingdom Two Crowns     Stops on an unimplemented IPC call
Not tried              Hades II, Hollow Knight Silksong, One Piece III and IV (13 and 14 GB, the whole NSP is copied
                       into memory), Sally Face
```
Fixed while testing, useful for the next game: the services pctl, ssl, friend, set, irs, hwopus and audren were
missing and every game aborted on them; the Eden default color masks and blend; the rule that a draw is indexed only
if the index count was written since the last draw; the depth range; FLIP_V at present; the copy engine; ASTC; the
kernel clock now moves to the next audio, audren and vsync event when every thread is blocked (without it the
frontend, which runs one frame per call, reported a deadlock that the harness never saw).

## Performance
The limit is the CPU. A frame of the Gungeon runs about 20 million guest instructions and the JIT does about 200 million
per second, so about 10 fps. 30 fps needs about 3 times that and 60 fps about 6 times. Measured on 2026-12-01 (the
numbers are the harness and MangoHud, not estimates): the same 30 billion instructions took 3 min 30 s with the
interpreter and 1 min 18 s with the JIT; the renderer was 46 s of draw time and fell to 8 s after the texture cache
started to track guest writes (textures were 35 s, now 0.1 s); waiting for the GPU is about 9 s of 78 s
```
Step  What                                                              Expected gain   Cost
5     Native NEON, FMADD and atomics, so less falls to the interpreter    1.1 to 1.2x     low
1     Guest registers in host registers inside a block, no dead flags     1.5 to 2x       high
2     Fastmem: the guest address space mapped into the host with mmap,    1.3 to 1.5x     medium
      a SIGSEGV handler for faults, instead of the inline TLB
4     One command buffer for several draws, a uniform buffer cache,       1.1 to 1.2x     medium
      a GPU thread (Eden's scheduler)
3     Guest cores on several host threads (memory and kernel must be      1.5 to 2x       very high
      safe for it), last
```
Together about 3.5 to 8 times, which puts the light 2D games (Shovel Knight) between 30 and 60 fps. The heavy 3D games
need many more instructions per frame and stay out of reach. The profile tools live in the harness (PROFILE prints the
instructions that still fall to the interpreter, VERIFY and VERIFY_AT compare every block with the interpreter)

## Scope
What is wanted for now, and only this: a base game that opens, runs and shows video. Compatibility and video. Nothing
else.
```
Wanted          open a game, the kernel and the services the game asks for, the GPU and the video output
Not wanted      audio (step 5 stays not started; audout:u only accepts and releases buffers), input (hid is
                zeroed), updates and DLC (only base games are used, so the BKTR layer is not needed), a JIT,
                save states, cheats, network, any extra
```
`INFRASTRUCTURE.md` (section Cores) applies: one file type per core, only the frontend's options, no patches for
specific games, no extras, no logging. Read it before writing.

Rules for the code of this core: it lives in `src/cores/nintendo-switch` (CPU in `cpu/x86_64`), only `.zig` files, no
comments, no compound assignment, no `while`, `catch`, `orelse` or `comptime`, little code and one path. Ask before
touching the frontend. Commit only when asked.

## Parts
```
1  Open a game          pfs, crypto, keys, nca, lz4, nso                                   done
2  ARM64 CPU            cpu.zig, cpu/x86_64/a64*.zig                                       done
3  Kernel, services     npdm, memory, kernel, ipc, services, nvdrv, vi                     runs up to the video services
4  GPU and video        gpu, blocklinear, the Maxwell 3D engine, shaders, the renderer     started (command processor only)
5  Audio                                                                                   not wanted for now
6  Core shell           core.zig and the entry in build_desktop.zig                        not started
```

## How it was tested
There is no emulator to compare against, so the checks were: hashes of the NCA and NSO, native code for the CPU, and
running real games. The test program is a small Zig executable outside the repository (it is not part of the core), so
write it again when needed. It opens an `.nsp` with `prod.keys`, boots the kernel, runs a budget of instructions and
prints: the service calls and their results, the unknown services, the NVDRV ioctls, the GPU methods, the buffer queue,
the threads and the frame chain at the end. Useful tools it had: a dump of memory as words, a ring of the last program
counters, a watch on one address to find who writes it, and the disassembly through `llvm-mc`.
Games in `library/roms/nintendo-switch`: Dead Cells, Enter the Gungeon, Broforce, Cuphead, Cult of the Lamb, Hades II.
Dead Cells and Enter the Gungeon were the ones used; the first one needs the EGL path, the second one the NVN path.

## Steps
```
1  Open a game: PFS0, AES, NCA, ExeFS, NSO and LZ4                       done, checked with hashes
2  ARM64 CPU: integer, load and store, branches, FP, NEON                            done, checked against native code
3  Kernel and services                                                                 running, see Step 3
4  GPU, shader recompiler                                                              not started
5  Audio                                                                               not wanted for now
```

## Step 1
- `pfs.zig` reads PFS0 (`.nsp`).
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

## Step 3
Files: `npdm.zig`, `memory.zig`, `kernel.zig` (SVCs, threads, handles, mutexes, condition variables), `ipc.zig` (CMIF
requests, responses, domains), `services.zig` (`sm:`, `lm`, `apm`, `appletOE` and its interfaces, `acc:u0`, `fsp-srv` with
the RomFS as a storage, `nvdrv`, `vi:*`), `nvdrv.zig` (nvmap, nvhost-ctrl, nvhost-ctrl-gpu, nvhost-as-gpu with the GPU
address space, nvhost-gpu with the GPFIFO submit), `vi.zig` (display, layer, buffer queue), `gpu.zig` (pushbuffer parser,
puller methods, semaphores, syncpoints, 3D clear), `blocklinear.zig` (GOB addressing).
Checked by running Dead Cells: it goes through rtld, libnx, the applet handshake, reads its RomFS, opens the display,
queries and sets up the GPU, submits command lists (about 200, 21 thousand methods) and creates the swapchain.
Open: the game recreates the swapchain in a loop (Connect, Query, Disconnect, 3 SetPreallocatedBuffer, Dequeue,
RequestBuffer, then SetPreallocatedBuffer with null buffers, Disconnect, CloseLayer, OpenLayer) about 90 times, leaking
12 MB of heap each time, and aborts when the heap runs out (0x8ded510) before the first QueueBuffer, so no frame is shown
yet. Why the game tears the window down after RequestBuffer is not known. Tried without effect: the Query values,
SetMemoryAttribute, the unsignaled resolution change event. Enter the Gungeon gets further than Dead Cells: with `time:u`, `nifm:u`, `bsd:u`, `hid`, `audout:u`, shared memory
(svc 0x13 and 0x14), SetThreadActivity and GetThreadContext3 it creates the swapchain without the teardown loop, then
waits on a condition variable that nothing signals (the audio threads run the mixer). The scheduler is round robin
without priorities because the console has several cores. Still missing: `pctl`, `ssl`, `audren`, the Maxwell macro
engine (MME), the draw path.

## Missing
Delete each line when it is done. When this section is empty, delete the section, and set the steps table to done.
```
Cleanup        delete what was done wrong and the excess before the core is done (INFRASTRUCTURE.md, Cores): the
                HFS0 parser in pfs.zig, which should not exist; every debugging aid left in the code, that is the traces, rings and
                logs (kernel.trace, kernel.debug_text, services.log, services.seen, services.lm_text,
                services.last_request, services.unknown_names, nvdrv.dbg, nvdrv.ioctl_log, nvdrv.unknown,
                vi.code_log, vi.first_buffer, vi.first_input, vi.null_chain, gpu.trace, gpu.hist, gpu.draw_log, gpu.macros_run, gpu.bad_reads and
                bad_writes); the unused helpers and paths; anything the original has that no game needs
Core shell      core.zig (load the game, run the kernel each frame, give video, take input) and the entry in
                build_desktop.zig. Ask before touching the frontend. Read keys and firmware from
                system/nintendo-switch/ and extract once into cache/nintendo-switch/ (the firmware is only
                needed for the shared fonts, the time zone data and the system version, none asked so far)
Blocker         Dead Cells: the game closes and opens the layer again about 90 times before the first
                QueueBuffer, leaks 12 MB each time and aborts when the heap is gone. Cause not found; it is in
                the game's own EGL and NVN code (frame chain in Step 3)
Services        pctl, ssl, audren:u (audout:u only accepts and releases buffers), save data that persists (the frontend FILE sections) and IDirectory, set:sys, the real hid input
                (the shared memory is zeroed), bsd sockets (every socket fails), nifm network state
Kernel          one core only: threads share it round robin without priorities; no real time pacing, so a
                game that sleeps to wait for the vsync runs as fast as the host
GPU front end   the draw calls (DrawArrays,
                DrawElements, instanced, indirect), the 2D engine, the compute engine, the DMA copy engine,
                the inline to memory engine; the semaphore Acquire and Trap operations; fences that really wait
GPU state       render targets, depth, viewports and scissors, blending, rasterizer state, vertex and index
                buffers, textures and samplers (block linear and pitch), uniform buffers, constant buffers
Shaders         the Maxwell shader decoder, the recompiler to SPIR-V (vertex, fragment, geometry, tessellation,
                compute) and the pipeline cache
Video output    a Vulkan renderer, or a software one; the swapchain composition at the end of QueueBuffer
                (today only the block linear to RGBA copy exists, never run on a real frame); the vsync event
                at 60 Hz; docked and handheld resolutions
Tests           a game that reaches the first frame to compare against; no reference output exists yet
```

## Decisions
- The cycle counter reads as one tick per instruction until the kernel provides a real clock.
- Memory is reached through a bus of functions that the kernel step will provide. A bad address is the bus's problem.
