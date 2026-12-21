const std = @import("std");

pub const kind_other: u8 = 0;
pub const kind_video: u8 = 1;
pub const kind_audio: u8 = 2;
pub const kind_text: u8 = 3;

pub const tracks_maximum = 16;
pub const attachments_maximum = 64;
pub const nanoseconds: u32 = 1000000000;

pub const Packet = struct {
    offset: u64,
    size: u32,
    key: bool,
    decode: i64,
    present: i64,
};

pub const Track = struct {
    kind: u8,
    number: u32,
    codec: [32]u8,
    codec_length: usize,
    language: [4]u8,
    default: bool,
    timescale: u32,
    default_duration: u64,
    width: u32,
    height: u32,
    channels: u32,
    sample_rate: u32,
    config: []const u8,
    strip: []const u8,
    count: usize,
    packets: []Packet,
};

pub const Attachment = struct {
    name: []const u8,
    mime: []const u8,
    data: []const u8,
};

pub const Movie = struct {
    data: []const u8,
    duration: u64,
    tracks: [tracks_maximum]Track,
    track_count: usize,
    attachments: [attachments_maximum]Attachment,
    attachment_count: usize,
    scale: u64,
};

const Element = struct {
    id: u32,
    start: usize,
    end: usize,
    unknown: bool,
};

const id_ebml: u32 = 0x1A45DFA3;
const id_segment: u32 = 0x18538067;
const id_info: u32 = 0x1549A966;
const id_scale: u32 = 0x2AD7B1;
const id_duration: u32 = 0x4489;
const id_tracks: u32 = 0x1654AE6B;
const id_entry: u32 = 0xAE;
const id_number: u32 = 0xD7;
const id_type: u32 = 0x83;
const id_codec: u32 = 0x86;
const id_private: u32 = 0x63A2;
const id_default_duration: u32 = 0x23E383;
const id_default: u32 = 0x88;
const id_language: u32 = 0x22B59C;
const id_video: u32 = 0xE0;
const id_width: u32 = 0xB0;
const id_height: u32 = 0xBA;
const id_audio: u32 = 0xE1;
const id_frequency: u32 = 0xB5;
const id_channels: u32 = 0x9F;
const id_encodings: u32 = 0x6D80;
const id_encoding: u32 = 0x6240;
const id_compression: u32 = 0x5034;
const id_compression_algorithm: u32 = 0x4254;
const id_compression_settings: u32 = 0x4255;
const id_cluster: u32 = 0x1F43B675;
const id_time: u32 = 0xE7;
const id_simple_block: u32 = 0xA3;
const id_group: u32 = 0xA0;
const id_block: u32 = 0xA1;
const id_reference: u32 = 0xFB;
const id_attachments: u32 = 0x1941A469;
const id_file: u32 = 0x61A7;
const id_file_name: u32 = 0x466E;
const id_file_mime: u32 = 0x4660;
const id_file_data: u32 = 0x465C;

fn is_top_level(id: u32) bool {
    return id == id_cluster or id == id_info or id == id_tracks or id == id_attachments or id == 0x1C53BB6B or id == 0x1254C367 or id == 0x1043A770 or id == 0x114D9B74;
}

fn element_at(data: []const u8, position: usize, limit: usize) ?Element {
    if (position >= limit) {
        return null;
    }
    const first = data[position];
    if (first == 0) {
        return null;
    }
    const id_length: usize = @as(usize, @clz(first)) + 1;
    if (id_length > 4 or position + id_length >= limit) {
        return null;
    }
    var id: u32 = 0;
    for (0..id_length) |index| {
        id = (id << 8) | data[position + index];
    }

    const size_position = position + id_length;
    const size_first = data[size_position];
    if (size_first == 0) {
        return null;
    }
    const size_length: usize = @as(usize, @clz(size_first)) + 1;
    if (size_position + size_length > limit) {
        return null;
    }
    const size_mask: u16 = @as(u16, 0xFF) >> @as(u4, @intCast(size_length));
    var size: u64 = size_first & size_mask;
    var ones: bool = size == size_mask;
    for (1..size_length) |index| {
        size = (size << 8) | data[size_position + index];
        if (data[size_position + index] != 0xFF) {
            ones = false;
        }
    }

    const start = size_position + size_length;
    if (ones) {
        return Element{ .id = id, .start = start, .end = limit, .unknown = true };
    }
    var end = limit;
    if (size <= limit - start) {
        end = start + @as(usize, @intCast(size));
    }
    return Element{ .id = id, .start = start, .end = end, .unknown = false };
}

fn read_unsigned(data: []const u8, element: Element) u64 {
    var value: u64 = 0;
    const length = @min(element.end - element.start, 8);
    for (0..length) |index| {
        value = (value << 8) | data[element.start + index];
    }
    return value;
}

fn read_float(data: []const u8, element: Element) f64 {
    const length = element.end - element.start;
    if (length == 4) {
        return @as(f32, @bitCast(std.mem.readInt(u32, data[element.start..][0..4], .big)));
    }
    if (length == 8) {
        return @bitCast(std.mem.readInt(u64, data[element.start..][0..8], .big));
    }
    return 0;
}

fn allocate_packets(count: usize) []Packet {
    return if (std.heap.page_allocator.alloc(Packet, count)) |value| value else |_| @panic("memory error");
}

pub fn close(movie: *Movie) void {
    for (0..movie.track_count) |index| {
        if (movie.tracks[index].packets.len > 0) {
            std.heap.page_allocator.free(movie.tracks[index].packets);
        }
        movie.tracks[index].packets = &.{};
    }
    movie.track_count = 0;
    movie.attachment_count = 0;
}

pub fn open(data: []const u8, movie: *Movie) bool {
    movie.data = data;
    movie.duration = 0;
    movie.track_count = 0;
    movie.attachment_count = 0;
    movie.scale = 1000000;

    var segment: ?Element = null;
    var position: usize = 0;
    for (0..64) |_| {
        if (element_at(data, position, data.len)) |element| {
            if (element.id == id_segment) {
                segment = element;
                break;
            }
            position = element.end;
        } else {
            break;
        }
    }
    const body = if (segment) |value| value else return false;

    var duration_ticks: f64 = 0;
    position = body.start;
    for (0..1 << 24) |_| {
        const element = if (element_at(data, position, body.end)) |value| value else break;
        position = element.end;
        if (element.id == id_info) {
            read_info(data, element, movie, &duration_ticks);
        } else if (element.id == id_tracks) {
            read_tracks(data, element, movie);
        } else if (element.id == id_attachments) {
            read_attachments(data, element, movie);
        } else if (element.id == id_cluster) {
            position = read_cluster(data, element, movie, false);
        }
    }
    movie.duration = @intFromFloat(duration_ticks * @as(f64, @floatFromInt(movie.scale)));

    if (movie.track_count == 0) {
        return false;
    }

    for (0..movie.track_count) |index| {
        const track = &movie.tracks[index];
        if (track.count > 0) {
            track.packets = allocate_packets(track.count);
        }
        track.count = 0;
    }

    position = body.start;
    for (0..1 << 24) |_| {
        const element = if (element_at(data, position, body.end)) |value| value else break;
        position = element.end;
        if (element.id == id_cluster) {
            position = read_cluster(data, element, movie, true);
        }
    }

    return true;
}

fn read_info(data: []const u8, info: Element, movie: *Movie, duration: *f64) void {
    var position = info.start;
    for (0..256) |_| {
        const element = if (element_at(data, position, info.end)) |value| value else return;
        position = element.end;
        if (element.id == id_scale) {
            movie.scale = read_unsigned(data, element);
        } else if (element.id == id_duration) {
            duration.* = read_float(data, element);
        }
    }
}

fn read_tracks(data: []const u8, tracks: Element, movie: *Movie) void {
    var position = tracks.start;
    for (0..tracks_maximum * 4) |_| {
        const element = if (element_at(data, position, tracks.end)) |value| value else return;
        position = element.end;
        if (element.id != id_entry or movie.track_count >= tracks_maximum) {
            continue;
        }
        const track = &movie.tracks[movie.track_count];
        track.* = Track{
            .kind = kind_other,
            .number = 0,
            .codec = undefined,
            .codec_length = 0,
            .language = .{ 'e', 'n', 'g', 0 },
            .default = true,
            .timescale = nanoseconds,
            .default_duration = 0,
            .width = 0,
            .height = 0,
            .channels = 0,
            .sample_rate = 0,
            .config = &.{},
            .strip = &.{},
            .count = 0,
            .packets = &.{},
        };
        read_entry(data, element, track);
        movie.track_count = movie.track_count + 1;
    }
}

fn read_entry(data: []const u8, entry: Element, track: *Track) void {
    var position = entry.start;
    for (0..256) |_| {
        const element = if (element_at(data, position, entry.end)) |value| value else return;
        position = element.end;
        if (element.id == id_number) {
            track.number = @intCast(read_unsigned(data, element));
        } else if (element.id == id_type) {
            const value = read_unsigned(data, element);
            track.kind = if (value == 1) kind_video else if (value == 2) kind_audio else if (value == 17) kind_text else kind_other;
        } else if (element.id == id_codec) {
            track.codec_length = @min(element.end - element.start, track.codec.len);
            @memcpy(track.codec[0..track.codec_length], data[element.start..][0..track.codec_length]);
        } else if (element.id == id_private) {
            track.config = data[element.start..element.end];
        } else if (element.id == id_default_duration) {
            track.default_duration = read_unsigned(data, element);
        } else if (element.id == id_default) {
            track.default = read_unsigned(data, element) != 0;
        } else if (element.id == id_language) {
            const length = @min(element.end - element.start, 3);
            track.language = .{ 0, 0, 0, 0 };
            @memcpy(track.language[0..length], data[element.start..][0..length]);
        } else if (element.id == id_video) {
            read_video(data, element, track);
        } else if (element.id == id_audio) {
            read_audio(data, element, track);
        } else if (element.id == id_encodings) {
            read_encodings(data, element, track);
        }
    }
}

fn read_video(data: []const u8, video: Element, track: *Track) void {
    var position = video.start;
    for (0..64) |_| {
        const element = if (element_at(data, position, video.end)) |value| value else return;
        position = element.end;
        if (element.id == id_width) {
            track.width = @intCast(read_unsigned(data, element));
        } else if (element.id == id_height) {
            track.height = @intCast(read_unsigned(data, element));
        }
    }
}

fn read_audio(data: []const u8, audio: Element, track: *Track) void {
    var position = audio.start;
    for (0..64) |_| {
        const element = if (element_at(data, position, audio.end)) |value| value else return;
        position = element.end;
        if (element.id == id_frequency) {
            track.sample_rate = @intFromFloat(read_float(data, element));
        } else if (element.id == id_channels) {
            track.channels = @intCast(read_unsigned(data, element));
        }
    }
}

fn read_encodings(data: []const u8, encodings: Element, track: *Track) void {
    var position = encodings.start;
    for (0..16) |_| {
        const encoding = if (element_at(data, position, encodings.end)) |value| value else return;
        position = encoding.end;
        if (encoding.id != id_encoding) {
            continue;
        }
        var inner = encoding.start;
        for (0..16) |_| {
            const compression = if (element_at(data, inner, encoding.end)) |value| value else break;
            inner = compression.end;
            if (compression.id != id_compression) {
                continue;
            }
            var algorithm: u64 = 0;
            var settings: []const u8 = &.{};
            var field = compression.start;
            for (0..16) |_| {
                const item = if (element_at(data, field, compression.end)) |value| value else break;
                field = item.end;
                if (item.id == id_compression_algorithm) {
                    algorithm = read_unsigned(data, item);
                } else if (item.id == id_compression_settings) {
                    settings = data[item.start..item.end];
                }
            }
            if (algorithm == 3) {
                track.strip = settings;
            }
        }
    }
}

fn read_attachments(data: []const u8, attachments: Element, movie: *Movie) void {
    var position = attachments.start;
    for (0..attachments_maximum * 2) |_| {
        const file = if (element_at(data, position, attachments.end)) |value| value else return;
        position = file.end;
        if (file.id != id_file or movie.attachment_count >= attachments_maximum) {
            continue;
        }
        var attachment = Attachment{ .name = &.{}, .mime = &.{}, .data = &.{} };
        var field = file.start;
        for (0..32) |_| {
            const item = if (element_at(data, field, file.end)) |value| value else break;
            field = item.end;
            if (item.id == id_file_name) {
                attachment.name = data[item.start..item.end];
            } else if (item.id == id_file_mime) {
                attachment.mime = data[item.start..item.end];
            } else if (item.id == id_file_data) {
                attachment.data = data[item.start..item.end];
            }
        }
        movie.attachments[movie.attachment_count] = attachment;
        movie.attachment_count = movie.attachment_count + 1;
    }
}

fn read_cluster(data: []const u8, cluster: Element, movie: *Movie, fill: bool) usize {
    var time: i64 = 0;
    var position = cluster.start;
    for (0..1 << 24) |_| {
        if (cluster.unknown) {
            if (element_at(data, position, cluster.end)) |next| {
                if (is_top_level(next.id)) {
                    return position;
                }
            }
        }
        const element = if (element_at(data, position, cluster.end)) |value| value else return cluster.end;
        position = element.end;
        if (element.id == id_time) {
            time = @intCast(read_unsigned(data, element));
        } else if (element.id == id_simple_block) {
            read_block(data, element, movie, time, true, fill);
        } else if (element.id == id_group) {
            var key = true;
            var block: ?Element = null;
            var field = element.start;
            for (0..64) |_| {
                const item = if (element_at(data, field, element.end)) |value| value else break;
                field = item.end;
                if (item.id == id_block) {
                    block = item;
                } else if (item.id == id_reference) {
                    key = false;
                }
            }
            if (block) |value| {
                read_block(data, value, movie, time, key, fill);
            }
        }
    }
    return position;
}

fn read_block(data: []const u8, block: Element, movie: *Movie, cluster_time: i64, key_default: bool, fill: bool) void {
    var position = block.start;
    if (position >= block.end) {
        return;
    }
    const number_first = data[position];
    if (number_first == 0) {
        return;
    }
    const number_length: usize = @as(usize, @clz(number_first)) + 1;
    if (position + number_length + 3 > block.end) {
        return;
    }
    const number_mask: u16 = @as(u16, 0xFF) >> @as(u4, @intCast(number_length));
    var number: u32 = number_first & number_mask;
    for (1..number_length) |index| {
        number = (number << 8) | data[position + index];
    }
    position = position + number_length;

    var track: ?*Track = null;
    for (0..movie.track_count) |index| {
        if (movie.tracks[index].number == number) {
            track = &movie.tracks[index];
        }
    }
    const found = if (track) |value| value else return;

    const relative: i64 = @as(i16, @bitCast(std.mem.readInt(u16, data[position..][0..2], .big)));
    const flags = data[position + 2];
    position = position + 3;
    const lacing = (flags >> 1) & 3;
    const key = if (key_default) (flags & 0x80 != 0 or block.id == id_block) else false;

    var sizes: [256]usize = undefined;
    var frames: usize = 1;
    if (lacing == 0) {
        sizes[0] = block.end - position;
    } else {
        if (position >= block.end) {
            return;
        }
        frames = @as(usize, data[position]) + 1;
        position = position + 1;
        if (lacing == 2) {
            const total = block.end - position;
            if (total % frames != 0) {
                return;
            }
            for (0..frames) |index| {
                sizes[index] = total / frames;
            }
        } else if (lacing == 1) {
            var used: usize = 0;
            for (0..frames - 1) |index| {
                var size: usize = 0;
                for (0..1 << 20) |_| {
                    if (position >= block.end) {
                        return;
                    }
                    const byte = data[position];
                    position = position + 1;
                    size = size + byte;
                    if (byte != 255) {
                        break;
                    }
                }
                sizes[index] = size;
                used = used + size;
            }
            if (position + used > block.end) {
                return;
            }
            sizes[frames - 1] = block.end - position - used;
        } else {
            var used: usize = 0;
            var previous: i64 = 0;
            for (0..frames - 1) |index| {
                if (position >= block.end or data[position] == 0) {
                    return;
                }
                const length: usize = @as(usize, @clz(data[position])) + 1;
                if (position + length > block.end) {
                    return;
                }
                const length_mask: u16 = @as(u16, 0xFF) >> @as(u4, @intCast(length));
                var raw: i64 = data[position] & length_mask;
                for (1..length) |step| {
                    raw = (raw << 8) | data[position + step];
                }
                position = position + length;
                var size: i64 = raw;
                if (index > 0) {
                    const bias: i64 = (@as(i64, 1) << @as(u6, @intCast(7 * length - 1))) - 1;
                    size = previous + raw - bias;
                }
                if (size < 0) {
                    return;
                }
                sizes[index] = @intCast(size);
                previous = size;
                used = used + sizes[index];
            }
            if (position + used > block.end) {
                return;
            }
            sizes[frames - 1] = block.end - position - used;
        }
    }

    const scale: i64 = @intCast(movie.scale);
    const base = (cluster_time + relative) * scale;
    for (0..frames) |index| {
        if (position + sizes[index] > block.end) {
            return;
        }
        if (fill) {
            const present = base + @as(i64, @intCast(index)) * @as(i64, @intCast(found.default_duration));
            found.packets[found.count] = Packet{
                .offset = position,
                .size = @intCast(sizes[index]),
                .key = key,
                .decode = present,
                .present = present,
            };
        }
        found.count = found.count + 1;
        position = position + sizes[index];
    }
}

pub fn packet_bytes(movie: *const Movie, packet: Packet) []const u8 {
    return movie.data[@intCast(packet.offset)..][0..packet.size];
}
