const crypto = @import("crypto.zig");
const lz4 = @import("lz4.zig");
const pfs = @import("pfs.zig");

pub const Segment = struct {
    file_offset: u32,
    memory_offset: u32,
    size: u32,
    compressed_size: u32,
    compressed: bool,
    checked: bool,
    hash: [32]u8,
};

pub const Header = struct {
    segments: [3]Segment,
    bss_size: u32,
    build_id: [32]u8,
};

pub fn parse(data: []const u8) ?Header {
    if (data.len < 0x100 or !pfs.equal(data[0..4], "NSO0")) {
        return null;
    }
    const flags = pfs.read_u32(data, 0x0C);
    var header: Header = .{ .segments = undefined, .bss_size = pfs.read_u32(data, 0x3C), .build_id = undefined };
    @memcpy(&header.build_id, data[0x40..0x60]);
    for (0..3) |i| {
        const base = 0x10 + i * 0x10;
        const bit: u5 = @intCast(i);
        var segment: Segment = .{
            .file_offset = pfs.read_u32(data, base),
            .memory_offset = pfs.read_u32(data, base + 4),
            .size = pfs.read_u32(data, base + 8),
            .compressed_size = pfs.read_u32(data, 0x60 + i * 4),
            .compressed = ((flags >> bit) & 1) != 0,
            .checked = ((flags >> (3 + bit)) & 1) != 0,
            .hash = undefined,
        };
        @memcpy(&segment.hash, data[0xA0 + i * 0x20 .. 0xC0 + i * 0x20]);
        header.segments[i] = segment;
    }
    return header;
}

pub fn image_size(header: *const Header) usize {
    const data = header.segments[2];
    const end: usize = @as(usize, data.memory_offset) + data.size + header.bss_size;
    return (end + 0xFFF) & ~@as(usize, 0xFFF);
}

pub fn load(data: []const u8, header: *const Header, image: []u8) bool {
    if (image.len < image_size(header)) {
        return false;
    }
    @memset(image, 0);
    for (0..3) |i| {
        const segment = header.segments[i];
        const stored: usize = if (segment.compressed) segment.compressed_size else segment.size;
        const start: usize = segment.file_offset;
        if (start + stored > data.len or @as(usize, segment.memory_offset) + segment.size > image.len) {
            return false;
        }
        const target = image[segment.memory_offset .. segment.memory_offset + segment.size];
        if (segment.compressed) {
            if (!lz4.decompress(data[start .. start + stored], target)) {
                return false;
            }
        } else {
            @memcpy(target, data[start .. start + stored]);
        }
        if (segment.checked) {
            var digest: [32]u8 = undefined;
            crypto.sha256(target, &digest);
            if (!pfs.equal(&digest, &segment.hash)) {
                return false;
            }
        }
    }
    return true;
}
