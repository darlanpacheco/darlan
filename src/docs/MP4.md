## Core
`src/cores/file-mp4` (done 2026-12-21: H.264 and H.265 video, AAC audio, no subtitles; see "Player and file-mp4" in `VIDEO.md`). Own code. Reads `.mp4` only: the ISO base media container (`moov`, `trak`, `stbl`
tables, `mdat`), H.264 video through Vulkan Video and AAC audio. The library has 7 files: H.264 High, yuv420p or yuvj420p (full range), AAC-LC
or HE-AAC (SBR), or no audio. No subtitles, no fragmented files in the first version.

## Reader (`src/libs/mp4`, done 2026-12-21)
Own code. `mp4.zig` opens the bytes the frontend gave (`open(data, &movie)`, `close`) and returns up to 8 tracks. Each track has its kind (video,
audio, text), the codec's four letters (`avc1`, `mp4a`), the time scale and duration, the size of the picture or the channels and the rate,
the raw configuration box (`avcC`, `hvcC`, `esds`, `vpcC`, `av1C`, `dOps`: the payload, for the codec's own module to parse) and the list of
packets: offset, size, key frame, decode time and presentation time (decode time plus the `ctts` shift), in the time scale. `packet_bytes`
gives the bytes of a packet; nothing is copied. It reads `moov` (`tkhd`, `mdhd`, `hdlr`, `stsd`, `stsz`, `stsc`, `stco`/`co64`, `stts`,
`ctts`, `stss`). `probe.zig` is the test program: `zig build-exe src/libs/mp4/probe.zig` and run it with files; it prints each track and checks
that the decode times go up.

Test: the 7 library files. Packet counts of every track match `ffprobe -count_packets` (925/663, 650/931, 276, 1719/2467, 466/669, 537/385, 435/315).
Not tested for lack of a sample: `co64`, audio sample entries of version 1 and 2, `ctts` with negative shifts, 64-bit box sizes.

Audio: `src/libs/aac` (FAAD2 plus a wrapper), see `VIDEO.md` ("AAC").

## TODO
- TODO: the edit list (`elst`) is ignored, so presentation times start at 2 frames (`first pts 2000` at a scale of 60000) instead of 0 when the video has B-frames. To close: read `elst` and subtract its `media_time`.
- TODO: fragmented files (`moof`) give a track with no packets. Not done because no library file uses it. To close: read `mvex`, `moof`, `trun`.
- TODO: the whole core. To close: follow "Order" in `VIDEO.md` (`src/libs/mp4`, `src/libs/aac` and the H.264 part of `src/libs/vkvideo` are done; `player` and the core are next).
- TODO: `yuvj420p` is full-range YUV; the conversion shader must read the range from the stream's VUI.
