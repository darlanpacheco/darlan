const std = @import("std");
const memory = @import("memory.zig");
const image = @import("image.zig");

const signature = [8]u8{ 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };

pub fn decode(data: []const u8) ?image.Image {
    if (data.len < 33 or !std.mem.eql(u8, data[0..8], &signature)) {
        return null;
    }

    var width: usize = 0;
    var height: usize = 0;
    var depth: usize = 0;
    var color_type: u8 = 0;
    var interlace: u8 = 0;
    var palette: [256]u32 = undefined;
    var palette_alpha: [256]u8 = undefined;
    @memset(&palette, 0);
    @memset(&palette_alpha, 255);

    const compressed = memory.allocate_bytes(data.len);
    defer memory.free_bytes(compressed);
    var compressed_length: usize = 0;

    var position: usize = 8;
    for (0..1 << 20) |_| {
        if (position + 12 > data.len) {
            break;
        }

        const length: usize = std.mem.readInt(u32, data[position..][0..4], .big);
        const kind = data[position + 4 ..][0..4];
        const body_start = position + 8;

        if (body_start + length + 4 > data.len) {
            break;
        }

        const body = data[body_start .. body_start + length];

        if (std.mem.eql(u8, kind, "IHDR")) {
            if (length < 13) {
                return null;
            }
            width = std.mem.readInt(u32, body[0..4], .big);
            height = std.mem.readInt(u32, body[4..8], .big);
            depth = body[8];
            color_type = body[9];
            interlace = body[12];
        } else if (std.mem.eql(u8, kind, "PLTE")) {
            for (0..@min(length / 3, 256)) |index| {
                palette[index] = (@as(u32, body[index * 3]) << 16) | (@as(u32, body[index * 3 + 1]) << 8) | body[index * 3 + 2];
            }
        } else if (std.mem.eql(u8, kind, "tRNS")) {
            if (color_type == 3) {
                for (0..@min(length, 256)) |index| {
                    palette_alpha[index] = body[index];
                }
            }
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            @memcpy(compressed[compressed_length .. compressed_length + length], body);
            compressed_length = compressed_length + length;
        } else if (std.mem.eql(u8, kind, "IEND")) {
            break;
        }

        position = body_start + length + 4;
    }

    if (width == 0 or height == 0 or width * height > image.pixels_maximum or interlace != 0 or compressed_length < 3) {
        return null;
    }

    const channels: usize = switch (color_type) {
        0 => 1,
        2 => 3,
        3 => 1,
        4 => 2,
        6 => 4,
        else => return null,
    };

    if (depth != 1 and depth != 2 and depth != 4 and depth != 8 and depth != 16) {
        return null;
    }

    const bits_per_pixel = channels * depth;
    const bytes_per_pixel = @max(bits_per_pixel / 8, 1);
    const stride = (width * bits_per_pixel + 7) / 8;
    const raw_size = height * (stride + 1);

    const raw = memory.allocate_bytes(raw_size);
    defer memory.free_bytes(raw);

    var input = std.Io.Reader.fixed(compressed[2..compressed_length]);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress = std.compress.flate.Decompress.init(&input, .raw, &window);

    if (decompress.reader.readSliceAll(raw)) |_| {} else |_| {
        return null;
    }

    const zero_row = memory.allocate_bytes(stride);
    defer memory.free_bytes(zero_row);
    @memset(zero_row, 0);

    for (0..height) |y| {
        const filter = raw[y * (stride + 1)];
        const row = raw[y * (stride + 1) + 1 ..][0..stride];
        const previous = if (y == 0) zero_row else raw[(y - 1) * (stride + 1) + 1 ..][0..stride];

        if (filter > 4) {
            return null;
        }

        for (0..stride) |x| {
            const a: i32 = if (x >= bytes_per_pixel) row[x - bytes_per_pixel] else 0;
            const b: i32 = previous[x];
            const c: i32 = if (x >= bytes_per_pixel) previous[x - bytes_per_pixel] else 0;

            var predicted: i32 = 0;
            if (filter == 1) {
                predicted = a;
            } else if (filter == 2) {
                predicted = b;
            } else if (filter == 3) {
                predicted = (a + b) >> 1;
            } else if (filter == 4) {
                const estimate = a + b - c;
                const distance_a = @abs(estimate - a);
                const distance_b = @abs(estimate - b);
                const distance_c = @abs(estimate - c);
                if (distance_a <= distance_b and distance_a <= distance_c) {
                    predicted = a;
                } else if (distance_b <= distance_c) {
                    predicted = b;
                } else {
                    predicted = c;
                }
            }

            row[x] = @truncate(@as(u32, row[x]) + @as(u32, @intCast(predicted)));
        }
    }

    const pixels = memory.allocate_pixels(width * height);

    for (0..height) |y| {
        const row = raw[y * (stride + 1) + 1 ..][0..stride];

        for (0..width) |x| {
            var red: u32 = 0;
            var green: u32 = 0;
            var blue: u32 = 0;
            var alpha: u32 = 255;

            if (color_type == 3) {
                const index = get_sample(row, x, depth);
                red = (palette[index] >> 16) & 255;
                green = (palette[index] >> 8) & 255;
                blue = palette[index] & 255;
                alpha = palette_alpha[index];
            } else if (color_type == 0 or color_type == 4) {
                const gray = scale_sample(get_sample(row, x * channels, depth), depth);
                red = gray;
                green = gray;
                blue = gray;
                if (color_type == 4) {
                    alpha = scale_sample(get_sample(row, x * channels + 1, depth), depth);
                }
            } else {
                red = scale_sample(get_sample(row, x * channels, depth), depth);
                green = scale_sample(get_sample(row, x * channels + 1, depth), depth);
                blue = scale_sample(get_sample(row, x * channels + 2, depth), depth);
                if (color_type == 6) {
                    alpha = scale_sample(get_sample(row, x * channels + 3, depth), depth);
                }
            }

            if (alpha != 255) {
                red = (red * alpha + 255 * (255 - alpha) + 127) / 255;
                green = (green * alpha + 255 * (255 - alpha) + 127) / 255;
                blue = (blue * alpha + 255 * (255 - alpha) + 127) / 255;
            }

            pixels[y * width + x] = 0xFF000000 | (red << 16) | (green << 8) | blue;
        }
    }

    return .{ .pixels = pixels, .width = width, .height = height };
}

fn get_sample(row: []const u8, index: usize, depth: usize) u32 {
    if (depth == 8) {
        return row[index];
    }
    if (depth == 16) {
        return (@as(u32, row[index * 2]) << 8) | row[index * 2 + 1];
    }

    const bit = index * depth;
    const shift: u3 = @intCast(8 - depth - (bit % 8));
    const mask: u32 = (@as(u32, 1) << @intCast(depth)) - 1;
    return (@as(u32, row[bit / 8]) >> shift) & mask;
}

fn scale_sample(value: u32, depth: usize) u32 {
    if (depth == 8) {
        return value;
    }
    if (depth == 16) {
        return value >> 8;
    }

    const maximum: u32 = (@as(u32, 1) << @intCast(depth)) - 1;
    return value * 255 / maximum;
}
