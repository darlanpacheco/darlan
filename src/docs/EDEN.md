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
               table, fastmem (the guest memory mapped in the host) and native integer, branch, flag, load/store, scalar FP and common NEON code. The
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
State on 2026-12-01 (23 games in library/roms/nintendo-switch), tested with the harness (JIT=1, DRAWCHECK=1, one frame per run call). "Video" means a picture of the game is drawn. Every cause below was found by looking at the last IPC calls (IPCTAIL), the MISSING shader words (DRAWCHECK) and the draw log, not by guessing
```
Game                   State
Shovel Knight          Video: menu. Broforce spinner texture still wrong
Broforce               Video: Unity logo, then the autosave warning with the spinner icon drawn as garbled glyphs, then (20 billion
                       instructions, 13782 vsyncs, 57874 draws, 0 unsupported, 0 bad formats, 0 missing shader words) a black screen with a
                       tiny icon in a corner: it never reaches the game. The user also says that much of what should be drawn does not
                       show. The Devolver logo that the real game shows first does not appear in our run at all (the first screen is the Unity logo): it may be a video (no nvdec or vic device here). Checked: the BC3 texture of the Unity logo is deswizzled right (decoded by hand), the vertex formats used are float and unorm 4x8 only, so the garbled icon is not a format error: its quad shows the WHOLE font atlas (R8 512x512), so its UVs are scaled wrong. The renderer reports nothing wrong, so look at: which texture the icon draw binds (a font atlas, 512x512
                       format 0x1d R8, shows in its draws), the handle to TIC/TSC lookup, and textures only level 0, 2D only
Cuphead                Video: logos and the title screen. Fixed by TEXS F16, F2F and the half ops
Enter the Gungeon      Video: logos
Kingdom Two Crowns     Video, stays on the loading screen (a bar). ISETP added (0 unsupported shader instructions now), cause of the stall not found
Sally Face             Video: logo. Fixed by the MapBufferEx Remap
Exit the Gungeon       Draws to a 4K target, then to 1080p targets that sample a render target as a texture (the
                       texture comes from guest memory, which is empty): black picture. Needs render to texture
Mina the Hollower      Runs 120 million ticks (6 billion instructions), 0 vi transactions, no error. Fixed: GetInfo 28 and AM event 210.
                       Not a time poll (PROFILE: 4 million dc zva, the memory zeroing, via the interpreter). Probably a long load
Katana ZERO            0 draws at 3 billion instructions: the main thread computes without any svc, only the audio thread calls
                       (sleep 1 ms and audout 7 and 8). At 30 billion instructions still 0 draws and 8 vi transactions. PROFILE: 163 million reads of the timer
                       (mrs CNTPCT_EL0, counter >> 6) from the main thread: it polls time in a loop. What it waits for is not known
Super Mario Galaxy 1,2 acc 130 and IDirectory fixed. Now result=5 (undefined instruction) at 11 million ticks, 0 frames: thread 2
                       executes the word 0xe7ffdefe at 0x84d2730 (data, a jump to a wrong address). Run WITHOUT JIT to see the real
                       pc (with the JIT the pc printed is stale). Cause of the wrong jump not found: look at the IPC and svc results before it
Hades II               aoc 50 written. Now asks for the service ldr:ro (the loader of NRO modules): unknown service, the game ends with 1
South Park             Video: 570 draws, 69 frames at 3 billion instructions. Fixed: bsd calls on a file descriptor answer EBADF, IFileSystem OpenDirectory (cmd 9, empty IDirectory). 15 unsupported shader instructions left
Hades                  SetTerminateResult 0x2a2 (userland assert, module 162) at 2 million ticks. Last IPC before it: nifm request polls, then
                       hid 109, 100, 120, 102 and 106 five times (all answer 0), then am 22. The nifm request now follows Eden's
                       state machine (Submit, then GetResult answers 0xDE6E once, then state 3): it did not change the end. The assert
                       is not from a failing IPC; the six GetEntryType of the save fs answering 0x202 are normal (no save yet)
Hollow Knight II       The program NCA romfs is SPARSE (see below). Not supported
Dead Cells             Closes and opens the layer about 90 times, then aborts (the game's EGL and NVN code)
Cult of the Lamb       Deadlock at 6.7 million ticks (result=4). 4 threads only: one waits on the GPU error event of am (cmd 130, it is
                       meant to wait forever), the main thread and two more wait on condition variables (svc 0x1c) with no
                       timeout, and only ONE CreateThread was made. Last IPC: bsd 0 and 1, storage 4 and 0. Who must signal is not known
South Park II          Video: the splash art stays. The red and green gradient the user saw was a fragment shader cut at a BRA: the
                       translator stopped there and the registers still held the interpolated coordinates. Fixed with forward branches
                       (below). In the harness the splash art stays and fills only the top left 1280x720 of the 1920x1080 target. In the FRONTEND
                       with the branches on, the picture handed to the window is all black (read_front gives 0 non black pixels, 660 draws and
                       339 presents, same as the harness); with the branches off it is the old gradient. Not explained: the harness and the
                       frontend run the same draws. The user chose to keep the branches on (maybe a black screen is part of the game).
                       (FIXED, see ISelfController 9 below.) The game STOPPED PRESENTING after about 340 frames (ticks 102 million) and the romfs reads stop too (storage reads: 226 at
                       6 billion instructions, 245 at 20, 247 at 40), while ticks go on to 700 million: the frontend then loops idle at the
                       monitor rate (75 fps). Threads at 6 billion: main runnable, about 20 workers in cv waits, 1 to 2 timed waits. What it waits
                       for is not known (it is not a time poll: PROFILE shows no timer reads)
South Park II (2)      After the event fix the game plays 5603 frames and 5943 draws, then ends with result=6 (memory fault) at 364 million
                       ticks: a READ at 0x10985a8a88, inside the source of a MapMemory (src=0x10985a1000 size 0x80000, dst=0x30093ff000), which
                       is inaccessible after the call (state 7, perm 0), same as the Eden (KernelRead|NotMapped). pc=0xdabf2e0 (a memory
                       function), lr=0x9c0b094, sp=0x3069501d30. No UnmapMemory for that range was made. The last IPC calls are nifm
                       GetRequestState/GetResult polls (the dialog the user did not see may be the network check). Who reads the old
                       address is not known. The reader is a memcpy (ldp and stp): x1 (the source) = 0x10985a8a90, x8 (the destination) =
                       0x10985959d0, caller lr 0x9c0b094. Tried: leave the MapMemory source readable and writable (Eden makes it
                       inaccessible): the read then returns zeros and the game ends 1 instruction later with a null read (addr 0xd8) at the
                       same tick, so the object the game expects at the old address was never written there. Undone. The thread that faults is
                       thread 22, a worker of the game's job queue (it waits on the condition variable at 0xc94995c), not the owner of the
                       stack: it copies from an object that lives in a heap block the game later made a thread stack with MapMemory
                       (two such stacks, both made by the main thread). Guess: an ordering race, the worker should read the object
                       before the main thread maps the block (4 cores on the Switch, one here, 20000 instruction quanta, FIFO).
                       Tried: schedule by priority (lowest number first, a thread that wakes with a higher priority preempts the current
                       one), as the Eden: the fault goes away but Shovel Knight does less (433 frames instead of 570 at 2.5 billion
                       instructions) and South Park II draws only 497 times. Undone. Next: find what the worker should have received
                       (the job pointer comes from the queue it waits on) or make the main thread slower to reach the MapMemory
(Eden compare, 2026-12-02: the Eden 0.2.1 flatpak with log_filter *:Debug runs South Park II past the splash; it calls bsd
                       RegisterClient and StartMonitoring at 7.6 s, reads the romfs, OpenDirectory /sptfbw/images/ at 8.9 s, nifm CreateRequest,
                       GetSystemEventReadableHandles, Submit, GetRequestState, GetResult at 16.9 s, aoc CountAddOnContent, and at 35 s the
                       game takes controller input. Its threads pass stack_bottom heap addresses (0x10DF297FE0...) to CreateThread. The
                       config was restored after. The interpreter only run of our core (no JIT) to 30 billion instructions ends the same way: result=6 at 364 million ticks, 5604 frames, 5943 draws, a read
                       at 0x1098520008. So it is NOT a JIT bug: it is deterministic and comes from the kernel, the services or the memory)
Hollow Knight          Video: 936 frames, 8424 draws, no error (picture not looked at yet)
Zelda XIX              Runs 63 million ticks (4 billion instructions), 7 vi transactions, 0 draws, no error. Same shape as Katana ZERO
                       (the main thread computes, nothing drawn yet); not looked at further
Zelda XVIII            result=6 (memory fault) at 2 million ticks, confirmed with the mmap harness, not investigated
One Piece III          SetTerminateResult 0x4e269 at 10 million ticks, 7 vi transactions, 0 draws (run with the mmap harness, same as before)
One Piece IV           Runs 63 million ticks, 1 frame, 1 draw, 23 unsupported shader instructions (the first game with that many left),
                       no error. Last IPC: nvdrv
```
Causes found and fixed (all uncommitted unless the git log says otherwise)
```
Domain clones       CloneCurrentObject copied the domain table, so objects made later by the original session did not
                    exist in the clone (Kingdom Two Crowns: IPC to object 2 of fsp-srv gave 0xF601). The table is now
                    shared: kernel.Session.table, services.table_of (a table is free when no used session points to it)
Half precision      HADD2, HMUL2, HFMA2, HSETP2 (all forms) in shader.zig, done in f32 with UnpackHalf2x16 and
                    PackHalf2x16 as the Eden does. Their absence gave white boxes (Kingdom Two Crowns, Katana ZERO)
TEXS F16            TEXS with bit 59 clear returns the samples as packed halves in the registers (Eden Store16). The
                    translator refused it and the whole Cuphead scene was black. F2F (reg, cbuf, imm) added too
MapBufferEx Remap   flags 0x100 with handle 0: remap part of an existing mapping at params.offset (Eden). Refusing it
                    left the game with GPU address 0 for its render target (Sally Face, Exit the Gungeon: every draw
                    skipped with rt addr=0:0)
bsd, aoc, acc      bsd 8 to 22 answer ret -1 errno 9 (every socket fails); aoc 50 CheckAddOnContentMountStatus; acc 130 and 136 zero the
                    output buffers and return the user hash 1; IFileSystem 9 OpenDirectory gives an empty IDirectory
                    (services.SAVE_DIRECTORY, 0 entries: the save file system has no listing yet)
ISelfController 9   GetLibraryAppletLaunchableEvent must give the event ALREADY SIGNALED (Eden signals library_applet_launchable_event when it
                    hands it out). It was unsignaled: thread 18 of South Park II held a mutex while it waited on it, the main thread waited
                    on that mutex, and the game stopped after the splash (340 frames, then idle at 75 fps in the frontend). Found by
                    reading the mutex word of the main thread (owner handle = low 30 bits, 0x17802d is thread 18) and the wait of
                    its owner. Now 4546 frames and 4866 draws at 20 billion instructions
CancelSynchronization  svc 0x19 (Sally Face). Cancels the wait of a thread, or the next wait if it is not waiting
ISelfController 44  CreateManagedDisplaySeparableLayer returns two layer ids (Sally Face)
GetInfo 28          AliasRegionExtraSize, value 0 (Mina, Silksong)
IApplicationFunctions 140, 150, 160, 210  are event handles like 130 (Mina)
file mapping        the frontend maps the .nsp with mmap (file.zig map and unmap, native.zig keeps it until stop) and
                    core.zig does not copy it: before there were two copies of the game in RAM
```
Forward branches    BRA (target = pc + 8 + the signed 24 bit offset at bit 20, in bytes) is done with an execution mask: shader.zig keeps
                    a bool variable `active`, every instruction runs under it, a BRA clears it for the lanes that take the
                    branch and stores them in a `skip` variable, and the label at the target ORs `skip` back. Up to 8
                    open labels, forward only. Backward branches (loops) and branches with a flow test other than T are
                    still unsupported and end the shader as before
Causes found, not fixed
```
Sparse NCA          Hollow Knight II: the RomFS header read from the storage has offsets of 6.7 GB in a 2.3 GB section.
                    The NCA fs header has a sparse_info (bucket tree, physical_offset, generation). Eden:
                    core/file_sys/fssystem/fssystem_sparse_storage.cpp and the sparse part of
                    fssystem_nca_file_system_driver.cpp. Check with: services.set_romfs prints enc, hash and start
Render to texture   Exit the Gungeon (see the table). render.zig reads textures from guest memory and only has a partial
                    mapping of render targets (rt_reuse)
ISETP (reg, cbuf, imm, without the X carry form) was added from Eden's integer_set_predicate.cpp. IADD, LOP, SHL and the other
                    integer ops are still missing; F2F only does F16 and F32
```
How to find a cause fast (the commands are env variables of the harness in ~/.cache/switch-harness/boot.zig)
```
result=N            of the harness: 0 running, 1 exited, 2 fatal (SetTerminateResult or Break), 3 unimplemented svc or IPC,
                    4 deadlock, 5 undefined instruction (UNDEF line: thread, pc, word), 6 memory fault
IPCTAIL=1           prints the last 256 IPC calls (service id, type, command, result): a result 0xF601 is a command
                    this core does not implement; a game that calls SetTerminateResult (am cmd 22) with that value is
                    reporting it, look at the ipcerr lines
DRAWCHECK=1 DRAWSTART=N   per draw: target, vertex and fragment shader, unsupported counts, MISSING shader words
                    (match the top 16 bits with maxwell.inc to get the Eden name) and FINALTGT (pixels with color)
PEEK=addr           dumps guest words; disassemble the guest code with llvm-mc --disassemble -triple=aarch64
slurp               the harness maps the .nsp with mmap (a 14 GB game read with fread made the whole machine swap and every test 70 times slower)
survey scripts      survey.sh and survey2.sh run all games, 3 or 4 at once (use a long timeout: a game takes 3 to 8 min)
```
Not committed yet when this was written (git status): the mmap in src/frontend, core.zig, kernel.zig, services.zig,
shader.zig, nvdrv.zig. Commit after a test run of Shovel Knight, Cuphead and Sally Face

## Performance
How it is measured: the harness (boot.zig in ~/.cache/switch-harness, JIT=1, CHUNK=20480000 so one chunk is one frontend
frame) and MangoHud on the frontend. Always measure the slow phase of a game (the Gungeon after about 19 billion
instructions, when it loads 3D data), not only the first seconds: the first profile of the intro said that NEON did not
matter and the profile of the loading phase said that 146 million instructions fell to the interpreter and cost 35% of
the time. The sampler used for this (a SIGPROF timer that maps the instruction pointer to the guest instruction, and a
count of how each block ends) is in the harness folder (a64jit.zig.sampler2); it is not in the repository.
```
Step  What                                                              State and measurement
2     Fastmem: guest address space mapped with mmap, SIGSEGV for faults   done, about 1.2x
4     One command buffer for several draws, flushed at present/read/512   done, Shovel Knight 22.4 s to 12.2 s
      draws; two command buffers in flight (async submit)                 then 9.7 s to 7.2 s
5     Native NEON                                                         done, fallbacks 146 to 21 million, 38.5 s to 33.3 s
      Block exits (budget in R14, no counter, no pc store when linked)    done, about 13% together
      Indirect branch table refilled at every lookup, 16384 entries       done, find 13% of the time to 2%
1     Guest registers in host registers                                   not done, see below
3     Guest cores on several host threads                                 not done, very high cost
```
Measured last (Gungeon, 23 billion instructions, harness): 38.5 s at the start of the work, 21.5 s now. Per frame in the
frontend the loading phase went from 55 to 70 ms to 29 to 47 ms; MangoHud averages 11.5 fps and 12 to 14 fps, so the
average of the window barely moves because the game loading dominates it.

Why step 1 was not done as planned: the sampler counted 4.8 guest instructions per block on average (23.0 billion
instructions in 4.8 billion blocks) and 1.76 guest register accesses per instruction. The five most used registers
(x8, x9, x0, x20, x10) are 35% of the accesses, so pinning them saves about 7%. A block ends in a conditional branch 72%
of the time (b.cond 37%, cbz and tbz 35%), in ret 9%, b 7%, bl 7%, so following direct branches inside a block only
removes 14% of the exits. What is left to gain is in following the not taken path of conditional branches with side
exits, or in several host threads.

Fastmem (as in Eden's host_memory.cpp and dynarmic): memory.zig keeps the pages in a memfd (backing, 64 GB sparse) and a
512 GB PROT_NONE arena in the host address space. map_new, map_alias, unmap, protect and the write watch of the renderer
remap or mprotect the arena (runs of equal protection in one call), so the guest address is the arena base (R12) plus the
address. A page with a write watch is read only in the arena. The JIT code does a 39 bit range check and the access. A
fault (a SIGSEGV handler in a64jit.zig) finds the memory instruction by the fault table (native.fault_table, one entry
per memory instruction, sorted, cleared at flush) and sets RIP to its stub, which runs the instruction in the interpreter;
the interpreter uses the entry table and the backing mapping, so it fires the watch hook and unprotects the page.

Batched and asynchronous draws (the idea of Eden's Scheduler without the worker thread): vk.begin starts a command buffer
and every draw, clear and texture upload is recorded in it with a memory barrier between operations; render.flush submits
without waiting when a frame is presented, a frame is read, 512 draws were recorded or half of the ring part is used.
There are two command buffers, fences, ring parts (128 MB each) and descriptor pools; vk.begin waits only for the fence
of the slot it reuses. The present blits into one of three images and the frontend gets the previous frame (core_get_vulkan_frame
waits for its fence), so the CPU does not wait for the GPU; the harness read_front reads the latest. The constant
buffers take the size the guest bound (not 64 KB). Frames are byte identical to the old output.

JIT details: the instruction budget lives in R14 (saved in the thunk, written to state.budget at exit); core.counter is not
written by the blocks, run() sets it to the value before plus what the budget consumed, and the instructions that read it
(system instructions) get it from state.total - R14 + the instructions done (native.sync_counter). A block exit is
sub R14, jle, jmp (chained), and only the slow path stores the pc and the link site. The vector code is in a64vector.zig:
NEON three same (integer max, min, mul, mla, compare, pairwise, FP max, min, compare, fused multiply add with the host
FMA, the JIT is off without FMA), two register misc (abs, neg, not, sqrt, rev64, xtn, scvtf, fcvtzs, compare with zero),
extract, permute (zip, uzp, trn), modified immediate, shift by immediate, by element fmul fmla fmls, and ld1, st1 and
ld1r. Known differences from the interpreter, accepted for speed: a NaN made from numbers has the sign bit set (x86)
instead of the ARM default NaN, FMAX and FMIN do not return a NaN when only the first operand is one, fcvtzs gives the
largest number for a positive NaN where ARM gives 0. Not native (the biggest ones in the profile): frsqrts, frecps,
frsqrte, frecpe, umlal, addhn, ldxp and stxp. The profile tools live in the harness (PROFILE prints the instructions
that still fall to the interpreter with one example each, VERIFY, VERIFY_AT and VERIFY_PC compare blocks with the
interpreter, SAMPLE_AT with the sampler version).

## Plan: port the Eden subsystems faithfully
Decided on 2026-12-02 after testing the 23 games. Nearly every failure came from a place where this core approximates or invents
what the Eden does (an event handed out unsignaled, the nifm state machine, the MapBufferEx Remap, the domain table copied by a
clone, no branches or half precision in the shaders). Porting the whole Eden is not possible (core/hle/service alone is 115 thousand
lines, core/hle/kernel 41 thousand, video_core/renderer_vulkan 31 thousand, and a lot of it is not needed: user interface, network,
mods, debugger). So: port faithfully only the three areas where we approximate, keep the one by one fix for the rest.
```
Area        Eden source (lines)                                              Here today               Order
Shaders     shader_recompiler/frontend/maxwell (13 thousand: decode,         shader.zig, 1264 lines,  1 (most games
            control_flow, structured_control_flow, translate/impl),          one pass, forward        break here)
            ir_opt (6 thousand), backend/spirv (8 thousand)                  branches by a mask
Kernel      core/hle/kernel (41 thousand): k_scheduler (4 cores, priorities, kernel.zig, 1381 lines,    2
            preemption), k_page_table_base (the real memory states and       one core, FIFO 20000
            permissions), k_process, k_thread                                instruction quanta
Services    core/hle/service (115 thousand), one command at a time           services.zig, 1782       3 (as games ask)
```
Shaders, the steps (each one ends with the games that already draw giving the same pictures: Shovel Knight, Cuphead, Sally Face,
Kingdom Two Crowns, South Park, Cuphead):
1. decode: DONE for the table (2026-12-05): `maxwell.zig` holds the 280 opcodes of maxwell.inc in the same order (first match wins, as
   decode.cpp) and `shader.zig` decodes with it, so a word the translator cannot handle is now named in DRAWCHECK (MISSING). Checked
   with the harness before and after: Shovel Knight (81 shots), Sally Face (17) and Kingdom Two Crowns (49) byte identical;
   Cuphead and South Park draw the same and show the same counts. The translation of each instruction is still ahead. Build the
   harness with `zig build-exe -OReleaseSafe -lc -lvulkan --dep vulkan -Mroot=boot.zig -Mvulkan=vulkan.zig`. Missing today: integer ops
   (IADD, IADD3, LOP, LOP3, SHL, SHR, ISCADD, IMNMX, I2F, F2I, I2I), FCMP, FSEL, PSETP, P2R, R2P, S2R, texture forms (TEX, TLD,
   TLD4, TXQ, array, cube, depth compare), attribute and local memory (LDL, STL), shared memory, atomics
2. control_flow.cpp: the graph of basic blocks, with SSY, SYNC, PBK, BRK, CAL, RET and loops (the mask used now is forward only)
3. structured_control_flow.cpp: the structured form (if, loop, break) that SPIR-V needs
4. an intermediate representation with a few passes (constant folding, dead code, SSA), as in ir_opt
5. backend/spirv: the output (Float16, Int64 and image types only when the shader asks, not always)
Shader port state (2026-12-05): the Eden pipeline is the only translator (shader.translate); the old single pass translator is deleted:
```
maxwell.zig         done   decode table, 280 opcodes of maxwell.inc
ir_opcodes.zig      done   the 534 IR opcodes of Eden with result and argument types
ir.zig, ir_emitter.zig done IR core and emitter (overflow sets ir.overflow, never panics)
control_flow.zig    done   control_flow.cpp. BRX/JMX/PRET and opcodes missing from maxwell.zig mark the shader failed
structured.zig      done   structured_control_flow.cpp (follows yuzu MoveOutwardIf, no pop_front)
translate.zig       done   EXIT, MOV, FADD/FMUL/FFMA/FMNMX/F2F/RRO/MUFU/SEL, FSETP/ISETP/FSET, HADD2/HMUL2/HFMA2/HSETP2, TEX/TEXS,
                           ALD/AST/IPA, SHL/SHR/SHF, IADD/IADD32I, LOP/LOP32I, ISCADD, XMAD, I2F, LDC (B32), S2R (stubbed values)
passes.zig          done   SSA rewrite (Braun), trivial phi removal, identity removal, small constant folding, dead code
spirv.zig           done   backend over the syntax list, validated with spirv-val; KIL is a flag plus OpKill in the epilogue
shader.zig          done   translate() runs the pipeline; a shader that fails becomes an empty module (Eden would refuse the shader)
```
Not tested against the emulator on purpose: the port copies Eden and the rest of the compatibility work comes first (user decision 2026-12-05).
Deviations from Eden, to fill when copying the compatibility work:
- no fp control (rounding, FMZ only on FMUL), no f16/f64/u64 types (half math goes through f32 + pack/unpack, SHF is done in 32 bit)
- CC: flags, flow tests and the zero/sign/carry/overflow pseudo operations are in the IR and emitter, but the passes and the SPIR-V backend do not lower them yet; LDC only B32 default mode, S2R returns fixed values, no VOTE
- ConstantPropagation only folds bitcast, logical ops and i_add32; no texture/cbuf info pass, the backend reads the bindless handle from the cbuf load
- fragment outputs follow the SPH omap like Eden; KIL does not stop the shader, it kills at the epilogue
Survey 2026-12-05 (23 games): only 3 games had shader instructions without translation (Kingdom Two Crowns, One Piece IV, South Park);
the others stop in the kernel, services and memory.
Kernel, the steps: (a) the scheduler with priorities and several cores, the South Park II crash is probably an ordering race
that needs it (a quick priority only test slowed Shovel Knight and did not fix South Park II: it needs the whole model with
the cores, see the Games table); (b) k_page_table_base: the memory states, the permissions and the attributes of MapMemory,
MapPhysicalMemory and SetMemoryAttribute exactly as the Eden; (c) the threads in several host threads is the performance step 3.
Kernel port state (2026-12-05): port faithfully, no testing against our emulator until the rest is in (user decision).
```
k_memory_block.zig          done   KMemoryState (all 21 values checked against the static_asserts), KMemoryPermission, KMemoryAttribute, merge attributes
k_memory_block_manager.zig  done   KMemoryBlock + KMemoryBlockManager (Update, UpdateIfMatch, UpdateLock, UpdateAttribute, Coalesce, FindFreeArea);
                                   the red black tree is a sorted array. Checked: split, merge, ipc lock and unlock, check_state
k_page_table_base.zig       part   done: CheckMemoryState (3 forms), QueryInfo, SetMemoryPermission, SetMemoryAttribute, MapMemory, UnmapMemory
                                   (Operate goes through memory.zig). todo: MapPhysicalMemory, SetHeapSize, MapIoRegion, IPC locks, region checks
svc_results.zig             done   the 33 Kernel result codes from svc_results.h
memory.zig                  part   Entry.state is now the Eden u32 KMemoryState; the block manager is not yet the owner of the state
kernel.zig                  part   SVCs MapMemory, UnmapMemory, SetMemoryPermission, SetMemoryAttribute, QueryMemory go through k_page_table_base; every map_new/map_alias/unmap registers in the block manager. Heap and physical memory still use the helpers, not the Eden operations
scheduler, process, thread  todo   k_scheduler (895 lines), k_process (1377), k_thread (1449)
```
Kernel port deviations from the Eden (rule from the user: anything simplified or less exact than the Eden must be listed here; compatibility must stay 100%, parts we will not port may differ):
```
k_memory_block_manager.zig  the intrusive red black tree is a sorted array (max 16384 blocks); KMemoryBlockManagerUpdateAllocator and the slab manager are a can_allocate count check; the auditor is check_state only
k_page_table_base.zig       no KPageGroup, no MakePageGroup, no IsValidPageGroup, no ON_RESULT_FAILURE rollback beyond the MapMemory src unprotect; Operate maps through memory.zig (host mprotect/mmap), not the physical page table and TLB; no m_general_lock (one host thread); no KScopedPageTableUpdater
                            map_new/map_alias/unmap are our helpers used by the loader, stack, TLS, heap and shared memory (the Eden does these in KProcess/KPageTableBase::MapPages, SetHeapSize, MapPageGroup)
k_priority_queue.zig        intrusive prev/next entries are index arrays; the template is fixed to 4 cores, priorities 0-63, 64 threads
k_scheduler.zig             no fibers, no host context, no scheduler lock or atomics (single host thread), no dummy threads, no interrupt task manager, no process CPU time or running-thread statistics, no TLS CPU time; KThread/KProcess scheduling fields live in k_scheduler.Thread and Scheduler (one process, so the scheduled count is global instead of per process);
                            SwitchThread/ScheduleImpl only update the core state, the run loop in kernel.zig performs the guest context switch
```
```
k_thread.zig                done: state/suspend flags (UpdateState, Continue, RequestSuspend, Resume, TrySuspend), priority inheritance (AddWaiter, RemoveWaiter, RemoveWaiterByKey, RestorePriority, lock info with sorted waiter list), condvar tree primitives, core mask, Pin/Unpin, SetActivity, Run, RequestTerminate, Exit, wait queue BeginWait/EndWait/CancelWait/WaitCancel, OnTimer, Sleep
                            deviations: SetCoreMask skips the VirtualToPhysicalCoreMap (identity) and the retry loop that waits for a pinned/running thread to leave a core (one host thread);
                            SetActivity and SetCoreMask do not do the pinned waiter wait; wait queues are one base behavior (QUEUE_BASE) - the subclasses (address arbiter, condvar, sync, ipc, sleep, set_property) are added with their modules;
                            no worker task manager: Exit finishes termination inline; no resource limit release, no process running thread count (a counter only), no interrupt flag, no TLS disable count, no FPU clone, no GetThreadContext3, no dummy threads
                            timers are fields (timer_active, wake_time); the KHardwareTimer task tree is not ported yet
```
```
k_hardware_timer            in k_thread.zig (register_absolute_task, cancel_task, do_interrupt_task); the Eden CoreTiming event is replaced by update_scheduler() in kernel.zig calling do_timer_task when the first task is due
k_synchronization_object    done (wait, notify_available); objects are ids: threads 0-63, events 64+, process 448; sessions/shared/transfer memory are not sync objects (INVALID_HANDLE on WaitSynchronization, as the Eden)
k_address_arbiter           done (Signal, SignalAndIncrementIfEqual, SignalAndModifyByWaitingCountIfEqual, WaitIfLessThan, WaitIfEqual); exclusive monitor read/modify/write is plain read/write (one host thread)
k_condition_variable        done (SignalToAddress, WaitForAddress, Signal, Wait); the owner thread lookup by handle is passed in by kernel.zig
k_handle_table              done (1024 entries, linear ids, free list as the Eden); objects are (kind, index) not KAutoObject; no reference counting (Open/Close)
kernel.zig integration      SVCs 0x0A-0x12, 0x17, 0x18, 0x19, 0x1A-0x1D, 0x32, 0x33, 0x34, 0x35 use the Eden objects. The pseudo handles were swapped before (CurrentProcess/CurrentThread); now CurrentThread=0xFFFF8000, CurrentProcess=0xFFFF8001 as the Eden
                            deviations: a blocking SVC does not block a host fiber; the SVC marks the thread pending (Pending) and the run loop writes x0/x1 from wait_result/synced_index when the thread runs again;
                            the 4 virtual cores run one after another on the single host thread (pick_core round robin, quantum 20000 instructions) instead of 4 host threads; no idle thread (a core without thread has current_thread NONE);
                            preemption every 10 ms of guest time rotates priorities 59/59/59/63 as GlobalSchedulerContext::PreemptThreads; timeouts are guest nanoseconds (now_ns) + 2 as the Eden;
                            not ported yet: KProcess (state lock, resource limit, thread count max, ExitProcess, exception handling, pinned threads), KResourceLimit, SetHeapSize/MapPhysicalMemory/shared memory/transfer memory as Eden objects, IPC sessions (KServerSession/KSessionRequest), SVC argument validation of every other SVC
```
```
page table, heap and memory   SetHeapSize, MapPhysicalMemory, UnmapPhysicalMemory, MapPageGroup/UnmapPageGroup (shared memory) ported with the Eden checks. deviations: no KPageGroup/physical addresses - the "page group" of a shared memory is its host backing block at SHARED_POOL (registered in the block manager with state Shared at that address, which the Eden does not do);
                              no IsValidPageGroup; physical memory is host mmap (memory.map_new) not the KMemoryManager; heap fill value is not applied; CanContain is the whole 39-bit space for every state (the real regions are not carved yet); ON_RESULT_FAILURE rollbacks of MapPhysicalMemory are not needed because mapping cannot fail halfway here
k_resource_limit              done (Reserve/Release/limits, values 800 threads, 900 events, 200 transfer memory, 1133 sessions as CreateResourceLimitForProcess; physical memory limit 0xCD500000). deviations: Reserve does not wait (no condition variable, no timeout); one limit (the process one), SVC 0x30/0x31 only, peak value SVC and Create/SetResourceLimit not implemented
SVC GetInfo                   ported with the Eden validations and results; ids 26 (IsSvcPermitted), 27, 34 return InvalidEnumValue as the Eden. ThreadTickCount uses a per-thread cpu_time in ticks; IdleTickCount is 0; RandomEntropy is a fixed table (the Eden draws it per process); MesosphereMeta KernelVersion is 0x1A2
shared memory SVCs 0x13/0x14 ported (alignment, size, permission checks; user permission is Read for service shared memory); no KProcess shared memory list (AddSharedMemory/RemoveSharedMemory), no owner process check
IPC                           still the HLE hook called synchronously inside SendSyncRequest (no KSessionRequest, KServerSession, KClientSession, service thread); sessions are not sync objects
```
```
events                        SVC 0x45 CreateEvent (writable + readable handles, EventCountMax reserved, shared reference count), 0x11 SignalEvent (writable only), 0x12 ClearEvent, 0x17 ResetSignal (InvalidState when not signaled). deviations: the Eden program id exception in SignalEvent is not ported; KReadableEvent/KWritableEvent are one event slot; events made by services have only the readable handle
```
```
misc SVCs                     0x2A FlushEntireDataCache and 0x2B FlushDataCache (range check only), 0x6F GetSystemInfo (total/used physical memory from the resource limit, privileged process range 1..8). deviation: pool argument is ignored, one pool
```
```
IPC SVCs                      0x1F ConnectToNamedPort (name length OutOfRange, handle Reserve/Register, SessionCountMax reserved and released on CloseHandle), 0x22 SendSyncRequestWithUserBuffer (alignment/size/overflow checks), 0x23 SendAsyncRequestWithUserBuffer (EventCountMax, readable event signaled after the HLE call). deviations: the request runs inline in the SVC (no KServerSession queue, no service thread, no KSessionRequest, the client never blocks); no named port registry (any name connects, NotFound is never returned); no LockForIpcUserBuffer; the user buffer is passed to the HLE dispatcher as the message address
```
```
transfer memory               k_transfer_memory: 0x15 CreateTransferMemory, 0x51 Map, 0x52 Unmap with LockForTransferMemory/UnlockForTransferMemory (LockMemoryAndOpen/UnlockMemory ported), TransferMemoryCountMax reserved, unlock on handle close. deviation: the "page group" is the owner address range, the mapped alias is memory.map_alias (no physical pages)
code memory                   k_code_memory: 0x4B CreateCodeMemory (memory filled with 0xFF), 0x4C ControlCodeMemory Map/Unmap/MapToOwner/UnmapFromOwner (CodeOut/GeneratedCode states). deviation: same page group simplification, no owner process (one process)
process memory                0x73 SetProcessMemoryPermission, 0x74/0x75 Map/UnmapProcessMemory, 0x76 QueryProcessMemory, 0x77/0x78 Map/UnmapProcessCodeMemory with the Eden state checks. deviations: source and destination are the same page table, no IsValidPageGroup, no instruction cache invalidation (the cpu core is told through memory.protect), UnmapCodeMemory skips the ON_RESULT_FAILURE remap
device address space          0x57-0x5B, 0x5D: create, attach/detach (the Eden also does nothing), map/unmap lock the memory with DeviceShared through UpdateLock exactly as the Eden; there is no device page table (the Eden does not have one either)
sessions and ports            k_session.zig: KSession/KServerSession/KClientSession request queue, KPort/KClientPort/KServerPort, light sessions. SVCs 0x20 SendSyncRequestLight, 0x40 CreateSession, 0x41 AcceptSession, 0x42 ReplyAndReceiveLight, 0x43/0x44 ReplyAndReceive, 0x70 CreatePort, 0x71 ManageNamedPort, 0x72 ConnectToPort. server sessions and ports are KSynchronizationObjects (sync ids 512.. and 576..), the client thread blocks until SendReply ends its wait, SessionClosed on close. ConnectToNamedPort looks at ports registered with ManageNamedPort first and falls back to the HLE services
                              deviations: message copy is a raw copy of the TLS/user buffer with copy-handle duplication (events are reference counted, other kinds are not) and PID descriptor filled with 0x51; move handles are not moved between tables (one table); pointer (X), send (A), receive (B), exchange (W) and receive list (C) descriptors are copied verbatim, not translated into the server receive buffers; no KSessionRequest mapping state; light session data is 7 registers; HLE services still run inline in SendSyncRequest (no service threads), SendAsyncRequestWithUserBuffer runs the HLE call at once
thread and process lists      0x66 GetThreadList, 0x65 GetProcessList (single process, id 0x51)
kernel items the Eden itself leaves unimplemented (not ported): ReturnFromException, GetResourceLimitPeakValue, CreateSharedMemory, IO pool/region, interrupt event, QueryPhysicalAddress/IoMapping, insecure memory, debug SVCs (0x60-0x6E), register read/write, SleepSystem, CreateProcess/StartProcess/TerminateProcess/GetProcessInfo, CallSecureMonitor, thread profiler
```
```
scheduler idle              the cores have no idle thread (current_thread is NONE when nothing runs), so RotateScheduledQueue skips GetNext when the core has no current thread; the Eden never has a null current thread
```
```
k_process.zig              ported: process state (Created..DebugBreak) and ChangeState signaling the process sync object, Reset (ResetSignal on a process handle), Exit/Terminate/StartTermination/FinishTermination, TerminateChildren (requests the termination of every other thread), running thread count, EnterUserException/LeaveUserException/ReleaseUserException (waiters through the kernel address key, wait queue QUEUE_PROCESS_EXCEPTION), shared memory list (AddSharedMemory/RemoveSharedMemory used by MapSharedMemory/UnmapSharedMemory), SetActivity (suspend type Process on every thread), PinCurrentThread/UnpinCurrentThread/UnpinThread (SynchronizePreemptionState 0x36). ExitProcess 0x07 and the exit of the last thread end the process.
                           deviations: one process; TerminateChildren does not wait for the other threads to reach Terminated (the Eden blocks on each child); no worker task manager, no handle table finalize, no resource limit release hint; the ExitProcess SVC also stops the run loop at once (exited flag)
```
```
not ported on purpose      host-threaded cores: the JIT (cpu/x86_64/a64jit.zig) keeps its block table, indirect branch cache, undo log and run state in module globals and memory.zig keeps its page cache in the Memory struct, so four host threads would need the JIT and Memory made thread safe first; that is a cpu change, not a kernel one. The kernel itself is single threaded behind the virtual core round robin (no scheduler lock needed)
                           HLE service threads: the HLE handlers run inside SendSyncRequest (the client never blocks on them); making them KSession servers on their own thread changes nothing the guest can observe except blocking services, which would have to be rewritten as requests that complete later
                           X/A/B/W/C message descriptors for sessions made by the guest: A/B/W need no translation (client and server share one address space), the X to C pointer copy is not ported (no guest in the library hosts a service)
```
Services: keep adding the commands the Eden has when a game asks, taking the result and the state from the Eden source (as
done for nifm and the signaled events). The Eden compare run: flatpak Eden with log_filter *:Debug (see Reference), the log
lists every service call with its arguments.
Not planned: video decode (nvdec, vic): no game here opens it; the network (bsd answers EBADF); user profiles.
Rule for every step: port the Eden's logic, do not invent; one file per concern in src/cores/nintendo-switch; after each
step run the games listed above and compare the pictures (SHOTS=1 in the harness, byte identical where the output should not change).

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

## Fixes found while debugging games (2026-12-06)
- ASTC (`astc.zig`, `texture_image`): the endpoint mix `lo * 257 * (64 - weight) + hi * 257 * weight` overflowed `i32` for
  16 bit endpoints and panicked on Broforce's first textured draw (256x256, format 0x40). It now runs in `i64` and clamps the
  result to 0..255. Found with the headless harness (`~/.cache/switch-harness`, build it with `-lc -lvulkan --dep vulkan`).

## Survey after the kernel port (2026-12-06)
Crash check of the 23 games with the new kernel (no video check): 22 stay alive, Cult of the Lamb panics in `lock_add_waiter`
(duplicate waiter, `k_thread.zig:235`), not fixed yet. The per game causes of the 2026-12-01 table above were not redone.
Broforce: black screen at 15, 30 and 60 s. Found so far: a deadlock (main thread in WaitProcessWideKeyAtomic on `0x20007570e8`,
a Unity thread in ArbitrateLock on the mutex `0xba93c28` whose word is already 0, so a wake up is lost) and the ASTC overflow
above. Both are being traced with the harness; the cause of the lost wake up is still open.

### Broforce draws (2026-12-06)

- Cause 1, the deadlock (result=4, 0 frames): a bug in our x86 JIT, not in the ported kernel. `load_store_exclusive` in `cpu/x86_64/a64native.zig` compared `exclusive_valid` (one byte) with a 32-bit `cmp`, so the neighbouring fields (`halted`, ...) leaked into the test. A store-exclusive could succeed after the thread had been preempted between the load-exclusive and the store-exclusive, and the guest unlock wrote 0 over a tag that had just received the waiter bit, losing the wake-up. Fixed with a byte compare (`Emitter.cmp_imm8`). Eden's `KConditionVariable` was checked against ours and matches. The dynarmic exclusive monitor is what this JIT stands in for, so this is the one place the behaviour had to follow the ARM monitor rule: a store-exclusive fails once the reservation is gone.
- Cause 2, ASTC `integer overflow` at `w00 = 16 - fs - ft + w11` (`astc.zig`): the unsigned subtraction went below zero before `w11` was added. Reordered to `16 + w11 - fs - ft`; the value is the same as the spec's.
- State: Broforce presents frames with non-black pixels in the headless harness (JIT, 2e9 instructions). The Cult of the Lamb `lock_add_waiter` panic was not rechecked; it may be the same JIT bug.

### Cuphead after the JIT fix (2026-12-06)

- Headless harness, JIT, 3e9 instructions: no crash, but only 2 frames, because the main thread spends the whole budget in a Mono GC mark loop (stop-the-world with SetThreadActivity). With 20e9 instructions it leaves the GC and presents frames (about 18 per 7.8M ticks). The frames show dark film grain with a vertical scratch line, which looks like the game's own intro overlay, but the studio logo was not reached within the budget, so image correctness is not confirmed yet.
- Open: the GC mark phase is very slow for us (billions of instructions); worth profiling.

## Multi-core execution (2026-12-06)

Eden runs one host thread per guest core. The Switch core now does the same: 4 host threads (`core_main` in `kernel.zig`), one per guest core, truly parallel. The frame driver (`run(budget)`) hands out a frame budget, wakes the cores and waits until the budget is used up, a terminal state is reached, or every core is idle (then it advances timers).

### Design
- `kernel_lock` (pthread mutex, `sync.zig`) protects the whole kernel. Guest code runs outside it, in quanta of 20000 instructions; every SVC takes it (`svc_entry`).
- `tls_thread`/`tls_core` are thread-local; `Thread.executing` marks a thread that is on a host core.
- JIT: per-thread `Local` (state + IBTC, R13), lock-free block lookup, `translate_lock` for translation, `flush_lock` (RwLock, writer preferred) for cache flushes, link sites are aligned and patched with an atomic store.
- Memory: the page caches in `memory.zig` are thread-local and validated against `map_generation`.
- Guest atomics are real host atomics: `lock cmpxchg` for `stxr`, CAS loops for LSE ops (`ldadd`, `swp`, ...), `cmpxchg16b` for `ldxp`/`stxp` (`Memory.cas_pair`). Kernel read-modify-write on guest words (condition variable, address arbiter) uses CAS loops. `dmb`/`dsb` emit `mfence`, `clrex` clears the exclusive flag, store-release emits `mfence`.
- `core_unload` calls `kernel.stop_cores()`.

### Bugs found while making it parallel
- The 16-byte exclusive pair (`ldxp`/`stxp`), used by libnx mutexes, was not atomic: two cores could both win the lock, and games diverged or faulted. Fixed with `cmpxchg16b`. Broforce is stable in parallel since then (4 of 4 runs).
- `a64simd.scalar_mode` was a global, now `threadlocal`.
- A 1-byte flag was compared with a 32-bit compare in the JIT (lost wake-up): `cmp_imm8`.
- `SetThreadActivity(pause)` and `SetThreadContext` must wait until the target is not executing on another host core (`wait_not_executing`).

### Deviations from Eden (all documented on purpose)
- One global kernel lock instead of Eden's scheduler lock plus per-object locks; HLE services run inline under it.
- No host interrupts: a scheduling change on another core is noticed at the end of that core's quantum (up to 20000 instructions) instead of immediately.
- Value-compare exclusives (`stxr` via CAS) have the ABA problem, unlike a real monitor.
- 32-bit `ldxp`/`stxp` pairs are one 8-byte CAS.
- Frame barrier: the driver waits for the frame budget, so a frame is not wall-clock paced by the cores.

### State
Broforce reaches ~3700-3800 frames in 5e9 instructions in the headless harness, with parallel cores, stable. Cuphead still runs without crash (GC mark phase slow). Not rechecked yet: Cult of the Lamb `lock_add_waiter` panic, Broforce texture bugs (spinner, logos).

## Broforce/Cuphead texture bug: fixed (2026-12-07)

Symptom: the Broforce "saving" screen showed the spinner ring with a small rotated copy of the font text over it (Cuphead showed smeared text, same family).

Cause: indexed draws have a base vertex in Maxwell3D register 0x50D (`vb_element_base`, Eden uses it as the Vulkan vertexOffset). Unity batches the spinner quad (vertices 0..3) and the text glyphs in one vertex buffer; the text draw has base vertex 4. We ignored it and drew from vertex 0, so the spinner quad was drawn with the font atlas (the whole text squeezed into the rotated ring quad), and every glyph was shifted by one quad (the final "." was missing).

Fix (`render.zig`): `base_vertex = r[0x50D]` for indexed draws, passed to `cmd_draw_indexed` as vertexOffset, and added to the vertex buffer size we copy. How it was found: per-draw readback of the render target (after draw 906 the ring was clean, after draw 907 the glyphs appeared), then dumping the vertices of draw 907 (quad 0 had the ring's size) and the draw registers.

Still open: `r[0x50E]` (base instance) is ignored, instance count is fixed at 1.

Performance finding (same session): in steady state a frame takes ~14-17 ms (p50 17), but there are stalls of 90-240 ms inside SUBMIT_GPFIFO (ioctl 0x1b) and some of 1-3 s; they are not JIT translation, shaders, pipelines, textures, draw or GPU wait. One 15 ms+ call is a macro/engine method class b197 method e0b (many repeated calls of ~159 ms each in one submit). Not yet investigated.

Also seen: runs that skip draws sometimes stop early (parallel guest runs are not fully deterministic yet; a few runs died at ~50 shots).


## Display: frames follow the vsync (2026-12-07)

Before: `QueueBuffer` composed the frame immediately and freed the previous front buffer, `DequeueBuffer` never blocked and the buffer event stayed signaled, so the game ran unthrottled (13-25 frames per 16.7 ms of guest time, 829k binder transactions in 5 s) and we rendered all of them. In the frontend a core frame took 20-60 ms with stalls of 0.6-3 s.

Now (as nvnflinger does): `QueueBuffer` only marks the slot QUEUED (`vi.zig`); every 320000 ticks `periodic()` in `services.zig` calls `vi.on_vsync()`, which composes the oldest queued buffer, frees the previous front buffer and signals the buffer event. `DequeueBuffer` with no free slot clears the buffer event and returns WOULD_BLOCK, so the game waits for the next vsync. `idle()` also wakes at the next present when a buffer is queued.

Result (Broforce, frontend, ReleaseFast): ~5 ms per core frame, max ~15 ms in steady state, one game frame per core frame, 656 binder transactions in 5 s instead of 829k. The user reports a large FPS improvement.

### Broforce after the logos (open)
Timeline in the harness: save screen, Devolver/24 Game intro (renders correctly now), a small loading icon in the top right corner, then black frames forever. The game keeps presenting at vsync (33k draws, none skipped, 1 unsupported shader instruction) but the picture is black. Main thread 1 and threads 8/9 ping-pong a mutex + condvar at `2000eaba3c` (svc 1a/1b/1c/1d). Last IPC: service 34 cmd 3. The user says Eden also stalls after a loading phase (and does not show the company animations), so the reference behaviour needs to be checked.

## audren GetWorkBufferSize (2026-12-07)

Dead Cells, Shovel Knight and One Piece IV terminated at start with Kernel InvalidSize (0xca01): they pass the value returned by `audren:u` `GetWorkBufferSize` straight to `CreateTransferMemory`, and our value was not page aligned. Eden returns `AlignUp(size, 0x1000)` (`System::GetWorkBufferSize`). Fixed by aligning our result.

Deviation still open: the size itself is an invented formula (`0x40000 + voices*0x2000 + ...`) in `services.zig`, not Eden's `System::GetWorkBufferSize` (MixInfo/VoiceInfo/splitter/effect/performance/command buffer sizes). It has to be replaced by the exact port, because `Initialize` rejects a transfer memory smaller than Eden's value.

After the fix: Dead Cells, One Piece IV and Shovel Knight run and present frames. Still terminating early with `SetTerminateResult`: Hades (0x2a2), Hades II (0x1), Hollow Knight II (0x217202), One Piece III (0x4e269).

## Early-exit games after the audren and set fixes (2026-12-07)

Fixed so far: Dead Cells, One Piece III, One Piece IV, Shovel Knight (audren work buffer size aligned, `set` follows Eden).

Still terminating at start, causes found but not fixed:

- Hades II: `sm:GetService("ldr:ro")` fails because we have no `ldr:ro`. Eden implements it in `src/core/hle/service/ro/ro.cpp` (commands 0 MapManualLoadModuleMemory, 1 Unmap, 2 RegisterModuleInfo, 3 UnregisterModuleInfo, 4 RegisterProcessHandle, 10 RegisterProcessModuleInfo; NRR sha256 list, NRO header validation, map/relocate in `ro_nro_utils.cpp`). Needs a faithful port in a new `ro.zig`. With a throwaway empty service registered, Hades II reaches the same failure as Hades.
- Hades and Hades II (same point, terminate result 0x2a2 = UserlandAssert): after five `hid` cmd 106 (AcquireNpadStyleSetUpdateEventHandle) calls the game's nn::hid wrapper at 0x8420510 asserts that a mask has exactly one bit set (popcount check at 0xc46be28) before the next hid call. The mask comes from a hid IPC wrapper (0xc465970) that accepts npad ids < 8, 0x10 and 0x20. Which hid reply is wrong is not yet known; the replies for cmds 100/102/106/109/120 have valid CMIF framing. Candidates: `hid` cmds that Eden answers with data and we answer with an empty body (101 GetSupportedNpadStyleSet and the npad style/id queries).
- Hollow Knight II: terminate result 0x217202 = FS error 4281, raised after `fsp-srv` 200 (data storage) and IStorage Read (offset 0 size 0x50 twice) + GetSize. The data we return for the romfs read is probably what the game rejects.

## Fidelity to Eden: the emulator is not faithful yet (2026-12-07)

The goal of this core is a port of Eden, not an emulator inspired by it. The current state does not meet that goal: large parts of `services.zig`, `hid.zig`, `vi.zig`, `nvdrv.zig` and others were written as simplified inventions (stubs that answer a fixed value, formulas that guess a size, shared memory with only the fields one game happened to read) instead of translations of the Eden code. This is the root cause of the per-game failures found so far:

- audren `GetWorkBufferSize` returned an invented, unaligned size (Dead Cells, Shovel Knight, One Piece IV died at start).
- `set` was a one-language stub that never returned `ResultInvalidLanguage` and had a fixed count (One Piece III died).
- `hid` npad shared memory declared style `0x7` (three styles at once) for player 1 and nothing for the other npads; Eden has exactly one style bit per connected controller, and Hades asserts on that.
- `ldr:ro` does not exist (Hades II).

Rule from now on: every service, kernel call and shared-memory structure is translated from the Eden source file that implements it, command by command, with the same results, error codes, validation order and data layout. A simplification is allowed only when it is needed for performance or to fit the code rules below, and it must be listed in this file as a deviation. Compatibility with games must stay at 100%.

Rules that still apply to the port (they decide how Eden is translated, not whether):

- code rules in `src/docs/INFRASTRUCTURE.md` (no comments, no compound assignment, no `while`/`catch`/`orelse`/`comptime`/`inline for`/`anytype`, no `std.log`, `@panic("<what> error")`);
- ported code lives in `src/cores/<core>`, small and reusable, one 2D/3D path;
- performance over exactness where Eden's exact behaviour costs fps and no game depends on it;
- raw video out of the core, filters only through frontend options.

Audit plan: go through the emulator file by file and service by service against the Eden source, in the order the games hit them (`hid`, `fsp-srv`, `am`, `acc`, `audren`, `nvdrv`, `ro`, `vi`, then the rest), fix each divergence and record it here. Known open items from this audit: exact `System::GetWorkBufferSize` port for audren, `ldr:ro` port (`ro/ro.cpp`, `ro_nro_utils.cpp`), full npad shared memory (10 entries of 0x5000, `NpadInternalState` fields), `hid` commands that are still empty bodies, romfs/data storage behaviour behind the Hollow Knight II FS error 4281.

## Full code audit and rewrite of the needed parts (2026-12-07)

Decision: the whole of `src/cores/nintendo-switch` has to be read and analysed first, file by file, and only then compared with the Eden source. Whatever does not match Eden's architecture, data layout, results and behaviour is rewritten as a faithful port. Fixing one game at a time is not the method anymore; the audit comes first and the per-game failures (Hades, Hades II, Hollow Knight II, Super Mario Galaxy, Zelda, South Park II, Mina, Katana Zero, Cult of the Lamb) are the checks that the rewritten parts work.

Steps:

1. Read every file of the core and write down, per file, what it implements, what Eden file(s) it corresponds to, and where it is invented, simplified or incomplete.
2. List the divergences in this file, ordered by how many games they affect.
3. Rewrite the parts that diverge as translations of Eden, following the fidelity rules above and the code rules of `INFRASTRUCTURE.md`.
4. Re-run the 23 games after each rewritten part and record the state here.

## Missing features (2026-12-07)

What is still missing for the Switch core to be complete:

1. Port every service of Eden, all of them and whole (`src/core/hle/service/*`): each command, result code, validation and data structure, not the stubs we have now. `ldr:ro`, `fsp-srv` (only a handful of commands exist), `hid` (empty replies for most commands, shared memory with one npad), `am`, `acc`, `audren`, `audout`, `set`, `nvdrv`, `vi`, `time`, `nifm`, `ssl`, `friend`, `pctl`, and the rest of the service table.
2. Input: it stopped working and has to be fixed. It will be rebuilt on the faithful `hid` port (npad shared memory, style sets, lifos, events, vibration).
3. Audio: not implemented. `audout` and `audren` only fake buffer timing (`services.zig`); the renderer, mixing and output through the frontend still have to be written after Eden's `audio_core`.

Performance is not the open item (estimated at about 80% by the author); fidelity, input and audio are.
