const std = @import("std");
const flac = @import("flac.zig");

const FRAME = 2448;
const SECTOR = 2352;
const MAX_HUNK = FRAME * 16;

fn tag(name: *const [4]u8) u32 {
    return std.mem.readInt(u32, name, .big);
}

const Entry = struct {
    kind: u8 = 0,
    length: u32 = 0,
    offset: u64 = 0,
};

pub const Metadata = struct { name: u32, data: []const u8 };

var file: []const u8 = &.{};
var codecs: [4]u32 = @splat(0);
var hunk_bytes: u32 = 0;
var hunk_count: u32 = 0;
var map: []Entry = &.{};
var metadata_offset: u64 = 0;
var cached: u32 = 0xffffffff;
var hunk: [MAX_HUNK]u8 = undefined;
var plain: [MAX_HUNK]u8 = undefined;
var window: [std.compress.flate.max_window_len]u8 = undefined;
var zstd_window: [(1 << 20) + std.compress.zstd.block_size_max]u8 = undefined;
var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);

fn number(offset: u64, size: u32) u64 {
    var value: u64 = 0;
    for (0..size) |i| {
        const at = offset + i;
        value = (value << 8) | (if (at < file.len) file[@intCast(at)] else 0);
    }
    return value;
}

pub fn close() void {
    if (map.len != 0) {
        std.heap.page_allocator.free(map);
    }
    map = &.{};
    file = &.{};
    cached = 0xffffffff;
    _ = arena.reset(.free_all);
}

pub fn open(data: []const u8) bool {
    close();
    file = data;
    if (data.len < 124 or !std.mem.eql(u8, data[0..8], "MComprHD") or number(12, 4) != 5) {
        return false;
    }
    for (0..4) |i| {
        codecs[i] = @intCast(number(16 + i * 4, 4));
    }
    const logical = number(32, 8);
    const map_offset = number(40, 8);
    metadata_offset = number(48, 8);
    hunk_bytes = @intCast(number(56, 4));
    if (hunk_bytes == 0 or hunk_bytes > MAX_HUNK or hunk_bytes % FRAME != 0 or logical > (1 << 31)) {
        return false;
    }
    hunk_count = @intCast((logical + hunk_bytes - 1) / hunk_bytes);
    map = if (std.heap.page_allocator.alloc(Entry, hunk_count)) |result| result else |_| return false;
    if (codecs[0] == 0) {
        for (map, 0..) |*entry, i| {
            const offset = number(map_offset + i * 4, 4) * hunk_bytes;
            entry.* = .{ .kind = 4, .length = hunk_bytes, .offset = offset };
        }
        return true;
    }
    return read_map(map_offset);
}

const Stream = struct {
    data: []const u8,
    at: usize = 0,

    fn peek(s: *const Stream, count: u32) u32 {
        var value: u32 = 0;
        for (0..count) |i| {
            const position = s.at + i;
            const byte = position >> 3;
            const bit: u32 = if (byte < s.data.len) (s.data[byte] >> @intCast(7 - (position & 7))) & 1 else 0;
            value = (value << 1) | bit;
        }
        return value;
    }

    fn get(s: *Stream, count: u32) u32 {
        const value = s.peek(count);
        s.at = s.at + count;
        return value;
    }
};

const Huffman = struct {
    lengths: [16]u32 = @splat(0),
    lookup: [256]u16 = @splat(0),

    fn import(h: *Huffman, stream: *Stream) bool {
        var node: u32 = 0;
        for (0..64) |_| {
            if (node >= 16) {
                break;
            }
            var bits = stream.get(4);
            if (bits != 1) {
                h.lengths[node] = bits;
                node = node + 1;
                continue;
            }
            bits = stream.get(4);
            if (bits == 1) {
                h.lengths[node] = bits;
                node = node + 1;
                continue;
            }
            const repeat = stream.get(4) + 3;
            if (node + repeat > 16) {
                return false;
            }
            @memset(h.lengths[node..][0..repeat], bits);
            node = node + repeat;
        }
        return node == 16 and h.build();
    }

    fn build(h: *Huffman) bool {
        var histogram: [33]u32 = @splat(0);
        var start: u32 = 0;
        for (h.lengths) |length| {
            if (length > 8) {
                return false;
            }
            histogram[length] = histogram[length] + 1;
        }
        for (0..32) |i| {
            const length = 32 - i;
            const next = (start + histogram[length]) >> 1;
            histogram[length] = start;
            start = next;
        }
        for (h.lengths, 0..) |length, code| {
            if (length == 0) {
                continue;
            }
            const bits = histogram[length];
            histogram[length] = bits + 1;
            const shift: u5 = @intCast(8 - length);
            const first = bits << shift;
            const last = (bits + 1) << shift;
            if (last > 256) {
                return false;
            }
            @memset(h.lookup[first..last], @intCast((code << 5) | length));
        }
        return true;
    }

    fn decode(h: *const Huffman, stream: *Stream) u32 {
        const value = h.lookup[stream.peek(8)];
        stream.at = stream.at + (value & 0x1f);
        return value >> 5;
    }
};

fn read_map(offset: u64) bool {
    const map_bytes = number(offset, 4);
    var current = number(offset + 4, 6);
    const length_bits: u32 = @intCast(number(offset + 12, 1));
    const self_bits: u32 = @intCast(number(offset + 13, 1));
    const parent_bits: u32 = @intCast(number(offset + 14, 1));
    if (offset + 16 + map_bytes > file.len or length_bits > 32 or self_bits > 32) {
        return false;
    }
    var stream = Stream{ .data = file[@intCast(offset + 16)..][0..@intCast(map_bytes)] };
    var huffman = Huffman{};
    if (!huffman.import(&stream)) {
        return false;
    }
    var repeat: u32 = 0;
    var previous: u8 = 0;
    for (map) |*entry| {
        if (repeat > 0) {
            repeat = repeat - 1;
        } else {
            const value = huffman.decode(&stream);
            if (value == 7) {
                repeat = 2 + huffman.decode(&stream);
            } else if (value == 8) {
                const high = huffman.decode(&stream);
                repeat = 2 + 16 + (high << 4) + huffman.decode(&stream);
            } else {
                previous = @intCast(value);
            }
        }
        entry.kind = previous;
    }
    var last_self: u64 = 0;
    for (map) |*entry| {
        switch (entry.kind) {
            0...3 => {
                entry.length = stream.get(length_bits);
                entry.offset = current;
                current = current + entry.length;
                _ = stream.get(16);
            },
            4 => {
                entry.length = hunk_bytes;
                entry.offset = current;
                current = current + hunk_bytes;
                _ = stream.get(16);
            },
            5 => {
                last_self = stream.get(self_bits);
                entry.offset = last_self;
            },
            9, 10 => {
                if (entry.kind == 10) {
                    last_self = last_self + 1;
                }
                entry.kind = 5;
                entry.offset = last_self;
            },
            else => {
                _ = stream.get(if (entry.kind == 6) parent_bits else 0);
                return false;
            },
        }
    }
    return true;
}

fn inflate(source: []const u8, output: []u8) bool {
    var input = std.Io.Reader.fixed(source);
    var stream = std.compress.flate.Decompress.init(&input, .raw, &window);
    return if (stream.reader.readSliceAll(output)) |_| true else |_| false;
}

fn zstd(source: []const u8, output: []u8) bool {
    var input = std.Io.Reader.fixed(source);
    var stream = std.compress.zstd.Decompress.init(&input, &zstd_window, .{ .window_len = 1 << 20 });
    return if (stream.reader.readSliceAll(output)) |_| true else |_| false;
}

fn lzma(source: []const u8, output: []u8) bool {
    _ = arena.reset(.retain_capacity);
    const allocator = arena.allocator();
    var input = std.Io.Reader.fixed(source);
    const buffer = if (allocator.alloc(u8, 4096)) |result| result else |_| return false;
    const parameters = std.compress.lzma.Decode.Params{
        .properties = .{ .lc = 3, .lp = 0, .pb = 2 },
        .dict_size = 1 << 16,
        .unpacked_size = output.len,
    };
    var stream = if (std.compress.lzma.Decompress.initParams(&input, allocator, buffer, parameters, 1 << 16)) |result| result else |_| return false;
    return if (stream.reader.readSliceAll(output)) |_| true else |_| false;
}

fn disc_codec(codec: u32, source: []const u8, output: []u8) bool {
    const frames: u32 = @intCast(output.len / FRAME);
    const data = plain[0 .. frames * SECTOR];
    if (codec == tag("cdfl")) {
        if (!flac.decode(source, data)) {
            return false;
        }
    } else {
        const flags = (frames + 7) / 8;
        const header = flags + 2;
        if (source.len < header) {
            return false;
        }
        const size = (@as(u32, source[flags]) << 8) | source[flags + 1];
        if (source.len < header + size) {
            return false;
        }
        const base = source[header..][0..size];
        const done = if (codec == tag("cdlz")) lzma(base, data) else if (codec == tag("cdzl")) inflate(base, data) else zstd(base, data);
        if (!done) {
            return false;
        }
    }
    @memset(output, 0);
    for (0..frames) |i| {
        @memcpy(output[i * FRAME ..][0..SECTOR], data[i * SECTOR ..][0..SECTOR]);
    }
    return true;
}

fn load(index: u32) bool {
    var entry = map[index];
    for (0..4) |_| {
        if (entry.kind != 5 or entry.offset >= hunk_count) {
            break;
        }
        entry = map[@intCast(entry.offset)];
    }
    if (entry.kind == 5 or entry.offset + entry.length > file.len) {
        return false;
    }
    const source = file[@intCast(entry.offset)..][0..entry.length];
    const output = hunk[0..hunk_bytes];
    if (entry.kind == 4) {
        if (source.len != output.len) {
            return false;
        }
        @memcpy(output, source);
        return true;
    }
    const codec = codecs[entry.kind];
    if (codec == tag("cdlz") or codec == tag("cdzl") or codec == tag("cdfl") or codec == tag("cdzs")) {
        return disc_codec(codec, source, output);
    }
    if (codec == tag("zlib")) {
        return inflate(source, output);
    }
    if (codec == tag("zstd")) {
        return zstd(source, output);
    }
    return false;
}

pub fn read(frame: u32, output: *[SECTOR]u8) bool {
    const per_hunk = hunk_bytes / FRAME;
    if (per_hunk == 0 or frame / per_hunk >= hunk_count) {
        return false;
    }
    const index = frame / per_hunk;
    if (index != cached) {
        cached = 0xffffffff;
        if (!load(index)) {
            return false;
        }
        cached = index;
    }
    @memcpy(output, hunk[(frame % per_hunk) * FRAME ..][0..SECTOR]);
    return true;
}

pub fn metadata(position: *u64) ?Metadata {
    if (position.* == 0) {
        position.* = metadata_offset;
    } else {
        position.* = number(position.* + 8, 8);
    }
    const at = position.*;
    if (at == 0 or at + 16 > file.len) {
        return null;
    }
    const length = number(at + 5, 3);
    if (at + 16 + length > file.len) {
        return null;
    }
    return .{ .name = @intCast(number(at, 4)), .data = file[@intCast(at + 16)..][0..@intCast(length)] };
}
