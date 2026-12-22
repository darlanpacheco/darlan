# Nintendo Switch core (Eden C++)
`src/cores/nintendo-switch` is the original Eden (a yuzu fork, GPL-3.0) compiled with `zig c++`. This is a decision of the
project owner and an exception to "everything is written in Zig" in `INFRASTRUCTURE.md`. `mirror/` holds the clean Eden
and is never edited. `src/cores/nintendo-switch-old` is the earlier Zig hand port, kept only as a reference; its state is
not documented here.

Source of Eden
```
repository    https://git.eden-emu.dev/eden-emu/eden
commit        1cd2ecd562c5679c3220129259b64d3f38b862cf
date          2026-11-24
```

## Layout
```
audio_core, common, core, hid_core, input_common, network, shader_recompiler, video_core, dynarmic
                          Eden's .cpp files in Eden's own folders (no headers, no CMake, no externals); the eden/src level is gone
eden_core/                glue.cpp, the frontend side of the core
core.zig                  exports the core_* ABI and calls the eden_* functions of glue.cpp
sources.zon               every .c and .cpp file in flag groups and the system libraries; the Zig build script reads it
cpu/<arch>/               code of one host architecture: x86_64 (built), arm64 and riscv64 (kept, not built; loongarch64 deleted):
                          dynarmic/backend/ (the JIT backends), dynarmic/spin_lock_*.cpp, common/rdtsc.cpp, core/nce/ (ARM64 NCE)
shaders/                  the GLSL of the compatibility passes (convert, blit, astc, unswizzle, clear, queries); the compiled
                          SPIR-V headers are in include/nintendo-switch/generated/video_core/host_shaders
../../include/nintendo-switch/src/   every header of the core, same relative paths as the core folder (common/x.h is include/nintendo-switch/src/common/x.h)
../../libs/nintendo-switch/      sources of bc_decoder, demangle, glad, stb and tz; their headers are in include/nintendo-switch/<lib>
```
The core folder holds only `.c`, `.cpp`, `.zig`, `shaders/` and `sources.zon`.

## Build
`zig build --build-file builders/build_desktop.zig --prefix builds -Doptimize=fast -Dcore=nintendo-switch`, run with
`TMPDIR=$HOME/.cache/zig-tmp` (the `/tmp` tmpfs fills up). The first build takes about 20 minutes: the core is one
`build-lib` step and every file is compiled again when the build graph changes. The build graph is cached, so after
changing `sources.zon` delete `builders/.zig-cache/h` and `builders/.zig-cache/args`, otherwise the build uses the old
file list. There is no CMake any more.

## State (2026-12-17)
Broforce, Cuphead, Katana ZERO and South Park II boot with the old software video (CPU readback, 1920x1080 times the resolution
scale, XRGB; about 45 new pictures per second while the guest ran at 56 to 59 fps). The Vulkan video mode that replaces the
readback is written and runs by hand, but fails under Arcadia: see "Vulkan mode" and its "Open bug". The audio, the save and
`prod.keys` go through the frontend (below). Input works. The build is `zig build` with no CMake; the core folder holds only `.cpp`, `.zig`,
`sources.zon` and `shaders/`, the headers are in `src/include/nintendo-switch`, and the frontend does every picture effect
(FSR, FXAA and the scaling filters of Eden are deleted; FSR is Eden's own shader in the frontend).

## How the core follows the frontend
- Keys: `prod.keys` comes from the frontend (`core_get_system` names it, `core_set_system` gives the bytes, the core copies
  them and writes `cache/nintendo-switch/keys/prod.keys`). `title.keys` is still read by the core from
  `~/.config/frontend/system/nintendo-switch` and copied to `cache/nintendo-switch/keys`.
- Firmware: `system/nintendo-switch/Firmware*.zip` is extracted once into
  `cache/nintendo-switch/nand/system/Contents/registered` (marker `firmware.txt`, a stamp of name and size).
- Eden's app directory is `~/.config/frontend/cache/nintendo-switch`.
- Game: the bytes the frontend passes are read straight from memory through a `MemoryFilesystem` (path
  `memory:game.nsp`), nothing is copied.
- Players: up to 8 controllers, connected by `core_set_players`. Deviation in `core/frontend/applets/controller.cpp`: the
  default controller applet keeps as many players as are plugged in (within the game's limits), where Eden's keeps the
  game's minimum.
- Input: Eden's virtual gamepad, mapped to the core API button mask (A, B, Select, Start, D-pad, R, L, X, Y, L2, R2, L3,
  R3, the left stick, and the right stick through the optional `core_set_stick_right`; the stick-derived D-pad bits are
  dropped while the stick is pushed, so menus do not move two steps).
- Audio: a `FrontendSink` (`audio_core/sink/frontend_sink.h`) replaces Eden's null sink. Its streams keep Eden's queue and
  downmix; every `core_get_audio` pulls 800 frames of stereo signed 16-bit at 48000 Hz and mixes the playing streams.
- Save: `core_load` receives the save and `core_get_save` returns it, as one block of bytes until the frontend has `FILE`
  sections. The block holds every file under `cache/nintendo-switch/nand/user/save` and `nand/system/save` (the game's
  saves and the user profile), each as name size, name, data size, data. `core_get_save` rescans the folders once a second
  and reports a change when a file's name, size or time changed.
- Options: resolution scale 1 to 8 maps to Eden's 1X..8X; anisotropic 1 (off), 2, 4, 8, 16 maps to Default, X2, X4, X8,
  X16.

## Raw video
`apply_raw_settings()` in glue.cpp fixes the Eden settings on every load: nearest-neighbor filter (no FSR, no bilinear),
no anti-aliasing, no post shader chain, 16:9, docked mode (1080p; handheld is not offered). Samplers: every sampler
without depth compare uses nearest min/mag/mip filtering at mip level 0 (`Sampler` variants in
`video_core/renderer_vulkan/vk_texture_cache.cpp`). Eden samples with the game's own filter, usually bilinear, which smooths
pixel art. The environment variable `EDEN_LINEAR_FILTER` (any value) restores Eden's behavior. 3D games look grainier.
Pixel scale: the games scale their art by fractions (Broforce's Devolver logo is about 6.75x, so blocks are 6 or 7 px);
that comes from the game, not from the core.

## Deviations from Eden
- `jacinth` and `hydrocarbon` (C++20 modules zig cannot compile) are removed from the CMake files.
- `core/reporter.cpp`, `core/launch_timestamp_cache.cpp` and `common/net/net.cpp` are minimal stand-ins (no crash
  reports, no JSON, no network).
- Vulkan: since 2026-12-17 Eden creates no instance, device, surface, swapchain or window. It renders with the frontend's
  device and queue (see "Vulkan mode"). `vulkan_instance`, `vulkan_library`, `vulkan_surface`, `vulkan_debug_callback`,
  `vk_swapchain`, `vk_turbo_mode` (it created a second device) and the hidden X11 window are deleted; the window is
  `WindowSystemType::Headless`. The `VK_LAYER` and MangoHud workarounds of the old instance are gone with it.
- Nearest sampling at mip 0 (above).
- Audio goes out through the frontend sink instead of Eden's cubeb and SDL sinks. SDL3 is not built or linked: the SDL audio
  sink and the SDL input driver are out of the CMake files (`audio_core`, `input_common`), there is no X11 any more.

## Vulkan mode (2026-12-17, NOT finished: see "Open bug")
Goal: no CPU readback. Before, Eden had its own Vulkan device, copied every frame to the CPU (1920x1080) and the frontend
uploaded it again (about 45 new pictures per second while the guest ran at 56 to 59 fps). Now `core_get_info` says video mode
Vulkan and the core exports `core_get_vulkan_needs`, `core_set_vulkan` and `core_get_vulkan_frame` (`core.zig` and the
`eden_*` functions of `eden_core/glue.cpp`).
- `video_core/vulkan_common/vulkan_external.{cpp,h}` (new): `External` holds the frontend's instance, physical device, device,
  queue (the frontend's second queue, `queue_secondary`) and family. `PrepareNeeds` builds an Eden `Device` in "needs only"
  mode (the constructor returns before `vkCreateDevice`, `External::needs_only`) and gives back its extensions (without
  VK_KHR_swapchain) and the head of its feature chain (`features2`); the frontend creates the device with them.
  `ReleaseNeeds` drops that object when `core_set_vulkan` comes. `WrapExternalInstance` wraps the frontend's instance and
  sets `vkDestroyInstance` to an empty function.
- `Device` (`vulkan_device.cpp`): with `External::device` set it takes the family, wraps the device (`vkDestroyDevice` is an
  empty function), uses the external queue as graphics and present queue, and `vkDeviceWaitIdle` waits only for Eden's queue
  (`vkQueueWaitIdle`). `allocator` is initialized to null (the needs object never creates it).
- `PresentManager` was rewritten with no swapchain: 6 frames of `B8G8R8A8_UNORM`. `Present` submits a barrier
  (GENERAL to SHADER_READ_ONLY_OPTIMAL, waits `render_ready`, signals the frame's `present_done` fence) and keeps the frame as
  `ready`. `GetPublished` (frontend thread, through `core_get_vulkan_frame`) takes `ready` once its fence is signaled; the
  frame before the previous one goes back to the free list, so a frame the frontend may still sample is never reused.
- `RendererVulkan` has no library, instance, surface, swapchain or turbo mode; `macro.h` lost a `[[nodiscard]]` on a void
  function; `vma.h` is now implemented in `video_core/vulkan_common/vma.cpp` (an include of `vma.h` at the top of `glue.cpp`
  made the old `VMA_IMPLEMENTATION` at its end do nothing and the `.so` failed with `undefined symbol: vmaCreateAllocator`).
- glue.cpp needs `#undef Success` after the Vulkan headers (X11 macro).
- Frontend (`platform/desktop/gpu.zig`): the Vulkan check prints the `VkResult`; `create_swapchain` waits for the frontend's
  queue instead of the whole device; the queues are fetched second first, then first (test, see below).

Build steps hit on the way (all fixed): include of `emu_window.h` missing, `Load(VkDevice)` not declared (now `LoadDevice`),
`vkDestroyInstance` null (segfault in `PrepareNeeds`), `allocator` garbage (segfault in `ReleaseNeeds`).

### Test result 2026-12-17 (South Park II, RTX 3050)
- Run by hand (`frontend --core builds/linux/cores/nintendo-switch.so game.nsp`): the guest boots and runs, `core runs` 60 per
  second, `get_frame` 0.00 ms (was 1.7), draw 0.2 ms (was 1.5). Nobody has confirmed yet that the picture is on the screen.
- Run as Arcadia runs it (`mangohud frontend --core ... game`, stdin closed, in `projects/arcadia/frontend.py`): **fails**.
  The guest stops 0.8 to 5 seconds after the start and the frontend gets `VK_ERROR_DEVICE_LOST` (`VkResult -4`) in
  `vkWaitForFences` of `draw`; the process then hangs instead of exiting. 2 of 3, 1 of 3 and 3 of 3 runs stall, always early.
- Without MangoHud 3 of 3 runs are fine (45 s each); with `MANGOHUD_CONFIG=no_display` 3 of 3 are fine. The overlay drawing
  is what makes it fail.
- The kernel log has NVIDIA Xids at those times: 31 (MMU fault of PBDMA, FAULT_PDE VIRT_READ), 69 (class error 0xc797) and
  32 (invalid push buffer): the GPU reads command buffers or semaphores that are invalid or being written. `journalctl -k |
  grep -i xid` shows them.
- The stale Desktop launcher (`~/Desktop/roms/<game> (nintendo-switch)`) names `libnintendo-switch.so`, which does not exist; it is
  a leftover, Arcadia itself uses `cores/<core>.so`.

### Fixed 2026-12-22: stall or DEVICE_LOST under MangoHud
Cause: MangoHud 0.8.4 takes the last graphics queue created (`new_queue_data` in its `src/vulkan.cpp`) and submits its overlay
to it from the thread that presents. The frontend gave that queue (index 1) to the core, so two threads submitted to one queue
without a lock. Fix: in `platform/desktop/gpu.zig` the core takes queue 0 and the frontend queue 1. Test: South Park II as
Arcadia runs it, 3 of 3 runs of 40 s went past 24 s of guest time, no `Xid`, no device loss (before: stopped at 0.8 s). Not
done: a run of several minutes. The history of the bug follows.

### History: DEVICE_LOST when MangoHud draws its overlay
Tried and NOT the cause: `vkDeviceWaitIdle` of Eden (`BlitScreen::WaitIdle`) replaced by a wait of Eden's queue; the two queues
are different handles (checked, count 2); fetching the frontend's queue last instead of first. Best lead, tested at the end of 2026-12-17: the frontend's own
`vkDeviceWaitIdle` in `create_swapchain` (full screen at the start, about 0.8 s) replaced by `vkQueueWaitIdle(queue)`. With it
4 of 4 runs under MangoHud (40 s each) had no `VkResult` error and the guest went on past 8 s like the runs without MangoHud;
before it 2 of 3 stalled at 1 s or less. Not proven yet: 4 runs only, and 2 of them left an Xid 32 in the kernel log at the
moment `timeout` killed the process (it may be the teardown, not the run). The frontend's `create_swapchain` is the same
rule broken the other way round: a full-device wait while the core submits on its own queue. Still to do: 10 runs, a run of
several minutes, a run that is closed from the frontend instead of `timeout`, and a look at the picture itself.
Ideas left, in order: (1) give the frontend a switch to run Eden's draws and the frontend's on one queue to prove it is the
second queue; (2) add `EDEN_NO_PUBLISH` (`GetPublished` returns false) to tell if the fault is Eden's own work or the frontend
sampling Eden's image under the overlay; (3) a validation layer (not installed; `vulkan-validation-layers`); (4) check that
the barrier and fence in `PresentManager::Present` really order Eden's render before the frontend's read across queues.

### Black screen, no sound, GPU at 95% (found 2026-12-21)
Cause: `Reinitialize` in `common/fs/path_util.cpp` overwrote its parameter on the first line (the Android and Windows branches
that used it were cut on 2026-12-09), so `SetAppDirectory` did nothing and Eden used `~/.local/share/eden`: the keys, the
firmware and the NAND of an old Eden install. That folder was recreated empty on 2026-12-19, so `header_key` was missing, the NCA
header key was zero, `EVP_CipherInit_ex2` refused it (XTS with two equal halves), `core_load` returned
`ErrorBadNCAHeader` (loader 12, shown as `eden load result 19` = `ErrorLoader` 7 + 12) and the frontend kept drawing a black
window with no limit (VSYNC=OFF: 2000+ draws per second, `core runs 1.0/s`). It was not the DEVICE_LOST bug below.
Fix: with a non-empty directory, `Reinitialize` uses it (`keys`, `nand`, `log` under `cache/nintendo-switch`); the portable
and XDG paths stay for an empty one. Eden's log is in `cache/nintendo-switch/log/eden_log.txt`. The log also goes to stdout,
which is lost when the process is killed: run through `script -qfc` to see it.
Left to the frontend: after `core load error` it should exit, not draw a black window.

Test after the fix (2026-12-21, South Park II, `mangohud` with stdin closed, one run): the keys load, the game boots and the log
reaches `NotifyRunning` at 7.9 s, the picture shows. At 10.0 s `Render.Vulkan ReportLoss: Device loss occurred!` and the kernel
logs NVIDIA Xid 32 for the frontend process; the GPU then hangs and the window freezes for good. That is the open
DEVICE_LOST bug below, not the keys. Not measured: how often it happens. Still to do for it: both queues as one, `EDEN_NO_PUBLISH`,
validation layers (all need a rebuild).

Test on 2026-12-22 (South Park II, without `mangohud`, played by the owner for about 3 minutes and a half): runs normally, closes
with exit 0, no `Xid`. The log has `Unmapped Device ReadBlock` errors.

## Testing
A hand run is not enough: run the game the way Arcadia does (`INFRASTRUCTURE.md`, "Review of a core before it is complete").
Commands: `FRONTEND_PROFILE=1`, `MANGOHUD=1 ./builds/linux/frontend --core builds/linux/cores/nintendo-switch.so <game>.nsp < /dev/null`
(the environment variable loads the same layer as the `mangohud` script and works under `gdb`), `journalctl -k | grep -i xid`.

## Unused libraries (found 2026-12-09, todo: delete; the whole project is cleaned after the Xenia core, see INFRASTRUCTURE.md)
Method: every file of both `sources.zon` was preprocessed with its flags (`zig c++ -E -M`) and the headers that no file
includes were listed (`sony-ps2` 667 files and `nintendo-switch` 1153 files, 0 failures). The frontend's own libraries
(`glfw`, `miniaudio`, `plutovg`, `plutosvg`, `vulkan`, `libretro`) were not checked.
- Headers in `src/include` that no file includes: 256 files, 7 MB. Nintendo Switch: `src/` 71 of 1341, `demangle` 7 of 7 (the
  whole `demangle` library is unused: `libs/nintendo-switch/demangle/ItaniumDemangle.cpp` is not in `sources.zon` either).
  Shared: `rapidyaml` 27 of 87, `xbyak` 1 of 4.
- Sources in `src/libs` that no `sources.zon` compiles and no file includes: 90 files. They are code of other systems or tools:
  `cubeb` (wasapi, winmm, audiounit, osx run loop, jni, oss), `discord-rpc` (Windows), `glad` (OpenGL, EGL, WGL), `libzip`
  (18), `cpuinfo` (28, other architectures and systems), `vixl` (19, the ARM64 assembler; the whole library is unused),
  `rainterface`, `rcheevos` (6), `demangler` tests and `argv.c`, `fmt` (`fmt.cc`, `fmt-c.cc`).
- Whole libraries with nothing used: `sony-ps2/vixl` (28 headers, 19 sources), `sony-ps2/glad` (5 and 3),
  `sony-ps2/rainterface`, `nintendo-switch/demangle`. After deleting a library, delete its `src/licenses/<lib>.md` too.
- To check again after deleting: preprocess both `sources.zon` as above (0 failures), then build both cores.

## TODO
- TODO: Broforce (`broforce.nsp`) fails with `eden load result 19` and `core load error` through `dview -i -`; before it was `aes_util.cpp:97 EVP_CipherInit_ex2` (`Error 12`). Keys and firmware are in `~/.config/frontend/system/nintendo-switch`. To close: run it through Arcadia and compare, then check the other `.nsp` files.
- TODO: play several minutes under Arcadia. Not done: the queue fix of 2026-12-22 ("Vulkan mode") was tested with runs of 40 s. To close: a long session.
- TODO: the profile selection screen. Eden shows the applet to select or create a user; use a fixed user and skip it. Not done because it needs a decision on which applet calls to answer.
- TODO: remove what the frontend does not need from `common/settings`: `ScalingFilter`, `AntiAliasing`, frame generation, FSR, HID and controller options and every option the Eden settings screens exposed. They exist and do nothing.
- TODO: the headers of each architecture are in `src/include/nintendo-switch/src/.../x64`, `arm64`, `riscv64`; move them to `include/nintendo-switch/cpu/<arch>` and rewrite the includes. The arm64 and riscv64 `cpu/` folders are kept and not built.
- TODO: the other-system conditions left by hand: `stb_image.h`, `DemangleConfig.h`, the arm64 `address_space.h`, and the headers of boost (`src/include/boost`, shared).
- TODO: `title.keys` and the firmware (`Firmware*.zip`, a name with a version) are still read by the core from `system/nintendo-switch`. `core_get_system` names a single file and the frontend cannot list a folder, so the Core API has to accept more than one name, optional files and a pattern for the firmware's name.
- TODO: the `host_shaders` GLSL in `shaders/` are kept for regeneration; the build uses the compiled headers in `include/nintendo-switch/generated`. A GLSL build step for them is not written.
- TODO: comments are still in every file of the core; run `strip_comments.py -c nintendo-switch` (the rule says none).
- TODO: the platform rule: the OS calls of the core (`mmap`, `pthread`, signals, futex) go to `platforms/linux` (see `INFRASTRUCTURE.md`, "Todo").
- TODO: the feature review table of this core (see "Review of a core before it is complete").

## Files and input
- **`.save`** (`~/.config/frontend/saves/nintendo-switch/<game>.save`): every file of `user/save` and `system/save` of the emulated NAND packed in one blob: for each file the size of the name (u32), the name, the size of the data (u64) and the data. The core looks at the files once a second and says `changed` when they differ; `core_load` unpacks the blob back before the game starts.
- **System file** (`~/.config/frontend/system/nintendo-switch/`): `prod.keys` (the keys of the console). The firmware zip (`Firmware*.zip`) is taken from the same folder and extracted to the cache.
- **Cache** (`~/.config/frontend/cache/nintendo-switch`): `cache/nintendo-switch/nand`: the extracted firmware (`firmware.txt` stores the name and size of the zip it came from) and the emulated NAND. Everything can be recreated.
- **Input:** the frontend sends one mask of buttons per port (`core_set_input`); the left stick comes in the same call and the right stick in `core_set_stick_right`. Buttons of `core_get_keybinds`:

| Button of the frontend | Role in the game |
|---|---|
| A | A |
| B | B |
| X | X |
| Y | Y |
| SELECT | MINUS |
| START | PLUS |
| UP | UP |
| DOWN | DOWN |
| LEFT | LEFT |
| RIGHT | RIGHT |
| L | L |
| R | R |
| L2 | ZL |
| R2 | ZR |
| L3 | L-STICK |
| R3 | R-STICK |
