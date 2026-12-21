## Core
`src/cores/file-webm` (done 2026-12-21). Own code. Reads `.webm` only: Matroska restricted to what WebM allows (`src/libs/matroska`), VP9 profile 0 (8 bits, 4:2:0) through Vulkan Video and Vorbis or Opus audio. VP8 is not decoded
(the GPU has no VP8 decoder; a file with it is refused). The core is the same player as `file-mkv` (`src/libs/player`): `core.zig` picks the `V_VP9` track and the first Opus or Vorbis track
(default flag first), `sources.zon` lists the modules (`vkvideo`, `player`, `controls`, `matroska`, `opus`, `vorbis`) and the C files (libopus without `LP_variable_cutoff.c`, libvorbis, `bitwise.c` of libogg).

## VP9 (`src/libs/vkvideo/vp9.zig`)
The driver decodes the compressed header and the tiles; the library parses the uncompressed header (frame type, size, reference indices and sign bias, interpolation filter, loop filter and its deltas that last across frames,
quantizer, segmentation, tiles, the size of the compressed header), keeps the 8 reference slots of VP9 mapped to the 9 DPB slots, splits superframes (hidden alt-ref frame and visible frame in one packet) and handles `show_existing_frame`
(the picture is copied again to the frame buffer). `UsePrevFrameMvs` follows libvpx. The first packet of the track is the codec configuration of `vkvideo` (it holds the keyframe that gives the size).
The frontend asks for `VK_KHR_video_decode_vp9` and the feature `videoDecodeVP9` when the GPU has them (feature bit 17 of the context).
Test: `decode_probe` reads `.webm` and prints one MD5 per shown frame; `ffmpeg -f framemd5` gives the same list. Three files made with `ffmpeg` (`libvpx-vp9`) match bit for bit: 640x360 with alt-ref and superframes (288 frames),
1280x720 with 4 tile columns and `aq-mode 3` segmentation (240), 1920x1080 with 4 tile columns, 2 tile rows and error resilient mode (240). Played through the frontend: 24 and 30 runs per second, 0.5 to 2.2 ms per frame, no Xid.

## Vorbis (`src/libs/vorbis`)
libvorbis (decoder files and the analysis files its block code links; encoder, `vorbisenc` and `vorbisfile` not included) and the bit reader of libogg, compiled with `zig cc`; the headers are flat in `src/include/vorbis`
(the `<ogg/...>` and `<vorbis/...>` includes became `"..."`, and `config_types.h` is written by hand with `stdint.h`). Source: `https://github.com/xiph/vorbis` commit `1b75110b5a2754ba1931d82dd83cb822b266a21d` and
`https://github.com/xiph/ogg` commit `06a5e0262cdc28aa4ae6797627a783b5010440f0`, BSD-3-Clause (`src/licenses/libvorbis.md`, `vorbis-notices.md`). `vorbis.zig` is the wrapper: `open(CodecPrivate)` (the three Xiph-laced headers), `decode(packet)`
(interleaved floats at the file's rate, 5.1 reordered to the order of Opus and AAC). Test: `src/libs/vorbis/probe.zig`; for a stereo 44.1 kHz file the PCM is 137 dB above the difference to the PCM of `ffmpeg`, no shift.

## TODO
- TODO: VP9 is tested only with profile 0 and a constant frame size. Profiles 1 to 3 (4:4:4, 10 bits) and a stream whose frame size changes (resize, scaled references) are refused. Not done now because no file needs them and the converter reads 8-bit NV12. To close: make test files with `libvpx-vp9 -profile 2` and `-vf scale` steps, and handle P010 and a new image size.
- TODO: VP9 frames with an odd width or height are untested (the frame buffer rounds the size up to even). To close: test a 641x361 file.
- TODO: VP8 `.webm` files are not played. To close: a CPU decoder, only if a file needs it.
- TODO: the Vorbis test covers one stereo file; mono, 5.1 and a rate other than 44.1 or 48 kHz are untested. To close: make files with `ffmpeg -ac 1` and `-ac 6`.
