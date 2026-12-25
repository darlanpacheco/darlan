## Core
`src/cores/file-mkv` (first version done 2026-12-21: HEVC and Opus play, no subtitles and no seek by `Cues` yet; the rest of this file is the plan; the plan common to the three video cores is `VIDEO.md`). Own code, no emulator behind it. It
will read `.mkv` files only and play video, audio and subtitles through the Core API. Arcadia plays `.mkv` with mpv
today (`VIDEO_COMMAND` in `arcadia/frontend.py`); when the core works, the rule becomes `".mkv": (CORE, "file-mkv")`.

## What the library needs
414 `.mkv` files in `library/animes`, `movies` and `videos`. A sample of 52 (one in eight) is uniform:
- video HEVC Main, 8 bits, yuv420p (all 52)
- audio Opus (all 52)
- subtitles ASS (43) or PGS bitmaps, `hdmv_pgs_subtitle` (9)

So the first version needs: the Matroska container, an HEVC decoder, an Opus decoder, PGS and ASS subtitles. Nothing
else (H.264, VP9, AV1, AAC, FLAC, mp4) is needed by the library today.

## Reader (`src/libs/matroska`, done 2026-12-21)
Own code, shared with `file-webm`. `matroska.zig` opens the bytes the frontend gave (`open(data, &movie)`, `close`): up to 16 tracks (kind,
number, codec id such as `V_MPEGH/ISO/HEVC`, language, default flag, picture size or channels and rate, default frame duration, the codec
private data and the header-stripping bytes of `ContentCompression`), the attachments (name, mime, bytes: the fonts of the ASS files) and
the packets of every track. A packet is the same record as in `src/libs/mp4`: offset, size, key frame, decode and presentation time; here the time is
in nanoseconds (`timescale` is 1000000000) and decode equals presentation, because Matroska stores no decode time. Lacing (Xiph, EBML and fixed),
`SimpleBlock`, `BlockGroup` (a block with a `ReferenceBlock` is not a key frame), 8-byte sizes and clusters of unknown size are read.
`probe.zig` is the test program.

Test: 7 library files (one in sixty), `ffprobe -count_packets` matches every track (HEVC 34811, Opus 72624, ASS 277, PGS 576, ...).

## Plan and order
1. **Does the GPU decode HEVC?** Done on 2026-12-21 with `vulkaninfo`: yes, the RTX 3050 reports `VK_KHR_video_decode_h265` (and h264, vp9, av1). See `VIDEO.md`.
2. **Container and audio.** Matroska (EBML: segment, tracks, clusters, blocks, lacing, timestamps, attachments) and
   Opus (done: the C decoder of libopus compiled with `zig cc`, see `VIDEO.md`; 48 kHz float out, the player converts to signed 16-bit). Test: a file plays its sound.
3. **HEVC video through Vulkan Video** (the GPU decodes). The core only parses what Vulkan needs: VPS, SPS, PPS, slice
   headers, reference picture sets, picture order count and the decoded picture buffer. The standard headers are
   already in `src/include/vulkan/vulkan_video_codec_h265std*.h`. The decoded picture is NV12; a shader in the core's
   `shaders/` converts it to RGB (BT.709) and the core returns it as a Vulkan image, like the 3D cores.
4. **Subtitles.** PGS first (run-length bitmaps, simple). Then ASS: dialogue text with styles, colors, outline and
   shadow, `\an`, `\pos`, fade, fonts embedded in the MKV attachments, so a TrueType rasterizer written in Zig. No
   karaoke and no vector drawing in the first version.

## Changes the frontend needs (all optional symbols, so the other cores keep working untouched)
- Vulkan: enable `VK_KHR_video_queue`, `VK_KHR_video_decode_queue` and `VK_KHR_video_decode_h265` and create a queue
  of a family with `VK_QUEUE_VIDEO_DECODE_BIT_KHR`; hand it to the core in the `core_set_vulkan` context (or a new
  optional `core_set_vulkan_video`). The device is created in `src/frontend/platform/desktop/gpu.zig`.
- Read `core_get_info` again after `core_load`: today it is read before, and the frame rate of a video is only known
  after the file is parsed.
- Document each change in `INFRASTRUCTURE.md` in the same change as the code.

## Decisions already taken
- Core name `file-mkv`, extension `mkv` and `webm` for now (`file-webm` will take `webm` when VP9 exists). Done: `core.zig` (picks the HEVC track and the Opus track, default flag first), `sources.zon` (the modules and libopus without `LP_variable_cutoff.c`, an encoder file that needs a file we cut and that no decoder code calls).
- No options of its own, no toggles: the video, audio and subtitle tracks flagged as default in the file are the ones
  used. No track switching.
- A GPU without HEVC decode refuses the file ("no hevc decode"); the core does not fall back to the CPU.
- Fallback font for ASS when the file embeds none: the core cannot open files, so it names one with `core_get_system`
  and the frontend reads it from `~/.config/frontend/system/file-mkv/<name>` (the user puts a `.ttf` there). Without
  it only embedded fonts render.

## Open questions
- Vulkan Video (small, fast, depends on the GPU and on driver behavior) or an HEVC decoder in Zig on the CPU (no GPU
  dependency, but thousands of lines and it needs SIMD and threads for 1080p in real time). Step 1 decided it: Vulkan Video.
- Seeking and pause (the button mask can carry them: Left and Right to seek, A to pause), and whether they count as
  extras under the "no extras" rule.
- The hard part is step 3: the decoded picture buffer, reference lists and picture order count, and each driver's
  quirks. It can only be judged by running one of the user's files.

## TODO
- TODO: the cue index (`Cues`) is not read, so there is no seek yet. To close: read `Cues` into a time-to-offset table.
- TODO: some files flag their only audio track as not default (`default false` on Opus). To close: when no track of a kind is flagged, take the first one.
- Header stripping (`ContentCompression` 3) is prepended to every packet by the player, in `file-mkv` and `file-webm`. Not built
  or tested: no library file uses it.

## Source
Nothing is ported. Opus is libopus compiled as it is: repository, commit and date are in `VIDEO.md` ("Opus").
