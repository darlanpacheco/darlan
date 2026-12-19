const png = @import("png.zig");
const jpeg = @import("jpeg.zig");
const webp = @import("webp.zig");

pub const Image = struct {
    pixels: []u32,
    width: usize,
    height: usize,
};

pub const pixels_maximum: usize = 200 * 1024 * 1024;

pub fn decode(data: []const u8) ?Image {
    if (data.len > 8 and data[0] == 0x89 and data[1] == 'P' and data[2] == 'N' and data[3] == 'G') {
        return png.decode(data);
    }
    if (data.len > 4 and data[0] == 0xFF and data[1] == 0xD8) {
        return jpeg.decode(data);
    }
    if (data.len > 12 and data[0] == 'R' and data[1] == 'I' and data[2] == 'F' and data[3] == 'F' and data[8] == 'W' and data[9] == 'E' and data[10] == 'B' and data[11] == 'P') {
        return webp.decode(data);
    }
    return null;
}
