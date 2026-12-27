## Goal

**Every core is at least as compatible and as fast as its original. Everything else is cut.**

- **A feature goes:** something the player sees, chooses or turns on (menus, options, cheats, filters, netplay).
- **An optimization stays:** what only makes the same game run faster (idle loop skipping, a renderer on another thread,
  a recompiler), even when the original calls it an option or a hack. It is built in, always on, with no setting.

The repository holds `frontend/`, `system-install/`, `terminal/` and `docs/`. Paths in the documents of the frontend are relative to `frontend/`, and its commands run from there. `dport` (porting tools) and `dgame` (game files) are in `system-install/bin`, on the `PATH`; `tmp/` (clones of the upstream sources, not in git) is at the repository root.
A Zig frontend that runs cores. The frontend owns the platform, the files, the input and every image effect; each core
only emulates its machine or reads its kind of file. The frontend reads no file format itself: comics, images and
video are cores too.

## Code
- Shaders are GLSL.
- **Linux only.** The frontend and every core run on Linux and nothing else: Android, Windows, macOS and FreeBSD files
  and code are deleted from the cores. The hosts are x86_64, arm64 and riscv64 (every other architecture is deleted), so the architecture
  backends stay (see "Host CPU").
- **The same rules for every core**, whatever its language (Zig, C or C++). C and C++ sources are compiled with
  `zig cc` and `zig c++`.
- Rules of the Zig language, for the code written in Zig: `comptime`, `inline` and `inline for` are allowed where they make
  the code faster (measured, see "Finishing a core"); no `anytype` or reflection, no compound
  assignment (`x = x + 1`, never `x += 1`), no `catch` and no `orelse` (use `if (value) |unwrapped| ... else ...`),
  no `while` (use a `for` with a fixed limit), no `std.log` and no `std.debug.panic` (use `@panic("<what> error")`).
- **Layout of a core folder** (checked by `dport check -k <core>`). It is for the large emulators that stay in another language
  (the cores with a `sources.zon`): the root holds only the files `core.zig` and `sources.zon`; everything else is a folder. A core
  ported to Zig may keep its `.zig` files in the root. For the large ones, The folders of the root are `cpu/` (host CPU code,
  see "Host CPU"), `platforms/` (the files that are specific to Linux: the only operating system we port to) and
  `shaders/` (required when the core has shader files, and every shader file lives in it; a core with no shaders has none).
  Keep the folders shallow: a depth of 3 counting the core folder (`core/x/x`) is the aim, not a reason to
  hold back a port.
- **A core folder holds only `.c`, `.cpp` and `.zig` files**, and a `shaders/` folder with its GLSL (the `.comp`,
  `.vert`, `.frag` files and the `.h` files they include, which `glslc` needs next to them). A definition a shader needs is
  written in the shader or in one of its `.h` files: the build passes no flags per file. Every other file is deleted or moved out: headers (`.h`, `.hpp`, `.inc`) of a core live in
  `src/include/<core>/`, third-party headers in `src/include/<lib>/`, third-party sources in `src/libs/<lib>/`, and
  what the running core reads at run time (like PCSX2's font and `GameIndex.yaml`) is built into the core's code.
  Translations, user interface code and resources, icons, images, documentation, project files of other tools and
  files of other operating systems are deleted.
- **The build script knows no core.** `builders/build_desktop.zig` finds the cores by itself: every folder of
  `src/cores` with a `core.zig` is built. A core with a `vk.zig` gets the `vulkan` module. Every `.vert`, `.frag` and
  `.comp` file of a `shaders/` folder is compiled with `glslc` and embedded in the `shaders` module of that core under
  the name of the file with the dot as an underscore (`vi_fetch.frag` is `vi_fetch_frag`).
  The frontend's own `src/frontend/shaders` works the same way (`.glsl` and `.h` files there are only included). A core
  with a `sources.zon` has its `shaders/` folder kept as source GLSL and not compiled into a module. A new core needs no change in the build script. A core
  with a `sources.zon` has its C and C++ files compiled by the build script: `.groups` is a list of `.flags` and
  `.files` (paths from the project root) and `.libs` lists the system libraries (`"curl"`, or an absolute path to a
  `.so`); libc and libc++ are linked. A core with a `link.txt` (`-lname` or the path of an archive per line) links
  prebuilt libraries instead. The build graph is cached: after changing a `sources.zon`, change the build script once.
- **No comments at all**, in any file we write: Zig, GLSL, build scripts, Python tools (`dport strip` removes them, see "Finishing a core"). When code is ported from another project,
  every comment of the original is removed, including file headers. Licenses and notices live in `src/licenses`
  and the origin of each core lives in its document in `docs`.

## Layers
1. **platform** What the operating system gives: window, gpu, audio, input, files, libraries. One implementation per
   platform with the same API. The only place that knows which platform it runs on.
2. **modules** The frontend's systems: the runtime (the loop), the options and the core host.
3. **cores** One folder per machine in `src/cores`. Shared code between cores lives in `src/libs`; the build gives every `file-*` core the module `viewer` (`src/libs/viewer`, see `VIEWER.md`).

## Frontend and core
The frontend reads everything and the core only receives. The core never opens a file, a window or a device.

```
frontend -> core    content (the game, already read from disk)
frontend -> core    saves (already read from disk)
frontend -> core    input (keyboard and gamepads, already mapped)
frontend -> core    options (resolution height and anisotropic filtering, read from options.ini)
core -> frontend    pixels (one frame at the machine's native resolution)
core -> frontend    audio (samples at the machine's rate)
core -> frontend    saves (the frontend writes them to disk)
```

- The frontend frees the system file and the save right after the call that gives them, so the core copies what it
  needs. The game stays mapped until `core_unload`.
- An emulator that wants a file path reads the bytes it was given instead (`fmemopen` or a virtual file system).
- A core may keep files that can be recreated in `~/.config/frontend/cache/<core>` (extracted firmware, generated
  keys, pipeline caches). The cache is optional: deleting it only makes the next start slower.
- A 3D core creates no instance, device or swapchain: it renders with the frontend's Vulkan device (see "Video"). Until a
  core is converted (PCSX2 still has a hidden X11 window of its own) it may use a hidden window for its surface.
- The frontend is started by Arcadia as `mangohud <frontend> --core <core>.so <game>`, so every core must work with an implicit
  Vulkan layer and an overlay drawing on the frontend's queue.

## Cores
A core does the basic and nothing else (see "Goal"): it emulates its machine as compatibly and as fast as the original.
Everything else is cut.
- **One kind of file per core.** A core reads the extensions of one kind of file (`.png`, `.jpg` and `.jpeg` for
  an image core; a machine has just one) and the frontend refuses any other file before loading the core.
- **Only the frontend's options.** Every option the original emulator has (BIOS choice, frame skip, color
  correction, audio buffers, renderer settings...) is removed. Where the original had a choice, the core keeps the single
  most compatible behavior hardcoded, and among equally compatible ones the fastest. Optimizations stay (see "Goal").
- **No patches for specific games.** A core behaves the same for every game. A per-game table is allowed only for what
  the file cannot say about itself (the save type, the hardware on the cartridge). It never holds timing, speed,
  compatibility flags or any other change of behavior for one game.
- **No user interface.** A core shows no window, menu, dialog, overlay or settings screen. The code of the original
  emulator's own interface (Qt, ImGui menus, Android) is deleted. The frontend reads its configuration and passes
  it to the core through the Core API. What a core still needs from the original's drawing code is listed in its
  document.
- **No extras.** No cheats, no save states yet (planned, see "Todo"), no rewind, no link cable or network, no debugger, no scripting, no
  screenshots, no logging, no configuration files.
- **No BIOS files.** If the machine needs a BIOS and an HLE replacement exists, the core uses the HLE replacement. If
  no HLE replacement exists, the core names the file with `core_get_system` and the frontend reads it.
- **One document per core.** `docs/<EMULATOR>.md` (named after the emulator it is based on, like `MGBA.md`)
  lists the exact source it was ported from (repository, branch, commit, date, version), what the core kept, what
  was cut and every decision taken while porting. It changes in the same change as
  the code.

```
core                        machine              file    based on    license    document
nintendo-gba                Game Boy Advance     .gba    mGBA        MPL-2.0    MGBA.md
nintendo-64                 Nintendo 64          .z64    Mupen64Plus GPL-2.0    MUPEN64PLUS.md
capcom-cps1                 Capcom CPS1          .zip    FB Neo      FB Neo     FBNEO.md
capcom-cps2                 Capcom CPS2          .zip    FB Neo      FB Neo     FBNEO.md
capcom-cps3                 Capcom CPS3          .zip    FB Neo      FB Neo     FBNEO.md
snk-neogeo                  Neo Geo              .zip    FB Neo      FB Neo     FBNEO.md
nintendo-super              Super Nintendo       .sfc    Supafaust   GPL-2.0    MEDNAFEN_SUPAFAUST.md
nintendo-switch             Nintendo Switch      .nsp    Eden (C++)  GPL-3.0    EDEN.md
nintendo-nes                Nintendo NES         .nes    Mednafen    GPL-2.0    MEDNAFEN_NES.md
sega-master-system          Sega Master System   .sms    Mednafen    GPL-2.0    MEDNAFEN_SMS.md
sega-mega-drive             Sega Mega Drive      .gen    Mednafen    GPL-2.0    MEDNAFEN_MD.md
sony-ps2                    PlayStation 2        .ps2    PCSX2 (C++) GPL-3.0    PCSX2.md
sony-ps4                    PlayStation 4        .tar    shadPS4 (C++) GPL-2.0+ SHADPS4.md
microsoft-360               Xbox 360             .iso    Xenia (C++) BSD        XENIA.md
sony-ps1                    PlayStation          .ps1    Mednafen PSX GPL-2.0+  MEDNAFEN_PSX.md
file-cbz                    Comic book archive   .cbz    own code    -          CBZ.md (and VIEWER.md)
file-png                    PNG viewer           .png    own code    -          IMAGE.md (and VIEWER.md)
file-jpg                    JPEG viewer          .jpg .jpeg own code -          IMAGE.md (and VIEWER.md)
file-webp                   WebP viewer          .webp   own code    -          IMAGE.md (and VIEWER.md)
```
`file-mp4` plays H.264/H.265 with AAC and `file-mkv` plays HEVC with Opus, both without subtitles yet (`VIDEO.md`, `MKV.md`, `MP4.md`); `file-webm` plays VP9 with Vorbis or Opus (`WEBM.md`). `nintendo-switch-2` is a folder with only `cpu/` that holds a place for a
future core.

Cores are built as `<core>.so`, named after their folder, without the `lib` prefix the
toolchain adds by default. The build script keeps the graph of cores in its cache: after adding a new core folder,
change `builders/build_desktop.zig` once (even a blank line) so the new core is seen.

## Host CPU
Two different CPUs exist in every core: the **guest** CPU (the machine being emulated, like the GBA's ARM7) and the
**host** CPU (the computer running the frontend). Code that depends on the host CPU is kept apart, so another host can be
added later. **Three hosts: x86_64, arm64 and riscv64.** Only x86_64 is built. The `cpu/arm64` and `cpu/riscv64` folders
exist in every core as a reminder, with a `.gitkeep` only while there is nothing else in them (`dport check` checks it). Every other architecture (loongarch64, mips, powerpc, s390x, 32-bit x86 and ARM) is
deleted from the cores, with its headers and its `#if` branches.

```
src/cores/<machine>/
  cpu.zig            picks the implementation for the host CPU, like platform.zig picks the operating system
                     (a C++ core has the same choice in its build: sources.zon lists the files of the host folder)
  cpu/x86_64/        everything specific to x86-64 hosts
  cpu/arm64/         everything specific to ARM64 hosts
  cpu/riscv64/       everything specific to RISC-V 64 hosts
```

- **Every core has a `cpu/` folder, whatever its language,** with one subfolder per host. It holds all the code that
  depends on the architecture: the guest CPU (an interpreter or a recompiler), JIT backends and assemblers (xbyak,
  dynarmic backends), SIMD intrinsics and inline assembly, atomics and spin locks, the cycle counter (`rdtsc`), signal and
  exception contexts, thread-local storage and stack switching, memory tricks that depend on the page size or registers.
- Every host folder exposes the same API. The rest of the core only talks to `cpu.zig`, never to a host folder.
- Everything outside the host folders is plain code that compiles on any architecture, and has no `#if` on the
  architecture. A `#if defined(__x86_64__)` in a shared file moves to the host folders.
- An interpreter is plain code, so a new host can start from the x86-64 folder and only rewrite what is specific.
- A host without an implementation fails the build with a clear message instead of running wrong.
- A folder that is kept and not built is listed as such in the core's document ("Layout").
- **When the guest runs natively on the host** (the PS4's CPU is x86-64 and shadPS4 runs its code as it is on x86-64 hosts),
  an arm64 or riscv64 host has no code to keep: it needs a guest x86-64 emulator, which is new code and not a port. The
  core's document says so and the folder keeps only its `.gitkeep`.

## Host platform
**The frontend executable is PIE** (`exe.pie = true` in `builders/build_desktop.zig`). A core that maps a fixed guest address space with `MAP_FIXED` (the PS4 core maps 0x400000 to 0x54FFFFFFFFFF) would overwrite a non-PIE executable linked at 0x1000000 and its heap. A guest thread must also not end with `pthread_exit`: it unwinds with the system `libgcc_s` while a C++ core carries the libunwind of `zig c++`, and the two mix; leave with `_longjmp` to a saved point.

The host **operating system** is kept apart from the rest of the code the same way the host CPU is. Rule (no core follows it yet; `dport check` checks the folder name `platforms/`):

```
src/cores/<machine>/
  platforms/linux/     everything specific to Linux hosts
  platforms/freebsd/   (example of a host that could be added later)
```

- **A core with C or C++ code has a `platforms/` folder** (a Zig core does not need one), with one subfolder per host operating system. It holds the code that
  calls the operating system and is not the same on every one: virtual memory (`mmap`, `mprotect`, guard pages, reserving the guest
  address space), threads, priorities and affinity, thread-local storage and signals, timers and the high resolution clock, shared
  memory and file mappings, dynamic library loading, the `ioctl` of a device, anything behind `#ifdef __linux__`, `_WIN32` or `__APPLE__`.
- Only `platforms/linux` exists today, because **the project is Linux only** (see "Code"): do not create the folder of a system that
  nobody builds, and delete the files of Windows, macOS, Android and FreeBSD that an upstream brings. A system is added by creating
  its folder, never by adding an `#ifdef` to shared code.
- Every platform folder exposes the same API, and the rest of the core only talks to that API, never to a platform folder. A
  `#if defined(_WIN32)` or `__linux__` in a shared file moves to the platform folder.
- `cpu/` and `platforms/` do not mix: `cpu/<arch>` is about the instruction set (the same on every system) and `platforms/<os>` is about
  the system (the same on every architecture). Code that depends on both (the register context of a signal on x86-64 Linux) lives in
  `cpu/<arch>` and calls the platform API for the part that is the system's.
- A C++ core picks the folder in its `sources.zon`, like it does for `cpu/`; a Zig core picks it in `platform.zig` of the core.
- The frontend already has this split for its own code: `src/frontend/platform/desktop`. The cores follow it.
- The core's document lists its platform folders in "Layout".

## Core API
Every core is a shared library that exports these C functions. The frontend calls them; a core never calls the
frontend, never opens a file and never creates a thread, window or device of its own.

```
core_get_info(info)                   name, file extension, video mode, native size, aspect, fps, audio rate. The frontend reads it again
                                      after core_load, so a core that learns the size and fps from the file (video cores) may change them
core_load(content, size, save, size)  the file's bytes and the save's bytes (empty when there is no save yet)
core_load_many(items, count)          optional, instead of core_load: for a core that reads many files of one kind (the image
                                      viewer). `items` is an array of (bytes, size), one per file, mapped by the frontend in the
                                      order of `--list`; the bytes stay valid until core_unload. A core without it receives only
                                      the first file of the list, through core_load
core_next(wrap)                       optional: Ctrl+L. A core with many pieces of content inside one run (the image viewer) moves
                                      to the next one and returns true. `wrap` asks it to go back to the first after the last; the
                                      frontend always sends false, so the list never starts over. When it returns false (or the core
                                      has no core_next) the frontend opens the next run, if there is one
core_previous()                       optional: Ctrl+J, the same for the previous piece of content. When it returns false the
                                      frontend opens the previous run, if there is one
core_take_edge()                      optional, once per frame: returns 1 if the player asked for the next content when there is none
                                      in the core, -1 for the previous, else 0 (and clears it). The frontend then opens the next or
                                      the previous run. This lets a core change run with its own buttons
core_set_options(options)             resolution height (0: the console's) and anisotropic level, before core_load
                                      (2D cores ignore them)
core_set_input(port, buttons)         the buttons pressed on one port, as a bit mask
core_set_players(count)               optional, before core_load and when it changes: the number of ports in use (the
                                      highest connected gamepad port plus one). The core plugs what its console needs
core_set_clock(seconds)               local wall-clock time in seconds since 1970, for cartridge clocks
core_set_game(name, size)             optional, before core_load: the game's file name without folder and extension,
                                      for cores whose file does not say which game it is (arcade zips)
core_get_system()                     optional: the name of a system file the machine needs (a BIOS with no HLE
                                      replacement). The frontend reads it from
                                      ~/.config/frontend/system/<core>/<name> and refuses to start without it
core_set_system(data, size)           optional, before core_load: that file's bytes
core_set_stick_right(port, xy)        optional: the right stick, X in bits 0-7 and Y in bits 8-15, signed 8 bits. A core that
                                      exports it reads the left stick as an axis: the frontend then does not also send it as D-pad bits
core_run_frame()                      emulates one frame, or for a core that emulates on its own threads (Eden, PCSX2)
                                      hands over the latest finished frame and returns at once: it never waits for the
                                      guest, because the frontend draws on the same thread
core_get_video(video)                 2D: XRGB8888 pixels, width, height, pitch
core_get_vulkan_needs(instance, physical_device, get_instance_proc_addr, needs)
                                      3D only, optional, before the device exists: the frontend picks the physical device
                                      and asks the core what it needs on it. The core fills `needs` with the device
                                      extension names (without VK_KHR_swapchain, the frontend adds it) and the head of a
                                      pNext chain of feature structs (VkPhysicalDeviceFeatures2 first). The frontend
                                      creates the device with them. A core without this call gets the fixed feature list of
                                      the Video section
core_set_vulkan(context)              3D only, before core_load: the frontend's Vulkan instance, physical device, device,
                                      queue, queue family, the optional features it enabled, vkGetInstanceProcAddr and a
                                      second queue of the same family for the core's own threads (the same queue as the
                                      first when the family has only one)
                                      After those, `video_queue` and `video_queue_family`: a queue of a family with
                                      VK_QUEUE_VIDEO_DECODE_BIT_KHR (null when the GPU has none, or the core has its own
                                      device from core_get_vulkan_needs). `features` bit 16 (FEATURE_VIDEO_DECODE) tells it
                                      is there, bit 17 (FEATURE_VIDEO_DECODE_VP9) that VP9 may be decoded
core_get_vulkan_frame(frame)          3D only: the image the core rendered (image, view, format, width, height)
core_get_audio(audio)                 stereo signed 16-bit samples produced by the last frame, and their count
core_get_save(save)                   the save bytes and whether they changed since the last call
core_unload()                         frees everything
```

Button mask (bit: button): 0 A/east, 1 B/south, 2 select, 3 start, 4 right, 5 left, 6 up, 7 down, 8 R, 9 L,
10 X/north, 11 Y/west, 12 L2, 13 R2, 14 L3, 15 R3. Bits 16 to 23 are the left stick X and bits 24 to 31 the left stick Y,
each a signed 8-bit value (right and up are positive, 0 is the center). Cores that have no analog stick ignore them.
The keyboard and gamepad binds that produce this mask, and what each core does with it, are in `BINDS.md`.

The frontend picks the host by the library's exports: `core_get_info` means one of our cores, anything else is
treated as a libretro core. Our cores are built by `builders/build_desktop.zig` into `builds/<os>/cores/`. Saves
follow the "Saves" section below.

Fixed formats: video is always XRGB8888 for 2D cores, audio is always stereo signed 16-bit at the rate given by
`core_get_info`.

## Saves
Every core saves in the same file format, owned by the frontend. A core never sees the file: it receives and returns
sections of bytes, and the frontend reads, checks and writes the file.

```
~/.config/frontend/saves/<core>/<game>.save
```
`<core>` is the core's folder name in `src/cores`, so two games with the same name on different machines never meet.

**Keybinds.** `~/.config/frontend/keybinds/<core>.ini`, one file per core, created the first time the core runs. The core names its actions with the optional `core_get_keybinds`; with the optional `core_get_keybinds_file` (a name, no extension) several cores share one file (the image and video cores use `media`, from `src/libs/controls`); the format, the names and the defaults are in `BINDS.md`.

**Save states.** With `AUTO-SAVE-STATE` the whole machine is written to `~/.config/frontend/autosaves/<core>/<game>.autosave`
when the game is closed, and `AUTO-LOAD-STATE` loads it when the game is opened. The file is not loaded, with a message,
when it is broken, of another game file, of a layout the core does not have (another version or resolution; the sizes
are compared, not the meaning of the bytes), or older than the `.save` (the
`.save` differs from the one of the moment of the state), so it never takes back what was saved inside the game.
`nintendo-64` writes the machine plus the two memories that exist only on the GPU (coverage bits and TMEM), and
translates its code again after a load. `sony-ps2` uses the save state of PCSX2, which warns that it may not be
stable with the MTVU speed hack on.

**Layout** (little-endian):
```
header       128 bytes
  0    8     magic "FRNTSAVE"
  8    4     format version, starts at 1
  12   4     section count
  16   8     created, seconds since 1970
  24   8     modified, seconds since 1970
  32   32    core name, ASCII, zero padded
  64   4     CRC-32 of the game file
  68   60    game name, UTF-8, zero padded

section      repeated "section count" times, right after the header
  0    4     kind, four ASCII letters
  4    4     flags, 0 for now
  8    8     data size in bytes
  16   2     name size in bytes (0 when the kind has no name)
  18   n     name, UTF-8
  18+n size  data
  ...  4     CRC-32 of the data
```

**Section kinds**
```
CART    the cartridge's save memory (SRAM, Flash, EEPROM)       GBA, SNES, N64, Neo Geo...
CLOK    the cartridge clock state                               GBA (Pokemon), N64 (Animal Forest)...
CARD    one memory card, the name is the slot ("1", "2")        PS2
FILE    one file of a save folder, the name is its path         Switch, 360, PS3
```
New kinds are added to this list in the same change as the core that uses them.

**Rules**
- The frontend checks the magic, the version, the core name and every section's CRC-32 before handing anything to
  the core. A broken section is not loaded and the frontend says so.
- A save whose game CRC-32 differs from the loaded game is not loaded (wrong game or different revision) unless the
  player imports it explicitly.
- Unknown section kinds are kept untouched when the file is rewritten, so an older frontend never deletes data.
- Writes are atomic: the frontend writes `<game>.save.tmp`, then renames it over `<game>.save`. The previous file is
  kept as `<game>.save.bak`.
- A newer format version is never downgraded: the frontend refuses to write a file with a higher version than it
  knows.

**Import and export**
The frontend converts between this format and each machine's raw save so saves still move to and from other
emulators and real hardware: a raw `.sav` becomes a `CART` section and back, a PS2 `.ps2` card becomes a `CARD`
section and back, a save folder becomes `FILE` sections and back.

**Core API side**
`core_load` receives the sections of the save and `core_get_save` returns the sections that changed. Until the
format is implemented, cores with only a `CART` section receive and return it as one block of bytes.

## Video
- 2D cores render on the CPU and send a pixel buffer.
- 3D cores render with Vulkan only and send a Vulkan image. A core never creates a device: the frontend creates it
  once, enabling every optional feature the GPU offers from this list (shaderInt16, shaderInt64, 16-bit and 8-bit
  storage, shaderInt8, shaderFloat16, subgroup size control, VK_EXT_external_memory_host), and hands it over with
  `core_set_vulkan`. A core that needs more exports `core_get_vulkan_needs`: the frontend opens the core before it
  creates the device, picks the physical device, and creates the device with the extensions and the feature chain the core
  asks for (shadPS4 asks for about 35 extensions). The core submits on the frontend's second queue and publishes an image in `SHADER_READ_ONLY_OPTIMAL`, with the usage `SAMPLED`, that
  is finished (its fence is signaled) when `core_get_vulkan_frame` returns it; the frame the frontend may still read is not reused.
  A core never waits for the whole device (`vkDeviceWaitIdle`): the frontend submits on it too, only for its own queue. A core with
  threads of its own that submit to the GPU while the frontend draws uses the second queue of the context, because a
  Vulkan queue may not be used by two threads at once.
  On the fixed feature list the frontend also enables, when the GPU has them, `synchronization2` and the extensions `VK_KHR_video_queue`,
  `video_decode_queue`, `video_decode_h264` and `video_decode_h265`, and creates one queue in a decode family (a family other than the
  graphics one). A core that decodes video (`file-mp4`, `file-mkv`) reads `video_queue` and `video_queue_family` from the context; the decoded
  images are used by two families, so the core creates them with `VK_SHARING_MODE_CONCURRENT`.
- Cores have no options of their own. 3D cores receive the resolution scale and the anisotropic filtering level from
  the frontend and render with them. 2D cores ignore both.
- A core never implements anti-aliasing, upscaling, sharpening, scaling filters, color adjustment, CRT or TV filters or
  frame generation: its `shaders/` folder holds only the passes that emulation needs (draw, format conversion, texture
  decoding, blending, interlace and merge). Every picture effect is in the frontend (`src/frontend/shaders`). The FSR
  shaders are Eden's (AMD FidelityFX EASU and RCAS); the constants are computed in `effects.zig`.
- The frontend applies every effect on the core's output (FXAA, then FSR or a plain scale), keeping the aspect ratio, unless `STRETCH` is ON.

## Frame pacing
- The loop (`runtime.zig`) runs `core_run_frame` when a frame time has passed, at most 2 times per drawn frame, and draws
  once per loop (the swapchain is FIFO). When a call takes longer than a frame the debt is dropped instead of caught up: a
  core that blocks for a frame and is called 4 times per draw shows one frame in four.
- Run the frontend with `FRONTEND_PROFILE=1` to print once per second: draws per second, core runs per second, the time of
  `core_run_frame` (average and maximum), of `get_frame` and of the draw.

## Command line
```
frontend --core <core.so> <content> [options]
```
```
-c, --core <core.so>   the core to run (a native core of src/cores, or a libretro core)
<content>              the file the core reads; needs --core
--runs <file>          a text file with the runs of a launcher: blocks separated by an empty line, the first line of a block is
                       the core (.so) and the others are the content paths of that run (the first path is the content, a core with
                       core_load_many gets all of them). The first run starts; Ctrl+L closes it and opens the next one (Ctrl+J, the previous one)
                       in the same window (after the last, the first), keeping the window, the full screen and the options. A core
                       that needs its own Vulkan device (core_get_vulkan_needs) is only opened when it is the first run
--list <file>          a text file with one path per line: the content of the run. The first path is the content
                       (title, extension check); a core with core_load_many gets every path, any other core only the first
-f=on|off              short form of --fullscreen
--<option>=<value>     any option of the next section, named in lower case: --upscaling=on,
                       --upscaling-sharpening=75%, --antialiasing=on, --resolution-scaled=on,
                       --anisotropic=16x, --stretch=on, --fullscreen=on
--options              print every option and exit (format below); no window
--set KEY=VALUE        validate one option, write it to options.ini and exit; no window
```
An option given here wins over `options.ini` for that run and is never written to the file. An argument that starts
with `-` and is none of these, a value that is not valid or an option without `=` prints a warning and is ignored.
Without `--core` the frontend opens an empty window. Esc closes it.

**For a launcher.** The frontend describes its own options so a launcher never has to know them. `--options` prints
one line per option, tab separated, on the error output (the same place as every other message of the frontend):
```
KEY<TAB>current<TAB>default<TAB>VALUE|VALUE|VALUE
UPSCALING	OFF	OFF	OFF|ON
RESOLUTION	1500	1080	
```
An empty last column means the option takes any number (`RESOLUTION`): the launcher brings its own choices.
`current` is the value in `options.ini` (plus any `--option=value` given with `--options`). A launcher shows these
lines, keeps the user's choice for each game as plain `KEY=VALUE` pairs and starts the frontend with them as
`--key=value` for that game only; for the defaults of every game it calls `--set KEY=VALUE`, which prints
`KEY<TAB>VALUE` when it wrote the file and a line starting with `error` when the key or the value is not accepted.

## Options
Read from `~/.config/frontend/options.ini`, one `KEY = VALUE` per line. Lines starting with `#` or `;` are ignored.
An unknown key or an invalid value prints a warning and keeps the default. The same options are accepted on the
command line (see above). A key missing from the file keeps its default. The frontend writes the file only when it does not exist, and
what it writes is not the default column below but this:

```
UPSCALING = ON
UPSCALING-SHARPENING = 100%
ANTIALIASING = OFF
RESOLUTION-SCALED = OFF
RESOLUTION = 1080
ANISOTROPIC = 16x
STRETCH = OFF
FULLSCREEN = OFF
VSYNC = ON
FPS = 60
AUTO-SAVE-STATE = OFF
AUTO-LOAD-STATE = OFF
```

```
UPSCALING          OFF, ON                   default OFF, ON is FSR (the only upscaler)
UPSCALING-SHARPENING     25%, 50%, 75%, 100%       default 50%, used when UPSCALING = ON
ANTIALIASING       OFF, ON                   default OFF, ON is FXAA (the only method)
RESOLUTION-SCALED  OFF, ON                   default OFF, ON renders 3D cores at the height of RESOLUTION
RESOLUTION         any height from 120 to 4320, default 1080, the height a 3D core renders at when RESOLUTION-SCALED = ON.
                   It has no list in the frontend; Arcadia has its own (480, 720, 1080) and keeps a height typed by hand
ANISOTROPIC        OFF, 2x, 4x, 8x, 16x      default OFF, sent to 3D cores
STRETCH            OFF, ON                   default OFF, ON fills the whole window ignoring the aspect ratio
FULLSCREEN         OFF, ON                   default OFF, ON opens on the primary monitor at its video mode
VSYNC              OFF, ON                   default ON, the swapchain waits for the display (FIFO); OFF presents at once
                                             (IMMEDIATE, or MAILBOX when the GPU has no IMMEDIATE)
FPS                30, 60, 75, 90, 120,      default 60, the most pictures drawn per second, used when VSYNC = OFF (with
                   144, 165, 240, OFF        VSYNC = ON the display sets the rate), OFF is no limit; the core still runs at its own rate
AUTO-SAVE-STATE    OFF, ON                   default OFF, save the state when the game is closed (see "Save states")
AUTO-LOAD-STATE    OFF, ON                   default OFF, load that state when the game is opened (see "Save states")
```

The frontend has total control: OFF forces the feature off even if the game asks for it, and a core never changes
these values.

## Review of a core before it is complete
A core is not complete until its features were listed and reviewed one by one. A ported emulator brings everything its
original program had (user interface, settings screens, cheats, achievements, netplay, recording, debuggers, input
devices, game lists, updaters). The frontend already does or will do part of this, so the core keeps only what the
machine needs to run a game. The review is written in the core's document (`PCSX2.md`, `EDEN.md`...) as a table:
feature, who handles it (core or frontend), decision (remove, keep, decide), and what changed.
- **Remove** everything the frontend already handles: input mapping and hotkeys, on-screen display and menus, saves
  and save states handling, options, game lists and covers, screenshots and recording, updates, networking to
  other services, language and translation.
- **Remove** peripherals the frontend has no way to feed (the frontend sends buttons, sticks, pixels and sound only):
  USB devices, cameras, microphones, lightguns, keyboards, mice, steering wheels, printers.
- **Keep** the hardware controllers of the emulated machine that the game or BIOS talks to (the USB controller of the
  PS2, even with no device), because removing them changes how the machine behaves.
- **Decide with the user** what changes the behavior of games: per-game patches, hacks and compatibility tables
  (see the rules on patches), alternative renderers, and anything not clear.
- **A `decide` line is settled by compatibility and performance** (owner, 2026-12-24): what changes which games run, how
  correctly or how fast is kept and ported; anything that is only a feature is removed. Only documented items are implemented.
- After each removal the core is built and a game is run. The review is done when no feature of the original program
  is left that was not decided.
- **A core is finished only after it runs through Arcadia.** Arcadia launches `mangohud <frontend> --core
  builds/linux/cores/<core>.so <game>` (see `projects/system-install/bin/arcadia.py`): an implicit Vulkan layer and an overlay on the
  frontend's queue that a hand run does not have. Run the game that way (several times, the failures can be races), read the
  log in `~/.cache/arcadia`, `journalctl -k | grep -i xid` and the frontend's output before saying a core works.

## How to port an emulator
The same plan for every new core, written before the first line of code. The core's own document (`docs/<EMULATOR>.md`)
holds the numbers and the state of each step.

**1. Source.** The upstream is cloned in `tmp/` at the repository root (`tmp/pcsx2/`, `tmp/shadPS4/`, `tmp/mirror/`) and never edited. The core's
document records the repository, the full commit and the date. A new core folder needs `core.zig` and a blank line in
`builders/build_desktop.zig`.

**2. Cuts.** Decided before measuring, and applied by deleting the code, not by turning it off. The emulator keeps only
what the machine needs to run a game:
- **Input.** The frontend maps keyboard and gamepad; the core only receives the button mask (`core_set_input`, the right
  stick with `core_set_stick_right`, `core_get_keybinds`). Input drivers, SDL, hotkeys and controller settings are cut.
- **Audio.** The core never plays sound: a sink that the emulator's mixer writes to and `core_get_audio` reads (stereo signed
  16-bit at a fixed rate). Every audio backend (cubeb, SDL, OpenAL, ALSA) is cut.
- **Video.** The core renders the raw picture and the frontend shows it. A 3D core renders with the frontend's Vulkan device
  (`core_set_vulkan`, `core_get_vulkan_frame`); a hidden window only while the original needs a surface. CPU readback
  (`core_get_video`) is allowed to get the first frame, and is replaced before the core is complete. Windows, swapchains,
  overlays, FSR, FXAA, scaling filters, color adjustment and frame generation are cut.
- **Options.** Stretch, full screen, anti-aliasing, upscaling, sharpening, vsync, frame limit, resolution scale and
  anisotropic filtering come from the frontend (`Options`). The core receives only resolution scale and anisotropic level.
  Every setting of the original stays in memory with one fixed, most compatible value; its screens and files are cut.
- **Everything else the frontend or the user does**: user interface, game list, saves handling, save states, recording,
  screenshots, achievements, updaters, networking to other services, language, logging, debuggers. The review table
  ("Review of a core before it is complete") lists each feature and who handles it.
- **Content comes from memory.** The game is the bytes the frontend maps; the core never receives a path. Keys, firmware and
  BIOS are system files the frontend reads (`core_get_system`); HLE replaces them when it exists.

**3. Size.** Before porting, count the lines that are left after the cuts: configure the upstream with CMake (Ninja, clang,
`-DCMAKE_EXPORT_COMPILE_COMMANDS=ON`), list the headers of every source with `clang -M -MG`, add the lines of the sources and
headers of each folder and subtract the cuts. The count goes in the core's document, by folder.
- **30,000 lines or fewer:** the core is ported by hand to Zig, with the rules of "Code" (small cores: GBA, SNES, N64, arcade).
- **More than 30,000 lines:** the code is **not rewritten**. It stays C or C++ and is compiled by `zig cc` and `zig c++` (Eden,
  PCSX2, Xenia), with no size limit. The core folder is cleaned to the rules of "Code": only `.c`, `.cpp` and `.zig` files,
  a `shaders/` folder (created even if empty, for the GLSL the core needs), headers in `src/include`, third-party code in
  `src/include` and `src/libs`; CMake files, project files, documentation, translations, resources and tests are deleted. What
  we write is the glue (`<name>_core/glue.cpp`, 200 to 900 lines in the cores so far), `core.zig` and the cuts.

**Redundancy with the frontend goes first.** If the emulator brings a library that the frontend already has, the library is
deleted from the emulator and the frontend's is used: SDL (window, input, audio, timers) is replaced by the frontend's GLFW (the window and the keyboard and gamepad reach the core as the button mask, and a hidden window only gives a Vulkan surface),
OpenAL, cubeb and ALSA by the audio sink of `core_get_audio` (the frontend plays it with miniaudio), the emulator's own
Vulkan loader and its device creation by the frontend's Vulkan device, ImGui, Qt and every UI by nothing (the frontend has
the interface), image scaling and FSR by `src/frontend/shaders`. A thing that SDL
did and the frontend does not (threads, mutexes, time, file access) is replaced by the C++ standard library. Check this
before the size count, because it removes code and dependencies.

**4. Steps, in this order.** A step is done when its check passes; the state goes into the document in the same change.
1. **Build as it is.** Configure the upstream with CMake, generate `sources.zon` from `compile_commands.json` (flag groups plus
   system libraries) and copy only the files that the compile uses (the `-M` closure). What CMake generates (SPIR-V headers,
   protobuf, embedded resources, `version.h`) is copied as fixed files. Check: every file of `sources.zon` preprocesses with
   its flags (0 failures), then `zig build --build-file builders/build_desktop.zig --prefix builds -Doptimize=ReleaseFast
   -Dcore=<name>` links.
2. **Boot through the frontend.** `core_get_info`, `core_load` with bytes in memory, a hidden window if needed, `core_run_frame`
   returns at once. Check: a game reaches its first picture.
3. **Connect to the frontend.** Audio sink, input mask, video, save (`core_load` and `core_get_save`), options, system files,
   cache in `~/.config/frontend/cache/<core>`. Check: the picture, the sound and the buttons work in the frontend.
4. **Cuts.** Fill the review table, ask about every "decide", delete area by area; after each deletion build and run a game.
5. **Layout.** Headers to `src/include/<core>`, third-party code to `src/libs/<core>` and `src/include/<core>/<lib>`, the depth
   rules of "Third-party libraries", host-CPU code to `cpu/x86_64` (other architectures deleted), no CMake, no non-Linux code, no comments.
6. **Speed.** Measure with `FRONTEND_PROFILE=1` first, then fix (the frontend's Vulkan device instead of readback, no copies per
   frame). Performance vs precision: performance wins, unless the picture, the sound or the game logic visibly breaks.
7. **Internal resolution (every core of a 3D machine).** `core_set_options` gives `resolution_height`: 0 means the console's
   own, any other number is the height to draw at, not one of a list. No anti-aliasing and no filtering on the way. If the
   renderer takes any factor, render at exactly that height (`sony-ps2`, `nintendo-switch`). If it only takes whole factors,
   render at the smallest one that reaches the height (`nintendo-64`, `microsoft-360`); the frontend keeps one pixel of each
   point. A core that hands over a CPU picture also exports `core_renders_3d`, or the frontend leaves its picture as it is.
   2D cores ignore the option. Check: the size of the picture at 480, 720, 1080 and one odd height (900), and the picture
   looked at; what the core cannot do goes in its document.
8. **Save states.** The core imports `state` (`src/libs/state`), gives each module a `serialize` that lists its
   variables and declares the walk (`Snapshot.declare`). ROMs and computed tables are left out; a data pointer is
   refused by the compiler and is stored as a place in a known memory (`Stream.pointer`) or rebuilt after loading. Check:
   save in one process, load in another and compare picture and sound of the next frames, bit for bit, on every game.

**5. Faithfulness.** Port the upstream's real design and keep game compatibility at 100%: no invented simplifications, no
per-game patches (see "Cores"), no tests against another emulator while porting. Every deviation is listed in the core's
document. A feature that the frontend does is cut; a feature that the machine needs stays even if it looks unused.

**6. Document.** `docs/<EMULATOR>.md`, changed in the same change as the code: source, size by folder, layout, build, state
by step, how the core follows the frontend, deviations, the review table, cleanup and next steps. The license goes in
`src/licenses`, and a build with `-Doptimize=ReleaseFast` is the only one the user runs (Debug is 100 times bigger and slow).

**7. License.** Done when the port starts, before step 1 and before any comment is removed (`dport strip` deletes the
license headers of the files): copy the upstream's license text and its copyright notices to `src/licenses/<emulator>.md` (like
`eden.md`, `pcsx2.md`, `mgba.md`), with the repository and the commit. Every third-party library with a license of its own gets its
`src/licenses/<lib>.md` too. The license and its "or later" clause are written in the core's document ("Source") and in the table of
"Cores". A core with no file in `src/licenses` is not complete.

## Updates from the original projects
After a core is ported, what is pulled from its original project is **only for game compatibility and performance**: CPU,
JIT or recompiler, memory, the machine's chips (video, audio, controllers), system services, and fixes to them.

**Never anything beyond that.** Nothing else is pulled: no new features, options, menus, visual enhancements, netplay, cheats, achievements or tools, even
when the same upstream release brings them. The list of features of a core stays the one of this document and of the core's
document. The source is always the core's own original, never another emulator.

**An update is closed only after the measurement** of "Finishing a core", step 3: not slower than the core was before
and than the original, and the games that ran still run.

## Finishing a core
Every core document ends with a section **Files and input**: what its `.save` holds, which system file it asks for, what it keeps in
`~/.config/frontend/cache/<core>` and the table of its buttons (the ones of `core_get_keybinds`). Write it when the core first runs a game
and fix it whenever one of the four changes.
Commands of `tools`, run in this order when the steps of "How to port an emulator" are done. Run them again after every
update of the upstream. The results go in the core's document. **A port or an update is not finished without the
measurement against the original (step 3).**

**0. First import of a C or C++ core (once):** `dport import -u <clone> -b <cmake build> -k <core> ...` builds `src/cores/<core>`, `src/include/<core>` and `src/libs/<core>` and the `sources.zon` from `compile_commands.json` (flags `-s`, `-t`, `-x`, `-d`, `-a`, `-l`, see `--help`). It copies the upstream over every file, so it never runs again after the first edit (`--force` is the only way). The builder tracks `sources.zon` (`dependOnFileContents` in `addSources`), so editing it reconfigures.

**0b. Numbers of a port (any time):** `dport check -k <core>` or `-p <folder>` (an upstream clone, a library). For each of the core's three folders it prints files, folders, different extensions, maximum depth, the count and lines of C/C++, headers, Zig and shaders, the commonest extensions and the deepest folders; for a core it adds the 30,000 line rule and lists what breaks the rules of "Code" (the layout of the core folder with its depth of 3, files that are not code, headers inside the core folder, include depth above 2, a folder with a single folder, libraries that exist elsewhere). It exits 1 while there is something to fix. It replaces `file_types.py` (`-p <folder> -a` prints every extension).

**1. Cleanup of files and libraries:** `dport clean -k <core>`
- `-l` lists the files that are not code: in the core folder anything that is not `.c`, `.cc`, `.cpp`, `.zig`, `.zon`,
  `link.txt` or inside `shaders/` (`.vert`, `.frag`, `.comp`, `.glsl`, `.h`, `.txt`); in `src/include/<core>` and
  `src/libs/<core>` anything that is not a header or a source. Headers inside the core folder are listed too.
- `-u` preprocesses every file of `sources.zon` with its flags (`zig c++ -E -M`) and lists the headers that no file includes
  and the sources that no group compiles, by library, in `src/include/<core>` and `src/libs/<core>`.
- `-s` lists the libraries of the core that exist in another core or in the shared folders (candidates to unify, see
  "Third-party libraries").
- `-r` deletes what `-l` and `-u` list, only inside the core's own folders (never the shared `src/include/<lib>`), and removes
  empty folders. It refuses to delete when a file does not preprocess, because the list of used headers would be incomplete.
- Order: fix the failures, run without `-r`, read the list, run with `-r`, build and run a game. Then do the "to unify" work.

**2. Comments:** `dport strip -k <core>`
- No code has comments: not in Zig, C, C++, GLSL or Python, and not the license headers of ported files. What is worth saying
  goes in the core's document; the license goes in `src/licenses`. Run it on every core when it is finished, and on every
  update of an upstream.
- It cleans `src/cores/<core>`, `src/include/<core>` and `src/libs/<core>` (or any `-p <file or folder>`; `-n` only counts).
- Every changed file is checked before it is written, with the lexer of its own language, and a file whose tokens change is not
  written (`VERIFY` on the error output): clang raw tokens for C, C++ and GLSL headers, the Zig tokenizer for Zig
  (`zig_tokens.zig`, built once into `~/.cache/frontend-tools`), `tokenize` for Python.
- A whole core of 3,219 files takes about one minute (`-j` sets the workers).
- A new language (Rust, for example) is one more entry of `LANGUAGES` in the script: its extensions, `strip(path, text)` and
  `verify(path, before, after)`, and the verifier uses the language's own lexer, never the stripper's own logic.

**3. Performance comparison:** `dport perf -k <core> -i <game> [-r <fps of the original>] [-o result.json]`
- It runs the frontend with `FRONTEND_PROFILE=1` for the time given (30 s after a 10 s warm-up) and prints draws per second,
  core runs per second, `core_run_frame` average and maximum, `get_frame` and draw. `-o` saves the run and `-b` compares a new
  run with a saved one (percent change, better or worse); extra frontend options go after `--` (`-- --vsync=off --fps=off`).
- The baseline is the original emulator on the same game and the same machine, with its own frame counter (`-r`), and the
  previous run of the core. The core's document keeps one table: game, original fps, core runs/s, `run` ms, `draws`/s, date.
- A core that is slower than the original is not finished: its document has an open item with the cause, measured before
  it is fixed.

## Third-party libraries
```
GLFW         window and input        src/licenses/glfw.md
miniaudio    audio                   src/licenses/miniaudio.md
Vulkan       graphics                src/licenses/vulkan.md
FSR          upscaling               src/licenses/fsr.md
libretro     core API for libretro   src/licenses/libretro.md
xbyak        x86 code generator      src/licenses/xbyak.md      Eden and PCSX2
simpleini    ini files               src/licenses/simpleini.md  Eden and PCSX2
```
- **Use the fewest libraries, and share them.** Before a core brings a library, look in `src/include` and `src/libs`: if it is
  there, the core uses that copy. A library that more than one core uses is one copy in `src/include/<lib>` and
  `src/libs/<lib>` (`xbyak`, `simpleini`, `boost`, `sirit`, `vulkanheaders`), the same version for all of them. A library that
  one core uses goes in `src/include/<core>/<lib>` and `src/libs/<core>/<lib>`; the day a second core needs it, it moves to
  the shared folders in that change. The files are few on purpose: no second copy of anything.
- **Two versions of one library.** The cores move to one version before the library is shared: take the newest that every
  core compiles with (headers of Vulkan, VMA and Zydis are backward compatible), and check each core's `sources.zon` still
  preprocesses with 0 failures and the core builds. A library is never copied from one core to another with changes. If a
  core cannot move yet, its copy stays in `src/include/<core>/<lib>`, and the document of the core lists it as "to unify".
- **System libraries** (`.libs` in `sources.zon`, like FFmpeg, zlib and zstd in the Eden core) count as shared and add no files;
  prefer them for big libraries that every Linux has.
- Folder depth: inside a library folder (`src/include/<lib>`, `src/libs/<lib>`) there are at most 2 levels of folders
  (`src/include/<lib>/<a>/<b>/file.h`), with no exceptions. A folder that holds only one folder does not exist: its
  content moves up one level and the `-I` flag in `sources.zon` is changed to match (`enet/include/enet/enet.h` is
  `enet/enet.h` with `-Isrc/include`). A path deeper than 2 levels is joined with `_` into the file name
  (`boost/asio/detail/impl/x.hpp` is `boost/asio/detail/impl_x.hpp`, `boost/algorithm/string/` is
  `boost/algorithm_string/`), and every `#include` of it, also the ones built by macros (`mpl/aux_/include_preprocessed.hpp`),
  is rewritten. `-Isrc/include` goes last in the flags, because `src/include/vulkan` is the frontend's own and must
  not hide `vulkanheaders`.
- Headers and sources mirror each other: `src/libs/<lib>/<a>/<b>/x.cpp` has the same folders as
  `src/include/<lib>/<a>/<b>/x.h` (`boost/filesystem/path.hpp` and `libs/boost/filesystem/path.cpp`). Only the code
  files move into `src/libs`; READMEs, `.vcxproj`, licenses and tests are deleted.
- A library of one core is in `src/include/<core>/<lib>` and `src/libs/<core>/<lib>` (`sony-ps2/fmt`,
  `nintendo-switch/tz`); the `3rdparty` and `externals` folders do not exist any more.
- Every library has its license in `src/licenses/<lib>.md`. The original emulators' licenses are in
  `src/licenses/eden.md` and `src/licenses/pcsx2.md`.
- A library, a header or a source that no file of any core uses is deleted: list them by preprocessing every file of the
  `sources.zon` with its flags (`zig c++ -E -M`) and comparing with `src/include` and `src/libs` (see `EDEN.md`).

## Folders
```
builders/        build scripts (zig build --build-file builders/build_desktop.zig --prefix builds -Doptimize=fast builds the
                 frontend and every core; add -Dcore=<name>, for example -Dcore=sony-ps2, to build only that core)
builds/          compiled output, one folder per operating system
src/main.zig     entry point
src/frontend/    the frontend (platform.zig, paths.zig, platform/, modules/)
src/cores/       one folder per machine, each with cpu/<host architecture>
src/include/     third-party libraries shared by cores, one folder per library, and src/include/<core>/ for the libraries
                 of only one core
src/libs/        third-party sources and binaries, one folder per library
src/licenses/    the license of every third-party library
docs/        these documents
```

## Todo
**Rule: write a todo when something has to be documented, created, changed or removed and it cannot be done at the moment it was
noticed.** Do not keep it in your head and do not guess to fill the gap. Write one line in the `TODO` of the document that owns it
(the core's document, or this list when it belongs to the frontend or to the rules), with:
- what has to be done, in one sentence that makes sense without the conversation;
- why it was not done now (waiting for a decision, for a measurement, for another part of the port);
- what has to be read or decided to close it.

The line starts with `TODO` so that `grep -rn TODO ../docs` lists everything open. When it is done, delete the line and write the result in the
document (a closed todo does not stay as history, git has it). A doc section that is only a placeholder says `TODO` and nothing else, never a guess.
Run the grep when you finish a core and when you start a session.

- TODO: order of the open work: (1) the N64 frame time against its original (`MUPEN64PLUS.md`); (2) the folder layout below;
  (3) the `.mkv` subtitles (`VIDEO.md`) and the PS4 items (`SHADPS4.md`: `.pkg`, system fonts and `sys_modules`, audio at
  other than 48 kHz).
- TODO: libraries that are still copied per core: `imgui`, `stb`, `zydis`, `zarchive`, `renderdoc`, `half` and `miniaudio`
  (`dport clean -s`). One copy since 2026-12-24, in `src/include/<lib>` and `src/libs/<lib>`: the Vulkan headers,
  VulkanMemoryAllocator, `xxhash`, `xbyak`, `zstd`, `fmt`, `zlib-ng`, `pugixml`; each core still compiles them with its own
  flags. A shared library builds with a missing source: after changing one, load every core that uses it with all symbols
  resolved (`RTLD_NOW`). `imgui` is to be removed, not unified (the interface is the frontend's job).
- TODO: the folder layout. Done on 2026-12-24: `sony-ps4`, `nintendo-switch` and `microsoft-360`. `dport check -k <core>` still
  reports `sony-ps2` (no `platforms/`, 18 folders below core depth 3), `file-mkv`, `file-mp4` and `file-webm` (no `cpu/`) and
  `nintendo-switch-2` (only a placeholder, no `core.zig`). To close: fix per core, building and running it after each.
- TODO: unused libraries. Done for `sony-ps2`, `sony-ps4` and `nintendo-switch` (2026-12-22). Still to check: `microsoft-360`
  and the frontend's own libraries (`glfw`, `miniaudio`, `plutovg`, `plutosvg`, `vulkan`, `libretro`) with `dport clean -u`;
  the Zig cores have no `sources.zon`, so their `src/libs` use is checked by hand.
- TODO: bring back the optimizations cut before the rule of "Goal" (owner, 2026-12-25): idle loop skipping (CPS3 and GBA done on 2026-12-26, `FBNEO.md`, `MGBA.md`) and the threaded renderer (`MEDNAFEN_SUPAFAUST.md`), and review the cut lists of the other cores for more. Not done: only the rule was changed. To close: port one at a time and measure each against the original; per game tables (`cps3_speedup_*`) stay forbidden until the owner decides.
- TODO: `dport check` still fails a core deeper than 3 folders and the `Code` rules call that an aim. Not done: only the documents were changed. To close: make the depth a warning in `dport.py`, and check `docs/CODE.md` and the core documents for the old `comptime` and empty `cpu/` folder rules.
- TODO: `RESOLUTION` above the size the game draws at in `sony-ps4` is experimental (up to 4x, `SHADPS4.md`; every other 3D core has any height). Not done: images of other sizes and shaders that address pixels are not scaled. To close: scale them.
- TODO: every core at least as fast as its original ("Goal"). Not done: some are slower; each core document has the numbers and its own TODO. To close: the N64 frame time first, then the others.
- TODO: save states in `microsoft-360`, `nintendo-switch` and `sony-ps4`; `nintendo-switch-2` has no core yet.
  The original Xenia has them (`xenia-project/xenia`, `Save`/`Restore` of the processor, GPU, audio, kernel and memory,
  about 1000 lines), but `xenia-edge`, which we ported, removed them and runs guest threads as fibers, so its thread
  part cannot be copied: it needs a way of its own to stop every fiber in guest code and to run again the kernel call a
  thread was waiting in. No original was found for Switch or PS4.
- TODO: antialiasing and texture filters in the emulator cores (owner, 2026-12-26): some may still smooth the picture or filter textures on their own. Not done: not surveyed yet. To close: go core by core, find every antialiasing, smoothing and texture filter the core adds by itself (not what the console's game asks of its hardware) and remove it, then look at each core in game.
- TODO: decide whether the draw rate is decoupled from the core's rate (a core at 60 on a 75 Hz display shows the same picture in 15 of every 75 draws) and whether the core run is paced by the display when VSYNC = ON. Not done because it needs a measurement on a second display; `FRONTEND_PROFILE=1` prints the numbers.
- TODO: apply the platform rule to the cores that exist. Today the code that talks to the operating system is mixed in the shared folders of the Switch, PS2, 360 and PS4 cores (and no arm64 or riscv64 code is written). Not done now because only the rule was asked for. To close: list the OS calls of each core (`grep -rn "mmap\|pthread\|__linux__\|_WIN32\|sigaction\|futex"`), move them into `platforms/linux`, and update the "Layout" of each core document. The PS4 core has the most: the memory manager, the signal handlers and the guest threads.
