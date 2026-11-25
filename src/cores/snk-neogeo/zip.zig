const std = @import("std");

pub const Entry = struct {
    crc: u32,
    size: u32,
    compressed_size: u32,
    method: u16,
    header_offset: u32,
};

const MAX_ENTRIES: usize = 512;

pub var entries: [MAX_ENTRIES]Entry = undefined;
pub var count: usize = 0;

var blob: []const u8 = &.{};

fn read16(offset: usize) u32 {
    return std.mem.readInt(u16, blob[offset..][0..2], .little);
}

fn read32(offset: usize) u32 {
    return std.mem.readInt(u32, blob[offset..][0..4], .little);
}

pub fn open(data: []const u8) bool {
    blob = data;
    count = 0;
    if (data.len < 22) {
        return false;
    }
    var end: usize = 0;
    var found = false;
    var limit: usize = data.len - 21;
    if (limit > 65558) {
        limit = 65558;
    }
    for (0..limit) |back| {
        const position = data.len - 22 - back;
        if (read32(position) == 0x06054b50) {
            end = position;
            found = true;
            break;
        }
    }
    if (!found) {
        return false;
    }
    const total = read16(end + 10);
    var position: usize = read32(end + 16);
    if (total > MAX_ENTRIES) {
        return false;
    }
    for (0..total) |index| {
        if (position + 46 > data.len or read32(position) != 0x02014b50) {
            return false;
        }
        entries[index] = .{
            .crc = read32(position + 16),
            .size = read32(position + 24),
            .compressed_size = read32(position + 20),
            .method = @intCast(read16(position + 10)),
            .header_offset = read32(position + 42),
        };
        position = position + 46 + read16(position + 28) + read16(position + 30) + read16(position + 32);
    }
    count = total;
    return true;
}

pub fn find(crc: u32, size: u32) ?usize {
    for (0..count) |index| {
        if (entries[index].crc == crc and entries[index].size == size) {
            return index;
        }
    }
    return null;
}

pub fn extract(index: usize, output: []u8) bool {
    const entry = entries[index];
    if (output.len < entry.size) {
        return false;
    }
    const header = entry.header_offset;
    if (header + 30 > blob.len or read32(header) != 0x04034b50) {
        return false;
    }
    const start = header + 30 + read16(header + 26) + read16(header + 28);
    if (start + entry.compressed_size > blob.len) {
        return false;
    }
    const compressed = blob[start .. start + entry.compressed_size];
    if (entry.method == 0) {
        @memcpy(output[0..entry.size], compressed[0..entry.size]);
        return true;
    }
    if (entry.method != 8) {
        return false;
    }
    var input = std.Io.Reader.fixed(compressed);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress = std.compress.flate.Decompress.init(&input, .raw, &window);
    if (decompress.reader.readSliceAll(output[0..entry.size])) |_| {
        return true;
    } else |_| {
        return false;
    }
}
