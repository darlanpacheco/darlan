## Core
`src/cores/file-mkv` (not started: this file is the plan, written before any code). Own code, no emulator behind it. It
will read `.mkv` files only and play video, audio and subtitles through the Core API. Arcadia plays `.mkv` with mpv
today (`VIDEO_COMMAND` in `arcadia/frontend.py`); when the core works, the rule becomes `".mkv": (CORE, "file-mkv")`.

## What the library needs
414 `.mkv` files in `library/animes`, `movies` and `videos`. A sample of 52 (one in eight) is uniform:
- video HEVC Main, 8 bits, yuv420p (all 52)
- audio Opus (all 52)
- subtitles ASS (43) or PGS bitmaps, `hdmv_pgs_subtitle` (9)

So the first version needs: the Matroska container, an HEVC decoder, an Opus decoder, PGS and ASS subtitles. Nothing
else (H.264, VP9, AV1, AAC, FLAC, mp4) is needed by the library today.

## Plan and order
1. **The frontend reports whether the GPU decodes HEVC** (prints it, needs no core). It answers the biggest open
   question before any investment. `vulkaninfo` is not installed here, so it was never checked; the GPU is an RTX 3050,
   which should support it.
2. **Container and audio.** Matroska (EBML: segment, tracks, clusters, blocks, lacing, timestamps, attachments) and
   Opus (SILK and CELT, ported from libopus, BSD-3-Clause: license file in `src/licenses`, every comment removed,
   48 kHz stereo signed 16-bit out). Test: a file plays its sound.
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
- Core name `file-mkv`, extension `mkv` only (one kind of file per core).
- No options of its own, no toggles: the video, audio and subtitle tracks flagged as default in the file are the ones
  used. No track switching.
- A GPU without HEVC decode refuses the file ("no hevc decode"); the core does not fall back to the CPU.
- Fallback font for ASS when the file embeds none: the core cannot open files, so it names one with `core_get_system`
  and the frontend reads it from `~/.config/frontend/system/file-mkv/<name>` (the user puts a `.ttf` there). Without
  it only embedded fonts render.

## Open questions
- Vulkan Video (small, fast, depends on the GPU and on driver behavior) or an HEVC decoder in Zig on the CPU (no GPU
  dependency, but thousands of lines and it needs SIMD and threads for 1080p in real time). The recommendation is
  Vulkan Video; the user has not confirmed it. Step 1 decides it.
- Seeking and pause (the button mask can carry them: Left and Right to seek, A to pause), and whether they count as
  extras under the "no extras" rule.
- The hard part is step 3: the decoded picture buffer, reference lists and picture order count, and each driver's
  quirks. It can only be judged by running one of the user's files.

## Source
Nothing is ported yet. The Opus step will list the exact libopus version, commit and date here when it starts.
