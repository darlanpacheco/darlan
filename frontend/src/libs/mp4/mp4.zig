const std = @import("std");

pub const kind_other: u8 = 0;
pub const kind_video: u8 = 1;
pub const kind_audio: u8 = 2;
pub const kind_text: u8 = 3;

pub const tracks_maximum = 8;
pub const config_maximum = 4096;

pub const Packet = struct {
    offset: u64,
    size: u32,
    key: bool,
    decode: i64,
    present: i64,
};

pub const Track = struct {
    kind: u8,
    id: u32,
    codec: [4]u8,
    timescale: u32,
    duration: u64,
    width: u32,
    height: u32,
    channels: u32,
    sample_rate: u32,
    config_kind: [4]u8,
    config: []const u8,
    packets: []Packet,
};

pub const Movie = struct {
    data: []const u8,
    tracks: [tracks_maximum]Track,
    track_count: usize,
};

const Box = struct {
    kind: u32,
    start: usize,
    end: usize,
};

fn cc(name: *const [4]u8) u32 {
    return std.mem.readInt(u32, name, .big);
}

fn u16be(data: []const u8, position: usize) u32 {
    return std.mem.readInt(u16, data[position..][0..2], .big);
}

fn u32be(data: []const u8, position: usize) u32 {
    return std.mem.readInt(u32, data[position..][0..4], .big);
}

fn u64be(data: []const u8, position: usize) u64 {
    return std.mem.readInt(u64, data[position..][0..8], .big);
}

fn box_at(data: []const u8, position: usize, limit: usize) ?Box {
    if (position + 8 > limit) {
        return null;
    }
    var size: u64 = u32be(data, position);
    const kind = u32be(data, position + 4);
    var header: u64 = 8;
    if (size == 1) {
        if (position + 16 > limit) {
            return null;
        }
        size = u64be(data, position + 8);
        header = 16;
    } else if (size == 0) {
        size = limit - position;
    }
    if (size < header or position + size > limit) {
        return null;
    }
    return Box{ .kind = kind, .start = position + @as(usize, @intCast(header)), .end = position + @as(usize, @intCast(size)) };
}

fn find_child(data: []const u8, parent: Box, kind: u32) ?Box {
    var position = parent.start;
    for (0..1 << 20) |_| {
        if (box_at(data, position, parent.end)) |box| {
            if (box.kind == kind) {
                return box;
            }
            position = box.end;
        } else {
            return null;
        }
    }
    return null;
}

fn allocate_packets(count: usize) []Packet {
    return if (std.heap.page_allocator.alloc(Packet, count)) |value| value else |_| @panic("memory error");
}

fn allocate_bytes(count: usize) []u8 {
    return if (std.heap.page_allocator.alloc(u8, count)) |value| value else |_| @panic("memory error");
}

pub fn close(movie: *Movie) void {
    for (0..movie.track_count) |index| {
        const track = &movie.tracks[index];
        if (track.packets.len > 0) {
            std.heap.page_allocator.free(track.packets);
        }
        if (track.config.len > 0) {
            std.heap.page_allocator.free(@constCast(track.config));
        }
        track.packets = &.{};
        track.config = &.{};
    }
    movie.track_count = 0;
}

pub fn open(data: []const u8, movie: *Movie) bool {
    movie.data = data;
    movie.track_count = 0;

    var moov: ?Box = null;
    var position: usize = 0;
    for (0..1 << 20) |_| {
        if (box_at(data, position, data.len)) |box| {
            if (box.kind == cc("moov")) {
                moov = box;
                break;
            }
            position = box.end;
        } else {
            break;
        }
    }

    const movie_box = if (moov) |value| value else return false;

    position = movie_box.start;
    for (0..1 << 20) |_| {
        if (box_at(data, position, movie_box.end)) |box| {
            position = box.end;
            if (box.kind != cc("trak")) {
                continue;
            }
            if (movie.track_count >= tracks_maximum) {
                break;
            }
            const track = &movie.tracks[movie.track_count];
            track.* = Track{
                .kind = kind_other,
                .id = 0,
                .codec = .{ 0, 0, 0, 0 },
                .timescale = 0,
                .duration = 0,
                .width = 0,
                .height = 0,
                .channels = 0,
                .sample_rate = 0,
                .config_kind = .{ 0, 0, 0, 0 },
                .config = &.{},
                .packets = &.{},
            };
            if (read_track(data, box, track)) {
                movie.track_count = movie.track_count + 1;
            } else {
                close(movie);
                return false;
            }
        } else {
            break;
        }
    }

    return movie.track_count > 0;
}

fn read_track(data: []const u8, trak: Box, track: *Track) bool {
    if (find_child(data, trak, cc("tkhd"))) |tkhd| {
        if (tkhd.end - tkhd.start >= 24) {
            const version = data[tkhd.start];
            track.id = if (version == 1) u32be(data, tkhd.start + 20) else u32be(data, tkhd.start + 12);
        }
    }

    const mdia = if (find_child(data, trak, cc("mdia"))) |value| value else return false;
    const mdhd = if (find_child(data, mdia, cc("mdhd"))) |value| value else return false;
    const hdlr = if (find_child(data, mdia, cc("hdlr"))) |value| value else return false;
    const minf = if (find_child(data, mdia, cc("minf"))) |value| value else return false;
    const stbl = if (find_child(data, minf, cc("stbl"))) |value| value else return false;

    if (mdhd.end - mdhd.start < 24 or hdlr.end - hdlr.start < 12) {
        return false;
    }
    if (data[mdhd.start] == 1) {
        if (mdhd.end - mdhd.start < 32) {
            return false;
        }
        track.timescale = u32be(data, mdhd.start + 20);
        track.duration = u64be(data, mdhd.start + 24);
    } else {
        track.timescale = u32be(data, mdhd.start + 12);
        track.duration = u32be(data, mdhd.start + 16);
    }

    const handler = u32be(data, hdlr.start + 8);
    if (handler == cc("vide")) {
        track.kind = kind_video;
    } else if (handler == cc("soun")) {
        track.kind = kind_audio;
    } else if (handler == cc("sbtl") or handler == cc("text") or handler == cc("subt")) {
        track.kind = kind_text;
    } else {
        track.kind = kind_other;
    }

    if (find_child(data, stbl, cc("stsd"))) |stsd| {
        read_description(data, stsd, track);
    }

    return read_samples(data, stbl, track);
}

fn read_description(data: []const u8, stsd: Box, track: *Track) void {
    if (stsd.end - stsd.start < 16) {
        return;
    }
    const entry = if (box_at(data, stsd.start + 8, stsd.end)) |value| value else return;
    const format = data[entry.start - 4 .. entry.start];
    @memcpy(&track.codec, format);

    var children = entry.start;
    if (track.kind == kind_video) {
        if (entry.end - entry.start < 78) {
            return;
        }
        track.width = u16be(data, entry.start + 24);
        track.height = u16be(data, entry.start + 26);
        children = entry.start + 78;
    } else if (track.kind == kind_audio) {
        if (entry.end - entry.start < 28) {
            return;
        }
        const version = u16be(data, entry.start + 8);
        track.channels = u16be(data, entry.start + 16);
        track.sample_rate = u16be(data, entry.start + 24);
        children = entry.start + 28;
        if (version == 1) {
            children = children + 16;
        } else if (version == 2) {
            children = children + 36;
        }
    } else {
        return;
    }

    var position = children;
    for (0..64) |_| {
        if (box_at(data, position, entry.end)) |box| {
            position = box.end;
            const kind = box.kind;
            if (kind == cc("avcC") or kind == cc("hvcC") or kind == cc("esds") or kind == cc("vpcC") or kind == cc("av1C") or kind == cc("dOps")) {
                const size = box.end - box.start;
                if (size > 0 and size <= config_maximum) {
                    const copy = allocate_bytes(size);
                    @memcpy(copy, data[box.start..box.end]);
                    track.config = copy;
                    std.mem.writeInt(u32, &track.config_kind, kind, .big);
                }
                return;
            }
        } else {
            return;
        }
    }
}

fn read_samples(data: []const u8, stbl: Box, track: *Track) bool {
    if (track.kind == kind_other) {
        return true;
    }

    const stsz = if (find_child(data, stbl, cc("stsz"))) |value| value else return false;
    const stsc = if (find_child(data, stbl, cc("stsc"))) |value| value else return false;
    const stts = if (find_child(data, stbl, cc("stts"))) |value| value else return false;
    const stco = find_child(data, stbl, cc("stco"));
    const co64 = find_child(data, stbl, cc("co64"));
    const chunks_box = if (stco) |value| value else if (co64) |value| value else return false;
    const wide = stco == null;

    if (stsz.end - stsz.start < 12 or stsc.end - stsc.start < 8 or stts.end - stts.start < 8 or chunks_box.end - chunks_box.start < 8) {
        return false;
    }

    const fixed_size = u32be(data, stsz.start + 4);
    const count: usize = u32be(data, stsz.start + 8);
    if (fixed_size == 0 and stsz.start + 12 + count * 4 > stsz.end) {
        return false;
    }

    const chunk_count: usize = u32be(data, chunks_box.start + 4);
    const chunk_width: usize = if (wide) 8 else 4;
    if (chunks_box.start + 8 + chunk_count * chunk_width > chunks_box.end) {
        return false;
    }

    const stsc_count: usize = u32be(data, stsc.start + 4);
    if (stsc.start + 8 + stsc_count * 12 > stsc.end) {
        return false;
    }

    if (count == 0) {
        return true;
    }

    const packets = allocate_packets(count);
    track.packets = packets;

    for (0..count) |index| {
        const size = if (fixed_size != 0) fixed_size else u32be(data, stsz.start + 12 + index * 4);
        packets[index] = Packet{ .offset = 0, .size = size, .key = true, .decode = 0, .present = 0 };
    }

    var sample: usize = 0;
    var entry: usize = 0;
    for (0..chunk_count) |chunk| {
        for (0..stsc_count) |_| {
            if (entry + 1 < stsc_count and u32be(data, stsc.start + 8 + (entry + 1) * 12) <= chunk + 1) {
                entry = entry + 1;
            } else {
                break;
            }
        }
        if (stsc_count == 0) {
            return false;
        }
        const per_chunk: usize = u32be(data, stsc.start + 8 + entry * 12 + 4);
        var offset: u64 = if (wide) u64be(data, chunks_box.start + 8 + chunk * 8) else u32be(data, chunks_box.start + 8 + chunk * 4);
        for (0..per_chunk) |_| {
            if (sample >= count) {
                break;
            }
            if (offset + packets[sample].size > data.len) {
                return false;
            }
            packets[sample].offset = offset;
            offset = offset + packets[sample].size;
            sample = sample + 1;
        }
    }
    if (sample != count) {
        return false;
    }

    const stts_count: usize = u32be(data, stts.start + 4);
    if (stts.start + 8 + stts_count * 8 > stts.end) {
        return false;
    }
    var time: i64 = 0;
    sample = 0;
    for (0..stts_count) |index| {
        const repeat: usize = u32be(data, stts.start + 8 + index * 8);
        const delta: i64 = u32be(data, stts.start + 12 + index * 8);
        for (0..repeat) |_| {
            if (sample >= count) {
                break;
            }
            packets[sample].decode = time;
            packets[sample].present = time;
            time = time + delta;
            sample = sample + 1;
        }
    }

    if (find_child(data, stbl, cc("ctts"))) |ctts| {
        if (ctts.end - ctts.start >= 8) {
            const ctts_count: usize = u32be(data, ctts.start + 4);
            if (ctts.start + 8 + ctts_count * 8 <= ctts.end) {
                sample = 0;
                for (0..ctts_count) |index| {
                    const repeat: usize = u32be(data, ctts.start + 8 + index * 8);
                    const shift: i64 = @as(i32, @bitCast(u32be(data, ctts.start + 12 + index * 8)));
                    for (0..repeat) |_| {
                        if (sample >= count) {
                            break;
                        }
                        packets[sample].present = packets[sample].decode + shift;
                        sample = sample + 1;
                    }
                }
            }
        }
    }

    if (find_child(data, stbl, cc("stss"))) |stss| {
        if (stss.end - stss.start >= 8) {
            const stss_count: usize = u32be(data, stss.start + 4);
            if (stss.start + 8 + stss_count * 4 <= stss.end) {
                for (0..count) |index| {
                    packets[index].key = false;
                }
                for (0..stss_count) |index| {
                    const number: usize = u32be(data, stss.start + 8 + index * 4);
                    if (number >= 1 and number <= count) {
                        packets[number - 1].key = true;
                    }
                }
            }
        }
    }

    return true;
}

pub fn packet_bytes(movie: *const Movie, packet: Packet) []const u8 {
    return movie.data[@intCast(packet.offset)..][0..packet.size];
}
