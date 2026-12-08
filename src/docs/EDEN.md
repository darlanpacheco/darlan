# The Eden C++ core (2026-12-08, uncommitted)
`src/cores/nintendo-switch` is now the original Eden C++ compiled with `zig c++` (the user's decision, an exception to
"everything is written in Zig"). The Zig hand port is `src/cores/nintendo-switch-old`, untouched. `mirror/` is the clean
reference and is never edited.
```
eden/                     copy of Eden (src, externals, CMake files); eden/.cache (CPM downloads, 261 MB) is git-ignored
eden/src/eden_core/       glue.cpp (the frontend side), test.cpp (a standalone runner), CMakeLists.txt
core.zig                  exports the core_* ABI and calls eden_* from glue.cpp
link.txt                  libraries to link, one per line (-lname or an archive path); builders/build_desktop.zig reads it
eden/strip_comments.py    python3 strip_comments.py <dir> removes comments (keeps SPDX lines, --all removes them); not run yet
```
Build (CMake is only a bridge, no CMake in the final build yet): configure with the `zcc`/`zcxx` wrappers around
`zig cc`/`zig c++` (in `~/.cache/eden-zig/bin`), Ninja, `-DCMAKE_CXX_SCAN_FOR_MODULES=OFF`, then
`ninja eden_test`; regenerate `link.txt` from `ninja -t commands bin/eden_test`. clang-scan-deps needs
`CPLUS_INCLUDE_PATH=/usr/lib/zig/libcxx/include:/usr/lib/zig/include`.

State: Broforce boots, plays the intro videos and shows the menu with correct video; A advances the menu (input works).
Not done: audio (null sink), saves (they stay in `cache/nintendo-switch/nand/user`, not in the frontend `.save`), the
Vulkan device of the frontend (Eden creates its own device and the frame comes back by CPU readback, 1280x720 XRGB), the
.so is 423 MB with debug info, the UI is still in the copy, no comments removed yet.

Deviations from Eden: `jacinth` and `hydrocarbon` (C++20 modules zig cannot compile) are removed; `core/reporter.cpp`,
`core/launch_timestamp_cache.cpp` and `common/net/net.cpp` are minimal stand-ins (no crash reports, no JSON, no network);
the window is a hidden SDL window used only for the Vulkan surface; the game bytes the frontend passes are read straight
from memory through a `MemoryFilesystem` (path `memory:game.nsp`, glue.cpp), nothing is copied; implicit Vulkan layers
(MangoHud) are disabled for Eden's own instance, because MangoHud aborted on it (ImGui assertion) when the frontend ran under it.

Raw video: `apply_raw_settings()` in glue.cpp fixes the Eden settings on every load: nearest-neighbor filter (no FSR, no
bilinear), no anti-aliasing, no post shader chain, 16:9, docked mode (1080p output; handheld is not offered). The frame is
captured at 1920x1080 times the frontend's resolution scale (the capture layout used to be 1280x720, which downscaled the
1080p picture and looked low resolution). `core_set_options`: resolution scale 1 to 8 maps to Eden's 1X..8X, anisotropic
1 (off), 2, 4, 8, 16 maps to Default, X2, X4, X8, X16. Eden's own UI options (handheld, FSR, filters) are not reachable.

Deviation, raw sampling: `Sampler` variants in `video_core/renderer_vulkan/vk_texture_cache.cpp` use nearest min/mag/mip
filtering for every sampler without depth compare (Eden uses the game's own filter, usually bilinear, which smooths
pixel art). The environment variable `EDEN_LINEAR_FILTER` (any value) restores Eden's behavior. 3D games look grainier
with it. The old Zig core sampled nearest in practice, which is why it was pixel perfect.

Files (all under `~/.config/frontend`): keys `system/nintendo-switch/prod.keys` and `title.keys` are copied to
`cache/nintendo-switch/keys`; `system/nintendo-switch/Firmware*.zip` is extracted once into
`cache/nintendo-switch/nand/system/Contents/registered` (marker `firmware.txt`); Eden's app directory is
`cache/nintendo-switch`.

## Core
`src/cores/nintendo-switch`, based on Eden (a yuzu fork, GPL-3.0). It is built in steps; this document describes what
exists today.

## Top priority: compatibility and video (decided 2026-12-07)
Compatibility and video are the most important parts of this core. They must follow Eden as faithfully as possible,
so that games run with no visual bug and no crash. This covers the services, the whole of `video_core` (texture cache,
render targets, image views, samplers, GPU engines, shader recompiler, pipelines, nvdec/vic video decode) and the
nvdrv/vi presentation path. No simplified versions: a simplification is what produced black screens, missing text and
garbled video, and it means chasing bug after bug. Rules:
- Read the Eden source first and port its real architecture (one image per memory region, CpuModified/GpuModified
  flags, alias synchronisation, LRU garbage collection), not an invention of ours.
- Every deviation from Eden is listed in this document, with the reason.
- Before writing any part of this core (video, kernel, services, shaders, engines), open the matching Eden source under
  `mirror/src/` and port it. The core is a port of Eden into this frontend, not a new emulator: never write from memory
  or design a replacement when the Eden file exists. Where Eden is exact, we are exact; this is the cheapest and
  safest way to get no visual bug and no crash.
- Audio and input are the exception (user decision 2026-12-08): the only requirement is that they work. They may
  deviate from Eden when that is simpler, as `audio.zig`, `audren.zig` and `hid.zig` already do. Following Eden there is
  welcome but never at the cost of time taken from compatibility and video.
- UI, debugger and mod loader are out of scope; everything else that touches compatibility or video is in scope.
- `render.zig` today is a stop-gap (separate texture and render target caches, 2D single-level textures only, LRU
  recycling of targets, shaders and pipelines). It is to be replaced by the faithful port, not extended.

## video_core port (2026-12-07, in progress)
Ported from `src/video_core` of Eden into `src/cores/nintendo-switch/vc_*.zig`, one Eden file per Zig file, same logic.
```
vc_surface.zig         surface.cpp: all pixel formats, block sizes, render target and depth format maps
vc_types.zig           texture_cache/types.h
vc_texture.zig         textures/texture.h: TIC and TSC entries (bit fields read from the raw words)
vc_format_lookup.zig   format_lookup_table.cpp (all 111 cases)
vc_samples.zig         samples_helper.h
vc_compat.zig          compatible_formats.cpp (view and copy compatibility tables)
vc_image_info.zig      image_info.cpp (from TIC, render target, zeta, Fermi2D surface, DMA operand)
vc_util.zig            util.cpp: sizes, mip offsets, overlaps, subresource search, copies;
                       tested against the static asserts of Eden (zig test vc_util.zig)
vc_image_view.zig      image_view_info and image_view_base
vc_image_base.zig      image_base.cpp: flags, aliases (AddImageAlias), map views
vc_slot_vector.zig, vc_lru.zig, vc_delayed_ring.zig, vc_render_targets.zig, vc_list.zig
```
vc_decoders.zig        textures/decoders.cpp (swizzle, unswizzle, subrects), tested against blocklinear.zig
vc_texture_cache.zig   texture_cache.h core: image table, CPU/GPU page tables, FindImage, InsertImage, JoinImages,
                       RefreshContents, PrepareImage, SynchronizeAliases, Register/Unregister, Track/Untrack,
                       DeleteImage, garbage collector. Talks to Vulkan through the Hooks table. Compiles, not
                       yet connected to a draw path and not yet tested with a game.

Written after this list (see "video_core integration state" and the sections below): the Vulkan runtime for images, views and samplers, render target binding, the buffer cache core, the blit helper and conversions. What is still missing is in "What is missing".

Deviations so far
- Settings are fixed at the Eden desktop defaults: `use_reactive_flushing` true, `astc_recompression` Uncompressed,
  `gpu_unswizzle_enabled` false.
- Dynamic arrays are `vc_list.List` over the page allocator; `SlotVector` and the LRU cache use indices instead of
  pointers and iterators, with the same semantics (the LRU walk reads the next item before the callback, as Eden does).
- Resolution scaling (ScaleUp/ScaleDown/rescale) is not ported: native resolution only. Sparse textures are
  registered as ordinary images. Region walks collect the images first and then apply the callback in the same
  order (same result as Eden, different shape).
- `SwizzleSource` values are kept as `u8` numbers (R=2, G=3, B=4, A=5) instead of an enum.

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
State on 2026-12-07 (older state notes were removed; this is the only current state)
```
Video          render.zig (Vulkan) draws through the vc_* texture cache; shader recompiler and buffer cache partly ported (see "What is missing")
CPU            x86-64 block JIT (a64jit.zig, a64native.zig, x86emit.zig), one host thread per guest core, real atomics
Kernel         ported from Eden in k_*.zig and kernel.zig (see the kernel section below)
Display        BufferQueue presents at vsync (vi.zig), frames follow the guest swap rate
Services       most are stubs written by hand, NOT ports of Eden; being replaced (see "What is missing")
Not done       all Eden services ported whole, audio effects (reverb, delay, i3dl2, limiter, aux, capture, compressor) and splitter
Input          hid.zig writes the npad shared memory in Eden's layout (10 slots of 0x5000, style tag, device type, system properties, every lifo, libnx system_ext lifo); works in Cuphead (user checked). Deviations: one virtual controller (P1 picks the first supported style of fullkey, joy dual, joy left, joy right, handheld; the handheld slot is also written when handheld is supported), nothing is written before the game sets its style set, no sixaxis, no colors, no battery, no other npad ids
```

## Games
State on 2026-12-07, 23 games in library/roms/nintendo-switch, headless harness (JIT=1). Only the games below were rechecked in this session; the rest keep "not rechecked".
```
Game                   State
Dead Cells             runs, presents frames (fixed: audren work buffer size aligned)
One Piece III          runs, presents frames (fixed: set service like Eden)
One Piece IV           runs, presents frames (fixed: audren work buffer size aligned)
Shovel Knight          runs, presents frames (fixed: audren work buffer size aligned)
Mina the Hollower      runs, presents frames (fixed: fsp-srv 53 OpenReadOnlySaveDataFileSystem)
Hades                  passes the nn::hid popcount assert (fixed: npad style has one bit), then dies calling a virtual method
                       on an object with a null vtable (call at 0x84fb5a8 through the PLT slot to 0xa55a610, read at 0x1d0).
                       Cause not found
Hades II               ldr:ro ported (src/cores/nintendo-switch/ro.zig, one process context only, a deviation from Eden); runs 24 frames, then a control IPC (type 6, cmd 8) returns 0xf601 and the game stops
Hollow Knight II       terminates with FS error 4281 after fsp-srv 200 + IStorage Read(offset 0, size 0x50) x2 and GetSize
Super Mario Galaxy 1,2 undefined instruction: a function pointer (x8 = 0x84d2730) points to padding between functions, in the
                       callback call at 0x801c830. Cause of the bad pointer not found (relocation? vtable? heap data?)
Katana ZERO            0 frames, 8 vi transactions: main thread spins in a time wait at 0xb3fd658 (calls through a function
                       pointer table at GOT +672/680/688, yields with SleepThread(-1)); the audio thread only calls audout 7/8
Broforce               draws in the harness since the register defaults port (about 98878 nonblack pixels); the real app has to be rechecked
Cuphead                runs; film-grain frames; the "Brute Buttons" text smear was fixed by the base vertex change (unverified)
Hollow Knight, Sally Face, Kingdom Two Crowns, Enter the Gungeon, Exit the Gungeon: run and present frames (not rechecked)
Zelda XVIII          runs 40 frames, then write fault at 0x13c (null object). Fixed on the way: NPDM address space type (36 bit) now sets the layout like Eden, fsp-srv command set, nfp:user (no device reported, a deviation from Eden)
Zelda XIX             read fault at 0x3000100290 (last service 78 cmd 14, audren device)
South Park / II        run and present frames
Cult of the Lamb       scheduler panic fixed (GetSamePriorityNext read the wrong queue); now a memory fault write at 0x1c98 after 55 frames
                       (scheduler highest_priority_thread still points to it), so it runs ArbitrateLock again and is added to the
                       lock waiter list over and over until the list overflows. The waiting thread is back in the scheduled and
                       suggested priority queues right after rotate_scheduled_queue (update_scheduler, every 10 ms preemption);
                       it was not in the queues when it began waiting. Cause of the re-insert not found yet. Next: check that
                       the queue state is consistent at every rotate (members priority/active_core/affinity vs the lists)
```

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

## Kernel port state
Port faithfully, no testing against our emulator until the rest is in (user decision 2026-12-05).port faithfully, no testing against our emulator until the rest is in (user decision).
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
Not planned: video decode (nvdec, vic): Broforce does not open them (measured 2026-12-08); other games may; the network (bsd answers EBADF); user profiles.
Rule for every step: port the Eden's logic, do not invent; one file per concern in src/cores/nintendo-switch; after each
step run the games listed above and compare the pictures (SHOTS=1 in the harness, byte identical where the output should not change).

## Scope and rules (current, decided 2026-12-07)
The goal is a complete port of Eden to Zig, as faithful as possible, and the games have to work. The method is porting, not fixing one game bug after another: the whole Eden is translated and the per-game bugs are expected to disappear with it (decided by the user, 2026-12-07). The size of the code is not a limit and not a goal: there is no cap on files or lines, a smaller result is welcome only as a consequence of a faithful port, never something to aim for, and whole subsystems are ported (all services, the whole kernel, the whole GPU path, shaders, audio with every effect, input, save data, updates and DLC, the network services a game can touch). The only things left out are Eden's own user interface (Qt, the SDL frontend), the debugger and the mod loader.

Fidelity: compatibility, performance and visual output must be as good as Eden's. A simplification is allowed only when it does not lower any of the three, and every one is listed in this file as a deviation. Where Eden's exact behaviour is needed for a game to work, Eden's behaviour wins.

```
Wanted          everything a Switch game can touch: kernel, every service, GPU, shaders, audio, input, save data,
                updates and DLC (BKTR), applets a game needs, network services, the JIT and its speed
Not wanted      Eden's UI, debugger, mod loader
```
Code rules (`INFRASTRUCTURE.md`, section Cores, still apply): `.zig` files in `src/cores/nintendo-switch` (CPU in `cpu/x86_64`), no comments, no compound assignment, no `while`, `catch`, `orelse`, `comptime`, `inline for` or `anytype`, no `std.log`, `@panic("<what> error")`, no patches for specific games. Ask before touching the frontend. Commit only when asked: English message, no Co-Authored line, never push.

Working rules:
- this file keeps only the current state: when a state changes, replace the old text, do not stack history;
- do not retest all 23 games after every change: fix the ones not tried yet, document the ones tried, and rerun only the games that depend on what changed;
- temporary debug code is labelled temporary and removed before a commit;
- when asked what is being done, answer short; do not stop to ask between steps of a decided plan;
- never kill the harness with `pkill -f boot_mt`, use `pkill -x`;
- the build that the user runs goes to `builds/` with `zig build --build-file builders/build_desktop.zig -p builds -Doptimize=ReleaseFast` (the default Debug build is huge and slow).

## How to port a service
1. Find the Eden files under `mirror/src/core/hle/service/<name>/` (`.cpp` and `.h`) and everything they use (result codes, types, shared memory formats, kernel objects).
2. Translate the command table whole: every command id and name, the request and response layout, the validation order and the result codes. A command no game uses today is still ported.
3. Translate the data structures with the same layout and sizes; check them against the `static_assert`s in the Eden headers.
4. Do not test against our emulator while translating; test after the service is complete.
5. After it is complete, run the games that failed because of it and the games that use it, and record the state in the games table.
6. List every deviation in this file. One service per commit.

## Test harness
`src/cores/nintendo-switch/tools/boot.zig` is the headless harness (it uses `while` and is not part of the core, so the code rules do not apply to it) and `tools/runall.sh` runs the games. Setup: `mkdir ~/.cache/switch-harness; cp tools/boot.zig tools/runall.sh ~/.cache/switch-harness/; ln -s <repo>/src/cores/nintendo-switch ~/.cache/switch-harness/core`. Build, after one run of the normal build so that the `vulkan_core.zig` module exists in `builders/.zig-cache`: `zig build-exe -OReleaseSafe -fno-omit-frame-pointer -lc -lvulkan --dep vulkan -Mboot=boot.zig -Mvulkan=<path to vulkan_core.zig> -femit-bin=boot_mt`. Run one game from its own folder: `KEYS=~/.local/share/eden/keys/prod.keys NSP=<game>.nsp JIT=1 CHUNK=20480000 BUDGET=<instructions> boot_mt`. Environment variables: `SHOTS` (frame dumps), `RUNMS`, `SVCN`, `PEEK=<hex>` (print words), `BP_PC`, `IPCTAIL`, `AUDIOSTAT` (frames and peak of the audio output), `HIDDUMP` (npad shared memory), `DRAWCHECK`, `WATCH`.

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


## Broforce after the logo: findings and fixes (2026-12-08, found with the harness, nothing here committed)

The game shows several videos after the Devolver logo in the Eden; we showed black (or white with long runs). What was ruled out by measurement: services (all 152 romfs reads succeed, no unimplemented svc or IPC), kernel/threads (no deadlock, the game keeps drawing), nvdec/vic (the game never opens them), present picking the wrong image, missing texture views, DrawIndexSmall/instanced/inline-index draws (never written by the game).

Fixed, in order of importance:
1. **`FLAG_CONVERTED` was never set** (`vc_runtime.zig` `create_host_image`). Eden sets it in the Vulkan `Image` constructor (`vk_texture_cache.cpp:1941-1958`) for ASTC when the device has no ASTC and for BCn when the device has no BCn. Without it the raw ASTC blocks were uploaded as RGBA8 pixels: every ASTC texture was garbage (striped). This is the corruption that hits many games. Deviation: Eden's default is the GPU ASTC decoder (`ASTCDecoderPass`, `astc_decoder.comp`, `AcceleratedUpload`); not ported, we use the CPU path (Eden's CPU decode mode: `Converted | CostlyLoad`, `convert_image`).
2. **ASTC dual-plane channel** (`astc.zig`): Eden's loop uses the order A,R,G,B so `(planeIdx + 1) & 3 == c`; ours iterates R,G,B,A and copied the expression, so the second weight plane went to the wrong channel (alpha of ~1% of the pixels was inverted). Now `plane == ch`. Verified: the whole 2048x2048 Broforce atlas decodes with 0 differing pixels against Eden's `astc.cpp` (compiled stand-alone with shims for boost and the thread worker).
3. **Shader control flow** (`control_flow.zig`): branch targets (`BRA`, `JMP`, absolute and relative) were not passed through the `Location` alignment of Eden (`location.h`, `Align()`), so a 512-word fragment shader failed analysis and was replaced by an empty module.
4. **`ISET` (reg, cbuf, imm)** ported from `integer_compare_and_set.cpp` (`translate.zig`). Not ported: the `X` form and `.CC` (still reported as unsupported). All Broforce shaders now translate (`unsupported=0`).
5. **Shader program size** (`render.zig`): the shader code was read as a fixed 4 KB. Deviation from Eden, which reads instructions on demand through `Environment::ReadInstruction`: we read up to 64 KB (stopping where the guest memory ends).

Still open (Broforce): the scene render target (1920x1080, before the post-processing chain 1920 > 1280 > 640 > 320) is entirely black after present ~1500 even with the textures fixed; the atlas that feeds it decodes correctly, so the cause is in the scene draws themselves (state, blend, vertex data) and has not been found. Other things noticed: `convert_image` zero-fills every non-ASTC converted format (BCn conversion not implemented; only matters on devices without BCn); the NVIDIA desktop here has no ASTC.

Harness note: runs are not deterministic in time. The same present index can show a different picture in two runs; 36e9 instructions reach ~present 2000, 150e9 reach ~7000.

## Display: frames follow the vsync (2026-12-07)

Before: `QueueBuffer` composed the frame immediately and freed the previous front buffer, `DequeueBuffer` never blocked and the buffer event stayed signaled, so the game ran unthrottled (13-25 frames per 16.7 ms of guest time, 829k binder transactions in 5 s) and we rendered all of them. In the frontend a core frame took 20-60 ms with stalls of 0.6-3 s.

Now (as nvnflinger does): `QueueBuffer` only marks the slot QUEUED (`vi.zig`); every 320000 ticks `periodic()` in `services.zig` calls `vi.on_vsync()`, which composes the oldest queued buffer, frees the previous front buffer and signals the buffer event. `DequeueBuffer` with no free slot clears the buffer event and returns WOULD_BLOCK, so the game waits for the next vsync. `idle()` also wakes at the next present when a buffer is queued.

Result (Broforce, frontend, ReleaseFast): ~5 ms per core frame, max ~15 ms in steady state, one game frame per core frame, 656 binder transactions in 5 s instead of 829k. The user reports a large FPS improvement.

## am service (2026-12-07)

Ported from `service/am` (files `am.zig`, `am_applet.zig`, `am_storage.zig`, `am_lifecycle.zig`, `am_frontend.zig`, `service_event.zig`): `appletOE`, `IApplicationProxy` (all 9 commands), `ICommonStateGetter`, `ISelfController`, `IWindowController`, `IAudioController`, `IDisplayController`, `IProcessWindingController`, `ILibraryAppletCreator`, `IApplicationFunctions`, `IDebugFunctions` (empty table, like Eden), `ILockAccessor`, `IStorage`, `IStorageAccessor`, `ITransferStorageAccessor`, `ILibraryAppletAccessor`, `LifecycleManager` (messages by priority, focus, activity, suspension), `Applet` (all fields and its 12 persistent events; a handle request returns a new handle on the same event), `AppletDataBroker` (4 channels), the window system update (visibility, activity state, suspension of the application process, z order, pruning of terminated applets, system exit when none is left), launch parameters (user channel, preselected user 0x88 bytes), library applet storages (buffer, transfer memory, handle).

Deviations:
- No threads: `EventObserver` does not exist; `WindowSystem::Update` runs synchronously from every state change (`am_applet.update`) and from the process termination hook in `kernel.zig`.
- Not ported because they are only reachable by system applets (we run none): `appletAE` and its proxies (`ISystemAppletProxy`, `ILibraryAppletProxy`, `IOverlayAppletProxy`, `IHomeMenuFunctions`, `IOverlayFunctions`, `IGlobalStateController`, `IApplicationCreator`, `IApplicationAccessor`, `ICradleFirmwareUpdater`, `IAppletCommonFunctions`), `ILibraryAppletSelfAccessor`, guest library applets (`CreateGuestApplet`), the overlay applet, `ButtonPoller`.
- Library applets are Eden's frontend (HLE) applets with the default (headless) backends: Controller (answers success, one player, id 0), Error (answers an empty 0x1000 storage), ProfileSelect (answers the default user), NetConnect (never completes, like Eden's), Auth (PIN always correct), PhotoViewer, and the StubApplet for every other id. Not ported yet because they depend on services that come later: SoftwareKeyboard, MiiEdit, Cabinet, WebBrowser (they run as StubApplet).
- Process winding: `WindAndDoReserved` terminates the application like Eden, but the process cannot be restarted (`ReinitializeProcess` is missing), so a game that winds ends. `ExecuteProgram` and `CreateApplicationAndRequestToStart` also end the process (no program relaunch).
- Display layers: `DisplayLayerManager` keeps its state and calls `vi.layer_*` (a layer table with id, visibility, blending, z index and stack mask); the composer ignores all of it until the `vi` port. Shared buffers (`IsSystemBufferSharingEnabled` for non-application applets) only allocate a layer, the capture buffers are not implemented.
- HID: `EnableAppletToGetInput` is not forwarded (comes with the `hid` port). `GetOperationMode` and the display resolution follow `docked_mode` (true, so 1920x1080, as Eden's default).
- `IApplicationFunctions`: `EnsureSaveData`, `GetSaveDataSize`, `ExtendSaveData`, `GetCacheStorageMax`, `GetDisplayVersion` (always "1.0.0"), `GetDesiredLanguage` (en-US), `GetPseudoDeviceId` (constant) do not read the file system, NACP or `ns` yet; they change with the `fsp-srv`, `ns` and `set` ports. `IAudioController` volumes are global, not per object. `PushToGeneralChannel` stores the data but nothing reads it.
- Storage transfer memory: the storage copies the guest address and size at creation; it does not keep the kernel object alive (a handle storage returns a handle only while the original transfer memory is alive).

## acc service (2026-12-07)

Ported from `service/acc` (`acc.zig`, `acc_jpeg.zig`; shared IPC helpers in `service_util.zig`): the `acc:u0`, `acc:u1`, `acc:su` tables, `acc:aa`/`acc:e`/`acc:e:u1`/`acc:e:u2`/`dauth:0` (empty tables, as in Eden), `IProfile`, `IProfileEditor` (Store, StoreWithImage), `IManagerForApplication`, `IManagerForSystemService`, `IAdministrator`, `IAsyncContext`, `ProfileManager` (8 slots, open/close, stored opened users, user position, removal with the stable partition, the Eden `user_count` quirk), the 5099 byte backup avatar returned by `LoadImage`/`GetImageSize`.

Deviations: no `profiles.dat` (the user list lives in memory, one default user named "Eden" with the uuid 1:0 instead of a random one, so existing saves keep their path); `StoreWithImage` does not write the avatar file and `LoadImage` always returns the backup avatar; `InitializeApplicationInfoBase` does not query the ARP manager (always valid); `IsUserAccountSwitchLocked` returns false (no NACP); `StoreSaveDataThumbnail` validates and drops the thumbnail; `EnsureIdTokenCacheAsync` returns a completed `IAsyncContext`; the `Account` frontend settings (`current_user`) do not exist, user 0 is the current user.

## set service (2026-12-07)

Ported from `service/set` (`set.zig`, `set_sys.zig`, `set_keymaps.bin`): `set` (all 12 commands, the 14 key code maps extracted from Eden's `key_code_map.h`), `set:cal` and `set:fd` (empty tables, as in Eden), `set:sys` (every command of Eden's table: firmware 23.0.0 version block, account/notification/tv/sleep/initial-launch settings, audio output modes, eula and account notification arrays, settings items from `GetSettings()`, battery lot and serial number with the 3DS CRC, home menu scheme, rebootless version).

Deviations: settings live in memory (no `settings.dat` files under `system/save/8000000000000050..54`); each field is a byte slot with Eden's default instead of the packed `SystemSettings` struct; language index 1 (EN_US) and region 1 (USA) are fixed since there is no frontend `Settings`; `GetFirmwareVersion` does not read the system data archive 0x0100000000000809, it always answers the synthesized version block Eden uses without firmware; `SetDeviceNickName` is ignored (name is "Eden"); `GetMiiAuthorId` returns a fixed uuid.

## time service (2026-12-07)

Ported from `psc/time` and `glue/time` (`time.zig`): `time:u`, `time:a`, `time:r` (glue static service) and `time:s` (psc static service, so 50/51/102 answer NotImplemented there as in Eden), `ISystemClock` (user, network, local, ephemeral), `ISteadyClock`, `ITimeZoneService` (glue and psc variants), the real time shared memory (lock-free atomic layout: steady time point, local/network contexts, automatic correction, continuous adjustment) filled at boot as `TimeManager` does, the steady clock core with test/internal offsets and cached monotonic time, the local/network/user/ephemeral clock cores with context writers, user clock automatic correction, clock snapshots (400/401/500/501), the context writers persisting into `set:sys` fields, the real RTC (host wall clock) as in Eden.

Deviations: no time worker threads (alarms, RTC refresh every 5 minutes, file timestamps to FS are not done; the clocks are computed from ticks and contexts are updated synchronously); `time:m`, `time:sm`, `time:p` and alarms are not registered; time zone database not ported: the only location is `UTC` (count 1), every rule is treated as UTC, `LoadTimeZoneRule` returns a zeroed rule, rule version is the fixed string `2024a`, `SetDeviceLocationNameWithTimeZoneRule`/`ParseTimeZoneBinary` accept any TZif magic and keep UTC; per-core operation events are one event per clock kind instead of one per object.

## nvdrv service (2026-12-07)

Ported from Eden: the interface (Open, Ioctl, Close, Initialize, QueryEvent, Ioctl2, Ioctl3, NotInitialized before Initialize, FileOperationFailed for unknown paths), the module (devices opened by path, fds from 1), the nvmap core (handle ids from 4 step 4, Create/FromId/Alloc/Free/Param/GetId, duplicates and pins), the syncpoint manager (192 syncpoints, vblank 26/27, VIC/NvDec/NvJpg reserved, min/max, HasSyncpointExpired, fences), nvhost-ctrl (events with the Eden state machine, EventWait/EventWaitAsync, Register/Unregister/UnregisterBatch, ClearEventWait, QueryEvent by syncpoint and slot), nvhost-ctrl-gpu (characteristics, TPC masks, ZCull, ZBC tables, GPU time), nvhost-as-gpu (flat allocators, allocations, mappings, MapBufferEx, UnmapBuffer, Remap, GetVARegions), nvhost-gpu (channel syncpoint, AllocGPFIFOEx/2, SubmitGPFIFO with the wait and increment command lists, contexts, priority, timeslice, events), nvhost-nvdec/vic (Submit increments the syncpoints, MapBuffer, clock rate), nvhost-nvjpg.

Deviations:
- The SMMU/device address space is the identity: a pinned handle returns its CPU address.
- The GPU thread is the latency queue (GPU_LATENCY ticks): GPFIFO entries and the inline wait/increment command lists run in submit order when due. Syncpoint Acquire is a no-op, as in Eden's puller.
- NvDec/VIC do not decode: Submit only increments the requested syncpoints when the job runs.
- nvdisp_disp0 has no ioctls (as in Eden); the composition is still done by vi.zig.
- One session for all clients; the session is never closed. nvdrv:a, nvdrv:s share the same interface; nvdrv:t, nvmemp, nvgem and nvdbg:d are not registered yet.
- The GPU address space is one global translation table per address space (4096 mappings); gpu.zig reads the bound one.
- GetStatus, SetAruid, DumpGraphicsMemoryInfo, SetGraphicsFirmwareMemoryMarginEnabled answer success without state.

## Render targets: recycling and formats (2026-12-07)

The renderer kept at most 48 render targets forever, so after 48 different targets every new draw was skipped (Enter the Gungeon menu wallpaper stayed black, 2493 draws skipped). Targets are now 128 slots with least-recently-used recycling (the GPU is drained before an image is destroyed), and the render target formats of Maxwell (float 16/32, 16-bit unorm/snorm, 10-bit, R11G11B10, 8-bit and 16-bit one and two channel) are mapped to Vulkan formats instead of falling back to RGBA8. A recycled target loses its contents (not written back to guest memory).

Known black screens that are not fixed: Dead Cells (renders with the compute engine, not executed), One Piece III (only the copy engine), Zelda XVIII (render target not found), Cult of the Lamb opens nvdec (no video decoder).

## audren GetWorkBufferSize (2026-12-07)

Dead Cells, Shovel Knight and One Piece IV terminated at start with Kernel InvalidSize (0xca01): they pass the value returned by `audren:u` `GetWorkBufferSize` straight to `CreateTransferMemory`, and our value was not page aligned. Eden returns `AlignUp(size, 0x1000)` (`System::GetWorkBufferSize`). Fixed by aligning our result.

Deviation still open: the size itself is an invented formula (`0x40000 + voices*0x2000 + ...`) in `services.zig`, not Eden's `System::GetWorkBufferSize` (MixInfo/VoiceInfo/splitter/effect/performance/command buffer sizes). It has to be replaced by the exact port, because `Initialize` rejects a transfer memory smaller than Eden's value.

After the fix: Dead Cells, One Piece IV and Shovel Knight run and present frames. Still terminating early with `SetTerminateResult`: Hades (0x2a2), Hades II (0x1), Hollow Knight II (0x217202), One Piece III (0x4e269).

## Shader audit vs Eden (2026-12-07): "done" in the older notes was too generous

Counted against `mirror/src/shader_recompiler` (glsl/glasm backends excluded, not needed):

| Area | Eden lines | Ours | Verdict |
|---|---|---|---|
| frontend/maxwell (decode, control flow, translate/impl 92 files) | 13175 | maxwell.zig 577, control_flow.zig 538, translate.zig 1026 | not faithful: instruction impls are condensed into one file |
| frontend/ir (IR, emitter, opcodes, program, structured control flow) | 6025 | ir.zig 350, ir_emitter.zig 201, ir_opcodes.zig 1108, structured.zig 656 | partial |
| ir_opt (19 passes) | 5934 | passes.zig 448 | only ssa_rewrite, identity_removal, constant_propagation (partial), dead_code exist |
| backend/spirv | 8035 | spirv.zig 714 | partial |

Missing passes: collect_shader_info, conditional_barrier, dual_vertex, geometry_compaction, lower_fp16_to_fp32, lower_fp64_to_fp32, lower_int64_to_int32, rescaling, texture_pass, verification (global_memory_to_storage_buffer, layer, position and vendor_workaround are ported, see below).
Rule (user, 2026-12-07): fewer lines than Eden is fine, but every feature (pass, instruction, opcode, path) must exist; the table above is a hint, the feature list is the measure.
Next step for shaders: file by file comparison (each translate/impl/*.cpp against its Zig counterpart, each pass, each spirv emit_*.cpp), then rewrite as a one to one port, same file names, with this table updated.

## video_core integration state (2026-12-07)

New files: `vc_maxwell_to_vk.zig` (PixelFormat -> VkFormat table, all 112 formats), `vc_device_formats.zig` (GetSupportedFormat with Eden's alternatives, ASTC/BCn/ETC2 transcode choice, SurfaceFormat), `vc_vk_texture.zig` (Vulkan Image/ImageView creation with Eden's swizzle rules, staging upload/download, CopyImage; images live in GENERAL layout like Eden), `vc_runtime.zig` (Hooks glue: GPU address space through nvdrv, guest memory, write watch, re-entrant mutex like TextureCache::mutex).
Texture cache additions: FindRenderTargetView, FindColorBuffer, FindDepthBuffer, PrepareImageView, IsValidEntry, VisitImageView by TIC words, TryFindFramebufferImageView.
`render.zig` uses the new cache by default (`use_cache`, `VC=0` selects the old path): color target 0, textures and present go through it; the old Target/Texture path stays only as a fallback. Verified in the harness: Sally Face identical, Enter the Gungeon menu complete (text and buttons), Hollow Knight and Cuphead equal or better, depth/stencil bound for color target 0.
Deviations / not done yet (all must be ported):
- render targets 1..7 are bound by draw (rt_control.count, per-attachment blend and color mask like FixedPipelineState); depth-only passes (no color target) are not drawn; depth bounds, line width, logic op, alpha to coverage and depth clamp are not applied (viewport, scissor, cull mode, front face, polygon mode, depth bias and blend constants now follow vk_rasterizer.cpp / vk_graphics_pipeline.cpp but are baked into the pipeline key instead of dynamic state; only viewport and scissor 0, no NV viewport swizzle, no resolution scaling); depth/stencil bound for target 0 with test, write, compare and stencil state baked into the pipeline (Eden uses dynamic state)
- BlitImage (needs the Fermi2D engine), MSAA resolve (copy_image_convert and ReinterpretImage are ported, see Textures)
- samplers still created by render.zig (sampler_for), not the Eden Sampler class; only the 2D view of a texture is bound (shaders declare 2D samplers only)
- GPU page table lookups use nvdrv.gpu_to_cpu (linear scan), Eden has a page table
- write watch is one shot per 4K page and re-armed by TrackImage; Eden counts cached pages
- async downloads, DMA images, accelerated ASTC decode on the GPU (CPU decode is used), BC6H/BCn decode when the host lacks BCn

### Texture types in shaders (2026-12-07)
TXQ (dimension mode, type assumed 2D because Eden reads it from the TIC in texture_pass), TMML, TLD4/TLD4_b (no AOFI/PTP) are translated too. TLD/TLD_b (texel fetch, OpImageFetch via OpImage) are translated for all types except AOFI, multisample and clamp. TEX/TEX_b now translate 1D, array 1D, 2D, array 2D, 3D, cube and array cube (texture_fetch.cpp MakeCoords), depth compare (DC, `image_sample_dref_*`) and bias (LB). SPIR-V declares one image type per dimension/depth/arrayed (DefineTextures) and the render binds the matching view slot. Still missing: AOFI offsets, LC (lod clamp), sparse predicates, TEXS/TLD/TLD4/TXQ/TMML/TXD forms other than 2D, ARRAY_3D (not implemented in Eden either).

### Samplers and TEXS (2026-12-07)
`sampler_for` now follows Eden's Sampler::Sampler from the guest TSC: filters, mipmap mode with lod clamp (None → maxLod 0.25), wrap modes with Clamp by mag filter, lod bias, depth compare, anisotropy as requested by the guest (no extra anisotropy, raw video), border color through ConvertBorderColor. Deviations: no VK_EXT_custom_border_color, no sampler reduction (minmax), no per-view variants (force_nearest for integer formats, sRGB border). TEXS translates all 14 encodings with F16/F32 stores. The desktop device enables imageCubeArray and samplerAnisotropy.

### Global memory to storage buffers (2026-12-07)
LDG/STG (load_store_memory.cpp) are translated and `global_memory_pass.zig` ports global_memory_to_storage_buffer_pass.cpp (NVN bias, low address tracking, StorageOffset). SPIR-V declares storage buffers (BufferBlock in Uniform because the module is SPIR-V 1.0, binding 64 + index) with 8/16/32/64/128-bit loads and stores and the 32-bit integer atomics. The render binds each buffer from the guest address and size stored in the constant buffer, copies it into the ring and, when the shader writes it, waits for the GPU and writes the range back to guest memory.
Deviations: no buffer cache (buffers are copied per draw, writes are synchronous), no fallback to real global memory when tracking fails (the instruction is counted as unsupported), ATOM/RED only for 32-bit integers (64-bit, float and SAFEADD are not translated), only vertex and fragment stages.

### Buffer cache port (2026-12-07, core done, not connected)
Done: `vc_memory_tracker.zig` (word_manager.h, memory_tracker_base.h), `vc_buffer_base.zig`, `vc_range_sets.zig`, and `vc_buffer_cache.zig` (buffer_cache.h: GC, TickFrame, CPU writes, DMA copy/clear, ObtainBuffer, async downloads, all graphics/compute binding state, FindBuffer/ResolveOverlaps/JoinOverlap/CreateBuffer, SynchronizeBuffer, InlineMemory, DeleteBuffer) with a fake-runtime test. The runtime and guest state are reached through the `Hooks` table. Deviations: single channel, page table is a hash map (guest addresses are not limited to 34 bits), no multi-range sparse storage, no Dirty-flag filtering of vertex buffer binds, `mark_usage` is a no-op (no usage tracker yet), `virtual_range_cache` not ported. Next: the Vulkan buffer runtime (vk_buffer_cache.cpp: staging, copy/clear, quad index, uint8 pass, texel buffer views) implementing `Hooks`, then replace the per-draw copies of uniform, vertex, index and storage buffers in render.zig and drop the synchronous SSBO write-back.

### Position pass
`position_pass.zig` ports position_pass.cpp: with `viewport_scale_offset_enabled == 0` the VertexB position X/Y are rewritten to `x * (2 / width) - 1` using the `render_area` push constant (vec4, surface clip size, vertex stage, offset 0), declared in SPIR-V only when used. Deviation: the shader cache key includes the viewport transform flag only for vertex shaders; the push range is always declared in the pipeline layout (vertex stage, 16 bytes).

### Layer, ViewportIndex and PointSize outputs
Vertex shader stores to Layer (25), ViewportIndex (26) and PointSize (27) are emitted as builtins (Layer/ViewportIndex as bitcast uint with `SPV_EXT_shader_viewport_index_layer`, enabled by the new device feature bit `FEATURE_SHADER_LAYER`, set when Vulkan 1.2 `shaderOutputLayer` and `shaderOutputViewportIndex` exist). Deviation: layer_pass.cpp (geometry shader emulation for devices without the feature) is not ported; without the feature the store is dropped and counted as unsupported.

### Vendor workaround
`vendor_workaround_pass.zig` ports the NVIDIA byte swap IAdd32 to BitwiseOr32 rewrite. `HasBrokenPattern` (shuffle on fragment position) is not ported because shuffles are not translated yet.

### Rasterizer state and register defaults
- `initialize_defaults` in gpu.zig now ports Maxwell3D::InitializeRegisterDefaults (rasterize_enable, MRT enable, framebuffer sRGB, line widths, polygon modes, stencil, depth func, cull face, point size, viewport depth range and swizzle, constant vertex attributes). Constant vertex attributes (bit 6) are skipped when building the vertex layout, like Eden's `attribute.enabled`.
- Graphics pipelines now bake depth clamp (MaxwellDepthClampClip without VK_EXT_depth_clip_enable), rasterizer discard, depth bounds enable, logic op, primitive restart (strip topologies only), alpha to coverage (only when RT0 is written); line width and depth bounds are dynamic state. Device features are enabled only when supported (`FEATURE_*` bits in gpu.zig/vk.zig).
- Deviations: no extended dynamic state, no depth clip enable, provoking vertex, conservative raster, line rasterization or alpha-to-one extensions; the state is baked into the pipeline key instead of Eden's FixedPipelineState hash.

### Sampler variants
`sampler_for` now follows two of Eden's Sampler variants: `force_nearest` for integer pixel formats (filters and anisotropy off) and the Min/Max reduction filter through `VkSamplerReductionModeCreateInfo` (device feature `FEATURE_SAMPLER_MINMAX`, dropped for integer views). Still missing: custom border colors (VK_EXT_custom_border_color, the enum approximation stays), sRGB border color, reduced anisotropy for views that do not support it, the `Settings` anisotropy modes.

## Textures: BlitImageHelper, ReinterpretImage, ConvertImage (needs in-game testing)

Ported from `blit_image.cpp` and `vk_texture_cache.cpp`; compiled but **not yet tested in a game**.

- `vc_blit_image.zig`: full screen triangle passes using Eden's own GLSL host shaders compiled to `host_shaders/*.spv` (glslangValidator, spirv1.3, `-DUseUniformBlock=1`). Pipelines use dynamic rendering instead of render passes. Done: BlitColor, BlitDepth, ClearColor, ClearDepthStencil, and the conversions D↔R16/R32, D32F↔ABGR8, D24S8↔ABGR8, ABGR8→D32F/D24S8.
- `vc_vk_texture.zig`: `ReinterpretImage` (copy through a temporary buffer), `ShouldReinterpret`, `copy_image` goes through it when BytesPerBlock differs, `copy_image_convert` (replaces the empty stub in `vc_runtime.zig`). Images are created MUTABLE_FORMAT | EXTENDED_USAGE.
- Deviations / missing:
  - VK_EXT_shader_stencil_export is not enabled, so `ShouldReinterpret` sends depth/stencil copies through ReinterpretImage and ABGR8→D24S8 is skipped.
  - Not ported yet: BlitImage entry point wiring (Fermi2D), MSAA (CopyMSAA, BlitColorMSAA, ResolveDepthStencil, BlitDepthStencil), D16/R16 and R32 converters via specialised shaders, DMA images, async downloads, sampler gaps (custom border color, sRGB border, reduced anisotropy).
  - Descriptor pool and temporary views are released in `finish()`.
- To test: games that copy between color and depth (bloom/post effects), and any texture with a mismatched format copy.

## Audio
Audio: `audio.zig` is the output (48 kHz stereo i16 ring driven by guest ticks, 400 ticks per sample, handed to the frontend by `core_get_audio`). `audout` plays PCM16 buffers through it (a buffer is copied at append, released at its end tick; deviations: one stream only, the stream plays even when stopped, PCM16 only). `audren.zig` is the renderer ported from `audio_core/renderer`: the info updater with Eden's layouts and result sizes (behavior, memory pools, voice channel resources, voices v1/v2, effects v1/v2, mixes with the dirty-only format, device sinks, performance, error info, render info), voice decode (PCM16, float, ADPCM) with the three Eden resamplers (tables in `audren_tables.zig`, extracted from `resample.cpp`) and fixed point math, biquad (fixed, float, multitap), volume ramp, mix ramp, depop, mixes, final mix volume, device sink with the 6 to 2 downmix. Deviations: one renderer session only; the CPU and DSP voice states are one array; no command list, the frame is rendered inside `RequestUpdate` (one frame per update, event period follows `sample_count / sample_rate`); effects: only BufferMixer and BiquadFilter are applied, Aux, Delay, Reverb, I3dl2Reverb, LightLimiter, Capture and Compressor are tracked and reported but not processed; the splitter is skipped (its input is consumed by size, voices and mixes routed through a splitter stay silent); circular buffer sinks are ignored; the performance buffer and error list are always empty; a renderer rate other than 48 kHz is upsampled linearly; only the first device sink reaches the output; memory pools never report 'in use'; `GetWorkBufferSize` is an invented formula (see the audren section). Checked in the harness: Shovel Knight, Hollow Knight, Sally Face and Enter the Gungeon give non-zero samples (not listened to); Dead Cells, One Piece IV and Kingdom Two Crowns give silence in the first minutes.

## What is missing (2026-12-08, the only list of open work; the user is away, everything below is compiled but NOT tested in a game)
Status of the last session: builds/ was rebuilt with ReleaseFast after the commit "blit image helper". Nothing from the sections Buffer cache, Position pass, Layer/ViewportIndex/PointSize, Vendor workaround, Rasterizer state, Sampler variants and Textures was run in the real app; only the headless harness (sally-face, hollow-knight, cuphead, broforce) was run before the blit helper. First thing to do when testing: play Broforce, Cuphead, Hollow Knight and one game with bloom, and report black screens, wrong colors or crashes.

Video, in order:
1. Textures: cache-level BlitImage / GetBlitImages (needs the Fermi2D engine), MSAA (CopyMSAA, BlitColorMSAA, ResolveDepthStencil, BlitDepthStencil, MSAA conversions), enabling VK_EXT_shader_stencil_export (then ABGR8 to D24S8 works and depth/stencil no longer goes through ReinterpretImage), DMA images (FindDMAImage, DownloadImageIntoBuffer, UpdateImagesFromBuffer), async flushes (CommitAsyncFlushes, PopAsyncFlushes, GetFlushArea, QueuePreemptiveDownload), IsFullClear, CheckFeedbackLoop, resolution scaling, sparse textures, async decode; sampler gaps (custom border color, sRGB border, reduced anisotropy).
2. Buffer cache: the Vulkan runtime (vk_buffer_cache.cpp), connect it to render.zig, drop the per-draw buffer copies and the synchronous SSBO write-back; usage tracker and virtual_range_cache.
3. Shaders: forms TXD, TLD4/TLDS offsets, TLDS multisample, LC, sparse predicates, AOFI, TXQ type from the TIC; passes listed in the shader audit; real global memory fallback; storage atomics (64-bit, float, SAFEADD); SPIR-V backend features; stages other than vertex and fragment.
4. Pipeline state: extended dynamic state, provoking vertex, depth clip enable, conservative raster, pipeline cache, depth-only passes, render targets 1..7 audit, base instance and instance count (r[0x50E]).
5. Engines: compute (Kepler/Maxwell compute), Maxwell DMA copy, Fermi2D, nvdec/vic decode.
Known game problems, video side: Dead Cells (0 draws, needs compute), One Piece III (only the copy engine), Zelda XVIII (render target not found), Cult of the Lamb (opens nvdec), Ubisoft intro corruption.
Known game problems, other: Mario Galaxy 1/2 (guest CPU undefined instruction after an assert), South Park (thread stuck), Hades (null vtable call), Hades II (control IPC 0xf601), Hollow Knight II (FS error 4281), Katana ZERO (time wait), Zelda XIX (read fault after audren), Cult of the Lamb (scheduler lock list overflow).

Then services (video first, decision 2026-12-07): port every service of Eden whole and in order of use: `fsp-srv` (only a few commands), `vi`, `nifm`, `ssl`, `friend`, `pctl`, `ns`, the rest of the table; `audren` GetWorkBufferSize exact port, effects and splitter; BKTR (updates and DLC); sockets. `hid` is accepted as it is (user decision), input works in Cuphead.

Housekeeping: the core shell and old cleanup items of the early plan are done or obsolete; harness build command and run script are in "Test harness"; builds go to builds/ with -Doptimize=ReleaseFast.

