const png = @import("png.zig");
const jpeg = @import("jpeg.zig");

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
    return null;
}
