# Video
Plan of the video cores, written before any code. Three cores, one per kind of file, all own code (no emulator behind them):
`file-mkv` (`MKV.md`), `file-mp4` (`MP4.md`) and `file-webm` (`WEBM.md`). Like the image cores, they are `file-*` cores: the
frontend gives the bytes, the core only says what it reads. What is common lives in one place, `src/libs/` (one module per piece, below), and the
three `core.zig` stay small.

## Step 1 done: what the GPU decodes (2026-12-21, `vulkaninfo`)
The RTX 3050 (driver 620.85.02) reports `VK_KHR_video_queue`, `VK_KHR_video_decode_queue`, `VK_KHR_video_decode_h264`,
`VK_KHR_video_decode_h265`, `VK_KHR_video_decode_vp9` and `VK_KHR_video_decode_av1`, and a queue family with
`QUEUE_VIDEO_DECODE_BIT_KHR`. So the open question of `MKV.md` is answered: Vulkan Video can decode every codec of the library.

## What the library has
| Container | Files | Video | Audio | Subtitles |
|---|---|---|---|---|
| `.mkv` | 414 | HEVC Main 8 bits (52 of 52 sampled) | Opus | ASS (43) or PGS (9) |
| `.mp4` | 7 (`library/videos/women`) | H.264 High (yuv420p and yuvj420p) | AAC-LC, HE-AAC, or none | none |
| `.webm` | 0 | (VP8 or VP9 by the format) | (Vorbis or Opus by the format) | none |

## Libraries first, cores after
Each piece is its own module in `src/libs/`, written and tested alone (a test program reads a real file and checks the result), and the cores
only wire them. A core is `core.zig` with the name, the extension and a few lines that pick the container and the codecs.

| Module | What it does | Used by |
|---|---|---|
| `src/libs/mp4` | ISO BMFF reader: tracks, sample tables, codec configuration (`avcC`, `esds`), packets with timestamps | mp4 |
| `src/libs/matroska` | EBML reader: tracks, clusters, blocks, lacing, attachments, packets with timestamps | mkv, webm |
| `src/libs/aac` | FAAD2 (C, compiled with `zig cc`) plus `aac.zig`: AAC-LC and HE-AAC (SBR) to float PCM: done, see "AAC" below | mp4 |
| `src/libs/opus` | libopus (C, decoder only, compiled with `zig cc`) to 48 kHz float PCM: done, see "Opus" below | mkv, webm |
| `src/libs/vorbis` | libvorbis (C, `zig cc`) plus `vorbis.zig`: Vorbis to float PCM: done, see `WEBM.md` | webm |
| `src/libs/vkvideo` | Vulkan Video decode: session, parameter sets, decoded picture buffer, queue; H.264, H.265 and VP9 done (see "Vulkan Video" below and `WEBM.md`) | all |
| `src/libs/subtitle` | PGS and ASS (embedded fonts, TrueType rasterizer) | mkv |
| `src/libs/player` | the clock (audio is the master), the frame queue, pause and seek, the viewer's navigation and buttons (`VIEWER.md`) | all |

Every reader gives the same packet type (track, timestamp, bytes, key frame), so `player` does not know which container it plays.
The build gives the modules to every `file-*` core, like `viewer`.

## Opus (`src/libs/opus`, done 2026-12-21)
The decoder of libopus, not ported to Zig: the C sources are compiled as they are (the same rule as the Eden: third-party sources in `src/libs/<lib>`,
headers in `src/include/<lib>`). Source: `https://github.com/xiph/opus`, commit `02ba31e11009478dfde4a0604f2e56a8cefd7548` (2026-12-18), BSD-3-Clause
(`src/licenses/libopus.md`). Kept: `src/opus.c`, `opus_decoder.c`, `extensions.c`; the CELT files of the decoder (plus `entenc.c`, which the
decoder links against); the SILK decoder files and the resampler. Cut: the encoder, the multistream, projection and repacketizer files, the analysis
and MLP, DNN, DRED and OSCE, the SIMD folders of x86 and ARM (generic C only), the fixed-point build (float build). Every comment was removed (`strip_comments.py`).
Flags of the build: `-DOPUS_BUILD -DVAR_ARRAYS -DHAVE_LRINTF -DHAVE_LRINT` and `-Isrc/include/opus`; the `sources.zon` of `file-mkv` and `file-webm`
will list the files when those cores exist. The header folder is flat (62 headers, no name clashes between `celt`, `silk` and `include`).
`src/libs/opus/probe.zig` is the test: it reads the Opus track of an `.mkv` with `matroska`, decodes every packet with `opus_decode_float` (48 kHz, pre-skip
dropped) and writes the PCM. For `Dragon Ball KAI - 110` (2 channels, 69366 packets) the PCM is 55 dB above the noise against the PCM `ffmpeg` writes for
the same track (its own Opus decoder, so the two are close and not equal); the lengths differ by 656 floats, because `ffmpeg` reports "Error parsing Opus
packet header" on one packet and our decoder decodes all of them.

## AAC (`src/libs/aac`, done 2026-12-21)
FAAD2, not ported: the C decoder compiled as it is. Source: `https://github.com/knik0/faad2`, commit `a335040022e14ff9b6c54bbd459590d4c7edffe8` (2026-10-23), license
GPL-2.0 (`src/licenses/faad2.md`, same family as the other cores). Kept: every file of `libfaad` except `drm_dec.c` (no DRM); AAC-LC, SBR and PS are in; the
float build. The headers are in `src/include/faad` (and `codebook/`). Flags: `-DHAVE_INTTYPES_H=1 -DHAVE_MEMCPY=1 -DHAVE_STRING_H=1 -DAPPLY_DRC -DHAVE_LRINTF=1 -DPACKAGE_VERSION="2.11"`
and `-Isrc/include/faad`. Comments removed. `aac.zig` is the wrapper (own code): `audio_specific_config(esds)` finds the decoder configuration inside the `esds` box of
`mp4`, `open`, `decode` (one packet in, the interleaved float samples out, already between -1 and 1, valid until the next call) and `close`. The decoder returns no
samples for the first packet (its priming); the player must skip it.
Test (`src/libs/aac/probe.zig`): the 6 `.mp4` files with audio decode with 1 empty packet each. Against the PCM `ffmpeg` writes, shifted by the 2048 floats of priming,
the SNR is 37, 35, 31, 71 and 134 dB (the two decoders differ in rounding). The sixth file (HE-AAC, `SaveInta...`) is silent (peak 0.0), so it proves nothing about SBR.

## Vulkan Video (`src/libs/vkvideo`, H.264 and H.265 done 2026-12-21)
Own code. Files: `types.zig` (the `StdVideo*` structs written by hand, because `translate-c` turns every struct with bitfields into an opaque type; the flag
bits are constants), `h264.zig` (bit reader, SPS, PPS and slice header parsers, picture order count types 0, 1 and 2, the DPB marking: sliding window and all
six memory management operations), `decoder.zig` (the Vulkan side), and two test programs. The decoder takes a `Context` (instance, physical device, device, a queue
of a family with `VK_QUEUE_VIDEO_DECODE_BIT_KHR`, `vkGetInstanceProcAddr`) and the `avcC` bytes of the track: `open`, then `decode(packet, &frame)` for every packet of the
track in file order. It loads every function through the proc addr; the module `vulkan` (the translated `vulkan_core.h`) is given by the build.
How it works: one decode session, one image with one array layer per DPB slot (the output picture is the DPB slot: the GPU reports `DPB_AND_OUTPUT_COINCIDE`),
the slice NAL units of a packet are copied to a host-visible bitstream buffer with a `00 00 01` start code before each one, the driver reads the slice headers itself
(reference list order, modification, weights), so the library only has to tell it which slots hold references and each one's frame number and picture order count. After the decode the
picture is copied to a host buffer (`readback`, NV12) only for the test; the core will sample the image instead.
Two things the driver needs that the spec text does not make obvious: every decoded picture has a setup slot, also when it is not a reference (without it the driver
answers `VK_ERROR_INVALID_VIDEO_STD_PARAMETERS_KHR`), and the field flags of a frame's reference info are 0 (with both set, B pictures decode wrong).
Test: `decode_probe.zig` makes its own device on the decode queue, decodes a whole `.mp4` and prints one MD5 per frame in display order; `ffmpeg -f framemd5` gives the
same list. All 7 library files match, frame for frame, bit for bit: 276, 925, 1719, 537, 650, 466 and 435 frames, B pyramids and all. `parse_probe.zig` runs only the parsers
and the DPB, without a GPU. Build line of the test: `zig translate-c src/include/vulkan/vulkan_core.h -Isrc/include -lc > vulkan_c.zig`, then
`zig build-exe -lc -lvulkan --dep vulkan --dep mp4 -Mroot=src/libs/vkvideo/decode_probe.zig -Mvulkan=vulkan_c.zig -Mmp4=src/libs/mp4/mp4.zig`.

### H.265 (done 2026-12-21)
`open(decoder, context, codec, config)` takes `codec_h264` or `codec_h265` and the `avcC` or `hvcC` bytes (the `CodecPrivate` of Matroska is the same payload). New files:
`bits.zig` (bit reader and the emulation-prevention removal, shared with `h264.zig`), `h265.zig` (VPS, SPS, PPS, the first slice header of an access unit, short-term
reference picture sets with the inter-RPS derivation, long-term entries from the SPS and from the slice, scaling lists with the default tables, picture order count with
`prevTid0Pic` and `NoRaslOutputFlag`, the reference picture set that marks the DPB, RASL pictures skipped after a first CRA/BLA), and the `H265*` structs and flag bits in `types.zig`.
The driver decodes the slices itself; the library gives it the DPB slot of every picture of `StCurrBefore`, `StCurrAfter` and `LtCurr`, the POC, and the number of bits of the
RPS written in the slice header. `Frame.shown` is false for a skipped RASL picture or `pic_output_flag` 0: the player must not show it. The DPB has `max_dec_pic_buffering_minus1 + 2` slots
(one more than the stream says, for the picture being decoded). `decoder.zig` records the commands in one `run` function for both codecs.
Limits (the library is Main, 8 bits, 4:2:0): a stream with another chroma format or bit depth, range extensions, or a PPS extension makes `open` fail. The VUI is read only
up to the video signal type (`full_range`, `matrix` in the SPS entry, for the colour conversion of the core). Tiles and entropy sync are passed on to the driver, never exercised by a file of the library.
Test: `decode_probe.zig` now reads `.mp4` and `.mkv`. 3600 frames of three `.mkv` files (a 480p and two 1080p, first 1200 packets each) match `ffmpeg -map 0:v:0 -f framemd5` bit for bit, 0 failures
(the H.264 files still match). `parse_probe_h265.zig` runs the parsers and the DPB without a GPU.
Not done now because not needed by the library: the whole 414-file run, field/10-bit/4:4:4 streams, dependent slice segments and a second slice header (the first one gives everything the driver needs),
decoding that starts at a CRA with leading pictures in the middle of a file (seek), long-term pictures (no file of the sample uses them). To close: run `decode_probe` over every `.mkv` and compare with `ffmpeg`; add `Cues`
to `matroska` for seek.

## Player and file-mp4 (done 2026-12-21)
`src/libs/player` is the whole Core API of a video core (like `viewer` for the image cores): `player.zig` (the `core_*` exports), `convert.zig` and `shaders/convert.comp`
(compute: the decoder's NV12 buffer to an RGBA8 image, BT.601, BT.709 or BT.2020 and limited or full range, crop applied). A core gives it a `Source` (packets with time in
nanoseconds, the codec configuration, the audio track) with `open(data, *Source)`, `audio_open`, `audio_decode`, `audio_close` and `close`; `src/cores/file-mp4/core.zig` is 100 lines.
How it plays: the frontend calls `core_run_frame` at the frame rate of the file (found from the first and last presentation time; the frontend reads `core_get_info` again after `core_load`).
Every call decodes until 5 pictures wait, shows the one with the smallest presentation time (display order), and makes the audio of that frame's duration (48 kHz stereo,
linear resampling from the track rate, 5.1 folded to stereo). Audio and video advance together, so they stay in sync without a clock. The converted pictures live in a ring of 8 images; the core
publishes one with `core_get_vulkan_frame`. Decode runs on the frontend's decode queue, the conversion on its second queue; the decoder's frame buffer is shared by both families (`CONCURRENT`).
Buttons: the table of `src/libs/controls` that the image cores use too (`BINDS.md`): Start pauses, Right and Left seek 10 s, X and Y seek 60 s. A seek goes to the key frame before the target, decodes forward and drops the pictures before the target.
When the file ends the core raises the "next content" edge (`core_take_edge`), so a launcher list moves on.
Build: a core's `sources.zon` has a `.modules` list (one string per module: `name root-file deps`; `vulkan` is the translated header, `shaders <folder>`) next to the C files (FAAD2 for `file-mp4`).
`file-mkv` (2026-12-21): the same player with `matroska` and `src/libs/opus/opus.zig` (the wrapper: `open(OpusHead)`, `decode`, pre-skip dropped, mono and stereo only, mapping family 0). Runs HEVC 720p and two 1080p anime files of the library at 24 runs per second, 1.0 to 1.9 ms per frame, no Xid. Not done now: subtitles (`subtitle`: PGS, then ASS with fonts), seek by `Cues`, Opus with more than 2 channels. `frontend.py` sends `.mp4` to `file-mp4` since 2026-12-21; `.webm` goes to `file-webm`; `.mkv` also goes to `file-mkv` in `frontend.py` (set by the user), which has no subtitles yet.
Test (as Arcadia launches it, `mangohud` and without): 7 `.mp4` files of the library played 8 s each, at 12, 30 and 60 runs per second (their own rates), 0.7 to 2.7 ms per frame, no Xid; a screenshot showed the right picture and colours. After that only files made with ffmpeg are used for tests (24 fps `testsrc2`, H.264 + AAC and HEVC + Opus).
Not done now: no listening test of the audio (only that it runs); HE-AAC is unverified (the one file is silent); the converter samples chroma with the nearest pixel; a file with a variable frame rate plays at the average rate;
`elst` is ignored (video starts 2 frames late against the audio in files with an edit list); H.264 colour matrix is a guess by height (the VUI is not read) and `yuvj` files are shown with the limited range.
To close: listen to a file, read the H.264 VUI, use the `elst`.

## Changes the frontend needs (the other cores keep working)
- Done 2026-12-21, `src/frontend/platform/desktop/gpu.zig`: on the fixed device (no `core_get_vulkan_needs`) it enables `synchronization2` and the four video extensions
  when the GPU has them, creates a queue in a decode family and gives it in the context (`video_queue`, `video_queue_family`, feature bit 16). The context only grew at the end, so
  the cores that read the old shorter struct are unaffected. Built and run with `file-png` (the window stays open, no Xid). Not run yet with a video core, because none exists.
  A video core does not export `core_get_vulkan_needs`, so it can be opened in the middle of a launcher run (the "open it alone" rule does not apply to it).
- Done another way: the DPB image stays exclusive to the decode queue; the decoded picture is copied to a buffer shared by both families (`CONCURRENT`) and the converter reads it.
- Done: `core_get_info` is read again after `core_load` (`src/frontend/modules/native.zig`), because the frame rate and size are known only after the file is parsed.

## Order
1. `mp4` (done, see `MP4.md`) and `matroska` (done, see `MKV.md`) readers, each with a test program that lists the tracks and packets of every library file.
2. `opus` and `aac` (done), `vorbis`, each tested against the PCM of `ffmpeg` on the same file.
3. `vkvideo`: H.264, H.265 and VP9 (done).
4. `player`, then the three cores (`file-mp4` first), then `subtitle` for `file-mkv`.
5. A core is done only after running as Arcadia launches it (`mangohud <frontend> --core ...`), several runs, `Xid` checked.

## Decisions
- One kind of file per core: `file-mkv` is `mkv`, `file-mp4` is `mp4`, `file-webm` is `webm`. The core picks the codec by the file, never by the extension alone.
- No options, no track switching: the tracks flagged default are used. A GPU that lacks the codec refuses the file; there is no CPU fallback.
- `.mkv` and `.webm` share the `matroska` module (WebM is a subset of Matroska).

## TODO
- TODO: subtitles (`subtitle`: PGS first, then ASS with the fonts embedded in the `.mkv`) are not written, so `.mkv` still plays in mpv (52 of 52 sampled files have ASS or PGS). Not done now because it is a large piece of its own: PGS needs the segment parser, the composition (palette, objects, windows) and a drawing pass over the video; ASS needs a TrueType rasterizer and the style, position and override tags. To close: write `src/libs/subtitle` with a test that renders one file's subtitles to a PNG, give the player a subtitle track, then change `.mkv` in `frontend.py` to `(CORE, "file-mkv")`.
- TODO: the Opus test covers one file with 2 channels. To close: run the probe on a mono file (`Dragon Ball - 001`) and compare with `ffmpeg`, and decide what the player does with packets the decoder reports as errors.
- TODO: `vkvideo` H.264 handles only progressive frames, 8 bits, 4:2:0 and one slice group. Field pictures (PAFF), MBAFF, frame number gaps, 10-bit, 4:2:2 and the SPS/PPS that change in the middle of a stream (the code that updates the session parameters is written and never ran) are refused or untested. No library file needs them. To close: make test files with `x264 --interlaced` and compare with `framemd5`.
- TODO: `vkvideo` waits for the GPU after every picture and copies it to a buffer that the converter reads. It works (1 to 3 ms per frame) but a 4K file may not keep 24 fps. To close: measure a 4K sample made with ffmpeg and, if needed, decode ahead without waiting.
- TODO: the speed was not measured. The test took 4 minutes for 1719 frames of 1080x1770, but the time is the MD5 and the copy of the test, not the decoder.
- TODO: SBR (HE-AAC) is not verified: the only HE-AAC file in the library is silent. To close: make an HE-AAC file with `ffmpeg` (`-c:a libfdk_aac -profile:a aac_he` or `libaom`) and compare, and check the sample rate the decoder reports (44100 on the silent file; the length differs from `ffmpeg` by 6020 floats).
- TODO: `file-webm` has no sample in the library (0 `.webm`); it was tested with files made by `ffmpeg` (`WEBM.md`).
- TODO: Arcadia plays `.mp4` with `file-mp4` (2026-12-21); `.mkv` and `.webm` stay on mpv (`VIDEO_COMMAND` in `frontend.py`) until `file-mkv` has subtitles and `file-webm` is tested.
