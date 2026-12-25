const std = @import("std");
const memory = @import("memory.zig");
const image = @import("image.zig");
const vp8 = @import("vp8.zig");

const code_to_plane = [120]u8{
    0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a, 0x26, 0x2a, 0x38, 0x05, 0x37, 0x39,
    0x15, 0x1b, 0x36, 0x3a, 0x25, 0x2b, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1c, 0x35, 0x3b, 0x46, 0x4a,
    0x24, 0x2c, 0x58, 0x45, 0x4b, 0x34, 0x3c, 0x03, 0x57, 0x59, 0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d,
    0x44, 0x4c, 0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02, 0x67, 0x69, 0x12, 0x1e, 0x66, 0x6a, 0x22, 0x2e,
    0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b, 0x32, 0x3e, 0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f,
    0x64, 0x6c, 0x42, 0x4e, 0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b, 0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e,
    0x00, 0x74, 0x7c, 0x41, 0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d, 0x51, 0x5f, 0x40, 0x72,
    0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70,
};

const code_length_order = [19]u8{ 17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };

const alphabet_green_base: usize = 280;
const alphabet_maximum: usize = 280 + 2048;
const transforms_maximum: usize = 4;

const Reader = struct {
    data: []const u8,
    position: usize,
    buffer: u64,
    count: u32,
    consumed: usize,

    fn init(data: []const u8) Reader {
        return .{ .data = data, .position = 0, .buffer = 0, .count = 0, .consumed = 0 };
    }

    fn fill(self: *Reader) void {
        for (0..8) |_| {
            if (self.count > 56) {
                break;
            }
            if (self.position < self.data.len) {
                self.buffer = self.buffer | (@as(u64, self.data[self.position]) << @intCast(self.count));
            }
            self.position = self.position + 1;
            self.count = self.count + 8;
        }
    }

    fn skip(self: *Reader, bits: u32) void {
        self.buffer = self.buffer >> @intCast(bits);
        self.count = self.count - bits;
        self.consumed = self.consumed + bits;
    }

    fn read(self: *Reader, bits: u32) u32 {
        self.fill();
        const mask: u64 = (@as(u64, 1) << @intCast(bits)) - 1;
        const value: u32 = @intCast(self.buffer & mask);
        self.skip(bits);
        return value;
    }

    fn failed(self: *const Reader) bool {
        return self.consumed > self.data.len * 8;
    }
};

const Code = struct {
    lookup: [256]u16,
    counts: [16]u16,
    symbols: []u16,
    single: bool,
    symbol: u16,
};

const Transform = struct {
    kind: u32,
    bits: u32,
    width: usize,
    data: []u32,
};

fn allocate_symbols(count: usize) []u16 {
    return if (std.heap.page_allocator.alloc(u16, count)) |value| value else |_| @panic("memory error");
}

fn free_code(code: *Code) void {
    if (code.symbols.len > 0) {
        std.heap.page_allocator.free(code.symbols);
    }
    code.symbols = &.{};
}

fn build_code(code: *Code, lengths: []const u8) bool {
    code.single = false;
    code.symbol = 0;
    code.symbols = &.{};
    @memset(&code.lookup, 0);
    @memset(&code.counts, 0);

    var used: usize = 0;
    var last: usize = 0;
    for (lengths, 0..) |length, symbol| {
        if (length > 0) {
            code.counts[length] = code.counts[length] + 1;
            used = used + 1;
            last = symbol;
        }
    }

    if (used == 0) {
        return false;
    }
    if (used == 1) {
        code.single = true;
        code.symbol = @intCast(last);
        return true;
    }

    var space: u32 = 0;
    for (1..16) |length| {
        space = space + @as(u32, code.counts[length]) * (@as(u32, 1) << @intCast(15 - length));
    }
    if (space != (1 << 15)) {
        return false;
    }

    var offsets: [16]u16 = undefined;
    var next_code: [16]u32 = undefined;
    offsets[0] = 0;
    offsets[1] = 0;
    next_code[0] = 0;
    next_code[1] = 0;
    var value: u32 = 0;
    for (2..16) |length| {
        offsets[length] = offsets[length - 1] + code.counts[length - 1];
        value = (value + code.counts[length - 1]) << 1;
        next_code[length] = value;
    }

    code.symbols = allocate_symbols(used);

    for (lengths, 0..) |length, symbol| {
        if (length == 0) {
            continue;
        }
        code.symbols[offsets[length]] = @intCast(symbol);
        offsets[length] = offsets[length] + 1;

        const assigned = next_code[length];
        next_code[length] = assigned + 1;

        if (length <= 8) {
            var reversed: u32 = 0;
            for (0..length) |bit| {
                if ((assigned >> @intCast(bit)) & 1 != 0) {
                    reversed = reversed | (@as(u32, 1) << @intCast(length - 1 - bit));
                }
            }
            const entry: u16 = @as(u16, @intCast(symbol)) | (@as(u16, @intCast(length)) << 12);
            var index = reversed;
            for (0..(@as(usize, 256) >> @intCast(length))) |_| {
                code.lookup[index] = entry;
                index = index + (@as(u32, 1) << @intCast(length));
            }
        }
    }

    return true;
}

fn read_symbol(code: *const Code, reader: *Reader) u32 {
    if (code.single) {
        return code.symbol;
    }

    reader.fill();
    const entry = code.lookup[reader.buffer & 255];
    if (entry != 0) {
        reader.skip(entry >> 12);
        return entry & 0xfff;
    }

    var value: i32 = 0;
    var first: i32 = 0;
    var index: i32 = 0;
    for (1..16) |length| {
        value = value | @as(i32, @intCast((reader.buffer >> @intCast(length - 1)) & 1));
        const count: i32 = code.counts[length];
        if (value - count < first) {
            reader.skip(@intCast(length));
            return code.symbols[@intCast(index + (value - first))];
        }
        index = index + count;
        first = (first + count) << 1;
        value = value << 1;
    }

    reader.consumed = reader.data.len * 8 + 1;
    return 0;
}

fn read_code(reader: *Reader, code: *Code, alphabet: usize) bool {
    var lengths: [alphabet_maximum]u8 = undefined;
    @memset(lengths[0..alphabet], 0);

    if (reader.read(1) == 1) {
        const count = reader.read(1) + 1;
        const first_bits: u32 = if (reader.read(1) == 1) 8 else 1;
        const first = reader.read(first_bits);
        if (first >= alphabet) {
            return false;
        }
        lengths[first] = 1;
        if (count == 2) {
            const second = reader.read(8);
            if (second >= alphabet) {
                return false;
            }
            lengths[second] = 1;
        }
        if (reader.failed()) {
            return false;
        }
        return build_code(code, lengths[0..alphabet]);
    }

    var length_lengths: [19]u8 = undefined;
    @memset(&length_lengths, 0);
    const length_count = reader.read(4) + 4;
    if (length_count > 19) {
        return false;
    }
    for (0..length_count) |index| {
        length_lengths[code_length_order[index]] = @intCast(reader.read(3));
    }

    var length_code: Code = undefined;
    if (!build_code(&length_code, &length_lengths)) {
        return false;
    }
    defer free_code(&length_code);

    var remaining: usize = alphabet;
    if (reader.read(1) == 1) {
        const bits = 2 + 2 * reader.read(3);
        remaining = 2 + reader.read(bits);
        if (remaining > alphabet) {
            return false;
        }
    }

    var symbol: usize = 0;
    var previous: u8 = 8;
    for (0..alphabet) |_| {
        if (symbol >= alphabet or remaining == 0) {
            break;
        }
        remaining = remaining - 1;

        const token = read_symbol(&length_code, reader);
        if (token < 16) {
            lengths[symbol] = @intCast(token);
            symbol = symbol + 1;
            if (token != 0) {
                previous = @intCast(token);
            }
        } else {
            const extra_bits = [3]u32{ 2, 3, 7 };
            const base = [3]u32{ 3, 3, 11 };
            const repeat = base[token - 16] + reader.read(extra_bits[token - 16]);
            const value: u8 = if (token == 16) previous else 0;
            if (symbol + repeat > alphabet) {
                return false;
            }
            for (0..repeat) |_| {
                lengths[symbol] = value;
                symbol = symbol + 1;
            }
        }

        if (reader.failed()) {
            return false;
        }
    }

    return build_code(code, lengths[0..alphabet]);
}

fn divide_round_up(value: usize, bits: u32) usize {
    return (value + (@as(usize, 1) << @intCast(bits)) - 1) >> @intCast(bits);
}

fn copy_distance(prefix: u32, reader: *Reader) u32 {
    if (prefix < 4) {
        return prefix + 1;
    }
    const extra_bits = (prefix - 2) >> 1;
    const offset = (2 + (prefix & 1)) << @intCast(extra_bits);
    return offset + reader.read(extra_bits) + 1;
}

fn plane_distance(code: u32, width: usize) usize {
    if (code > 120) {
        return code - 120;
    }
    const entry: i64 = code_to_plane[code - 1];
    const distance = (entry >> 4) * @as(i64, @intCast(width)) + (8 - (entry & 15));
    return if (distance < 1) 1 else @intCast(distance);
}

fn free_pixels_if(pixels: []u32) void {
    if (pixels.len > 0) {
        memory.free_pixels(pixels);
    }
}

fn decode_stream(reader: *Reader, width: usize, height: usize, level0: bool) ?[]u32 {
    var cache_bits: u32 = 0;
    if (reader.read(1) == 1) {
        cache_bits = reader.read(4);
        if (cache_bits < 1 or cache_bits > 11) {
            return null;
        }
    }

    var meta: []u32 = &.{};
    defer free_pixels_if(meta);
    var meta_bits: u32 = 0;
    var meta_width: usize = 0;
    var groups: usize = 1;

    if (level0 and reader.read(1) == 1) {
        meta_bits = reader.read(3) + 2;
        meta_width = divide_round_up(width, meta_bits);
        const meta_height = divide_round_up(height, meta_bits);
        meta = if (decode_stream(reader, meta_width, meta_height, false)) |decoded| decoded else return null;
        for (meta) |*entry| {
            entry.* = (entry.* >> 8) & 0xffff;
            groups = @max(groups, entry.* + 1);
        }
    }

    const cache_size: usize = if (cache_bits > 0) (@as(usize, 1) << @intCast(cache_bits)) else 0;
    const codes = if (std.heap.page_allocator.alloc(Code, groups * 5)) |value| value else |_| @panic("memory error");
    defer std.heap.page_allocator.free(codes);
    for (codes) |*code| {
        code.symbols = &.{};
    }
    defer for (codes) |*code| {
        free_code(code);
    };

    for (0..groups) |group| {
        for (0..5) |slot| {
            var alphabet: usize = 256;
            if (slot == 0) {
                alphabet = alphabet_green_base + cache_size;
            } else if (slot == 4) {
                alphabet = 40;
            }
            if (!read_code(reader, &codes[group * 5 + slot], alphabet)) {
                return null;
            }
        }
    }

    const total = width * height;
    const pixels = memory.allocate_pixels(total);
    var cache: []u32 = &.{};
    if (cache_size > 0) {
        cache = memory.allocate_pixels(cache_size);
        @memset(cache, 0);
    }
    defer free_pixels_if(cache);

    const shift: u5 = if (cache_bits > 0) @intCast(32 - cache_bits) else 0;
    var position: usize = 0;

    for (0..total) |_| {
        if (position >= total) {
            break;
        }

        var group: usize = 0;
        if (meta.len > 0) {
            const x = position % width;
            const y = position / width;
            group = meta[(y >> @intCast(meta_bits)) * meta_width + (x >> @intCast(meta_bits))];
        }
        const set = codes[group * 5 ..][0..5];

        const green = read_symbol(&set[0], reader);
        if (green < 256) {
            const red = read_symbol(&set[1], reader);
            const blue = read_symbol(&set[2], reader);
            const alpha = read_symbol(&set[3], reader);
            const pixel = (alpha << 24) | (red << 16) | (green << 8) | blue;
            pixels[position] = pixel;
            position = position + 1;
            if (cache_size > 0) {
                cache[(pixel *% 0x1e35a7bd) >> shift] = pixel;
            }
        } else if (green < alphabet_green_base) {
            const length: usize = copy_distance(green - 256, reader);
            const distance_symbol = read_symbol(&set[4], reader);
            const distance = plane_distance(copy_distance(distance_symbol, reader), width);
            if (distance > position or position + length > total) {
                memory.free_pixels(pixels);
                return null;
            }
            for (0..length) |_| {
                const pixel = pixels[position - distance];
                pixels[position] = pixel;
                position = position + 1;
                if (cache_size > 0) {
                    cache[(pixel *% 0x1e35a7bd) >> shift] = pixel;
                }
            }
        } else {
            const index = green - alphabet_green_base;
            if (index >= cache_size) {
                memory.free_pixels(pixels);
                return null;
            }
            pixels[position] = cache[index];
            position = position + 1;
        }

        if (reader.failed()) {
            memory.free_pixels(pixels);
            return null;
        }
    }

    return pixels;
}

fn add_pixels(a: u32, b: u32) u32 {
    const alpha_green = (a & 0xff00ff00) +% (b & 0xff00ff00);
    const red_blue = (a & 0x00ff00ff) +% (b & 0x00ff00ff);
    return (alpha_green & 0xff00ff00) | (red_blue & 0x00ff00ff);
}

fn average2(a: u32, b: u32) u32 {
    return (((a ^ b) & 0xfefefefe) >> 1) + (a & b);
}

fn channel(pixel: u32, shift: u5) i32 {
    return @intCast((pixel >> shift) & 255);
}

fn clamp_channel(value: i32) u32 {
    return @intCast(std.math.clamp(value, 0, 255));
}

fn select(left: u32, top: u32, top_left: u32) u32 {
    var distance_left: i32 = 0;
    var distance_top: i32 = 0;
    const shifts = [4]u5{ 0, 8, 16, 24 };
    for (shifts) |shift| {
        distance_left = distance_left + @as(i32, @intCast(@abs(channel(top, shift) - channel(top_left, shift))));
        distance_top = distance_top + @as(i32, @intCast(@abs(channel(left, shift) - channel(top_left, shift))));
    }
    return if (distance_left < distance_top) left else top;
}

fn clamp_add_subtract_full(a: u32, b: u32, c: u32) u32 {
    var result: u32 = 0;
    const shifts = [4]u5{ 0, 8, 16, 24 };
    for (shifts) |shift| {
        result = result | (clamp_channel(channel(a, shift) + channel(b, shift) - channel(c, shift)) << shift);
    }
    return result;
}

fn clamp_add_subtract_half(a: u32, b: u32) u32 {
    var result: u32 = 0;
    const shifts = [4]u5{ 0, 8, 16, 24 };
    for (shifts) |shift| {
        const value = channel(a, shift) + @divTrunc(channel(a, shift) - channel(b, shift), 2);
        result = result | (clamp_channel(value) << shift);
    }
    return result;
}

fn predict(mode: u32, left: u32, top: u32, top_right: u32, top_left: u32) u32 {
    return switch (mode) {
        1 => left,
        2 => top,
        3 => top_right,
        4 => top_left,
        5 => average2(average2(left, top_right), top),
        6 => average2(left, top_left),
        7 => average2(left, top),
        8 => average2(top_left, top),
        9 => average2(top, top_right),
        10 => average2(average2(left, top_left), average2(top, top_right)),
        11 => select(left, top, top_left),
        12 => clamp_add_subtract_full(left, top, top_left),
        13 => clamp_add_subtract_half(average2(left, top), top_left),
        else => 0xff000000,
    };
}

fn inverse_predictor(transform: *const Transform, pixels: []u32, height: usize) void {
    const width = transform.width;
    const blocks_wide = divide_round_up(width, transform.bits);

    pixels[0] = add_pixels(pixels[0], 0xff000000);
    for (1..width) |x| {
        pixels[x] = add_pixels(pixels[x], pixels[x - 1]);
    }

    for (1..height) |y| {
        const row = y * width;
        pixels[row] = add_pixels(pixels[row], pixels[row - width]);
        for (1..width) |x| {
            const block = transform.data[(y >> @intCast(transform.bits)) * blocks_wide + (x >> @intCast(transform.bits))];
            const mode = (block >> 8) & 15;
            const left = pixels[row + x - 1];
            const top = pixels[row + x - width];
            const top_right = pixels[row + x - width + 1];
            const top_left = pixels[row + x - width - 1];
            pixels[row + x] = add_pixels(pixels[row + x], predict(mode, left, top, top_right, top_left));
        }
    }
}

fn color_delta(transform_byte: u32, value: u32) i32 {
    const a: i8 = @bitCast(@as(u8, @truncate(transform_byte)));
    const b: i8 = @bitCast(@as(u8, @truncate(value)));
    return (@as(i32, a) * @as(i32, b)) >> 5;
}

fn inverse_cross_color(transform: *const Transform, pixels: []u32, height: usize) void {
    const width = transform.width;
    const blocks_wide = divide_round_up(width, transform.bits);

    for (0..height) |y| {
        for (0..width) |x| {
            const block = transform.data[(y >> @intCast(transform.bits)) * blocks_wide + (x >> @intCast(transform.bits))];
            const pixel = pixels[y * width + x];
            const green = (pixel >> 8) & 255;
            var red: i32 = @intCast((pixel >> 16) & 255);
            var blue: i32 = @intCast(pixel & 255);

            red = red + color_delta(block & 255, green);
            const red_byte: u32 = @as(u32, @bitCast(red)) & 255;
            blue = blue + color_delta((block >> 8) & 255, green) + color_delta((block >> 16) & 255, red_byte);

            pixels[y * width + x] = (pixel & 0xff00ff00) | (red_byte << 16) | (@as(u32, @bitCast(blue)) & 255);
        }
    }
}

fn inverse_subtract_green(pixels: []u32) void {
    for (pixels) |*pixel| {
        const green = (pixel.* >> 8) & 255;
        const red_blue = ((pixel.* & 0x00ff00ff) +% ((green << 16) | green)) & 0x00ff00ff;
        pixel.* = (pixel.* & 0xff00ff00) | red_blue;
    }
}

fn inverse_color_index(transform: *const Transform, pixels: []u32, packed_width: usize, height: usize) ?[]u32 {
    const width = transform.width;
    const output = memory.allocate_pixels(width * height);
    const palette = transform.data;
    const bundle = transform.bits;
    const bits_per_pixel: u32 = @as(u32, 8) >> @intCast(bundle);
    const index_mask: u32 = (@as(u32, 1) << @intCast(bits_per_pixel)) - 1;
    const pixel_mask: usize = (@as(usize, 1) << @intCast(bundle)) - 1;

    for (0..height) |y| {
        for (0..width) |x| {
            const packed_pixel = pixels[y * packed_width + (x >> @intCast(bundle))];
            const green = (packed_pixel >> 8) & 255;
            const shift: u5 = @intCast((x & pixel_mask) * bits_per_pixel);
            const index = (green >> shift) & index_mask;
            output[y * width + x] = if (index < palette.len) palette[index] else 0;
        }
    }

    return output;
}

fn decode_argb(reader: *Reader, width: usize, height: usize) ?[]u32 {
    var transforms: [transforms_maximum]Transform = undefined;
    var transform_count: usize = 0;
    var seen: u32 = 0;
    var coded_width = width;
    var ok = true;

    for (0..transforms_maximum) |_| {
        if (reader.read(1) == 0) {
            break;
        }
        const kind = reader.read(2);
        if (seen & (@as(u32, 1) << @intCast(kind)) != 0) {
            ok = false;
            break;
        }
        seen = seen | (@as(u32, 1) << @intCast(kind));

        var transform: Transform = .{ .kind = kind, .bits = 0, .width = coded_width, .data = &.{} };

        if (kind == 0 or kind == 1) {
            transform.bits = reader.read(3) + 2;
            const block_width = divide_round_up(coded_width, transform.bits);
            const block_height = divide_round_up(height, transform.bits);
            transform.data = if (decode_stream(reader, block_width, block_height, false)) |decoded| decoded else {
                ok = false;
                break;
            };
        } else if (kind == 3) {
            const colors: usize = reader.read(8) + 1;
            const table = if (decode_stream(reader, colors, 1, false)) |decoded| decoded else {
                ok = false;
                break;
            };
            for (1..colors) |index| {
                table[index] = add_pixels(table[index], table[index - 1]);
            }
            transform.data = table;
            transform.bits = if (colors <= 2) 3 else if (colors <= 4) 2 else if (colors <= 16) 1 else 0;
            coded_width = divide_round_up(coded_width, transform.bits);
        }

        transforms[transform_count] = transform;
        transform_count = transform_count + 1;
    }

    var pixels: []u32 = &.{};
    if (ok) {
        if (decode_stream(reader, coded_width, height, true)) |decoded| {
            pixels = decoded;
        } else {
            ok = false;
        }
    }

    var index = transform_count;
    for (0..transforms_maximum) |_| {
        if (index == 0) {
            break;
        }
        index = index - 1;
        const transform = &transforms[index];

        if (ok) {
            if (transform.kind == 0) {
                inverse_predictor(transform, pixels, height);
            } else if (transform.kind == 1) {
                inverse_cross_color(transform, pixels, height);
            } else if (transform.kind == 2) {
                inverse_subtract_green(pixels);
            } else if (inverse_color_index(transform, pixels, divide_round_up(transform.width, transform.bits), height)) |expanded| {
                memory.free_pixels(pixels);
                pixels = expanded;
            } else {
                ok = false;
            }
        }
        free_pixels_if(transform.data);
    }

    if (!ok or reader.failed()) {
        free_pixels_if(pixels);
        return null;
    }

    return pixels;
}

fn decode_alpha(data: []const u8, width: usize, height: usize) ?[]u8 {
    if (data.len < 2) {
        return null;
    }
    const compression = data[0] & 3;
    const filtering = (data[0] >> 2) & 3;
    const count = width * height;
    const plane = memory.allocate_bytes(count);

    if (compression == 0) {
        if (data.len - 1 < count) {
            memory.free_bytes(plane);
            return null;
        }
        @memcpy(plane, data[1 .. 1 + count]);
    } else if (compression == 1) {
        var reader = Reader.init(data[1..]);
        const argb = if (decode_argb(&reader, width, height)) |decoded| decoded else {
            memory.free_bytes(plane);
            return null;
        };
        for (0..count) |index| {
            plane[index] = @truncate(argb[index] >> 8);
        }
        memory.free_pixels(argb);
    } else {
        memory.free_bytes(plane);
        return null;
    }

    if (filtering != 0) {
        for (0..height) |y| {
            for (0..width) |x| {
                const at = y * width + x;
                var prediction: u32 = 0;
                if (x == 0 and y == 0) {
                    prediction = 0;
                } else if (y == 0 or filtering == 1 and x > 0) {
                    prediction = plane[at - 1];
                } else if (x == 0 or filtering == 2) {
                    prediction = plane[at - width];
                } else {
                    const left: i32 = plane[at - 1];
                    const top: i32 = plane[at - width];
                    const corner: i32 = plane[at - width - 1];
                    prediction = @intCast(std.math.clamp(left + top - corner, 0, 255));
                }
                plane[at] = @truncate(@as(u32, plane[at]) + prediction);
            }
        }
    }

    return plane;
}

pub fn decode_lossless(data: []const u8) ?image.Image {
    if (data.len < 5 or data[0] != 0x2f) {
        return null;
    }

    var reader = Reader.init(data[1..]);
    const width: usize = reader.read(14) + 1;
    const height: usize = reader.read(14) + 1;
    const alpha_used = reader.read(1) == 1;
    if (reader.read(3) != 0 or width * height > image.pixels_maximum) {
        return null;
    }

    const pixels = if (decode_argb(&reader, width, height)) |decoded| decoded else return null;

    for (pixels) |*pixel| {
        var alpha: u32 = if (alpha_used) pixel.* >> 24 else 255;
        var red = (pixel.* >> 16) & 255;
        var green = (pixel.* >> 8) & 255;
        var blue = pixel.* & 255;
        if (alpha != 255) {
            red = (red * alpha + 255 * (255 - alpha) + 127) / 255;
            green = (green * alpha + 255 * (255 - alpha) + 127) / 255;
            blue = (blue * alpha + 255 * (255 - alpha) + 127) / 255;
            alpha = 255;
        }
        pixel.* = 0xFF000000 | (red << 16) | (green << 8) | blue;
    }

    return .{ .pixels = pixels, .width = width, .height = height };
}

fn decode_lossy(body: []const u8, alpha_chunk: []const u8) ?image.Image {
    const planes = if (vp8.decode(body)) |decoded| decoded else return null;
    var alpha: []u8 = &.{};
    if (alpha_chunk.len > 0) {
        if (decode_alpha(alpha_chunk, planes.width, planes.height)) |plane| {
            alpha = plane;
        }
    }
    const result = vp8.to_image(planes, alpha);
    if (alpha.len > 0) {
        memory.free_bytes(alpha);
    }
    return result;
}

pub fn decode(data: []const u8) ?image.Image {
    if (data.len < 20 or !std.mem.eql(u8, data[0..4], "RIFF") or !std.mem.eql(u8, data[8..12], "WEBP")) {
        return null;
    }

    var position: usize = 12;
    var alpha_chunk: []const u8 = &.{};
    for (0..1 << 16) |_| {
        if (position + 8 > data.len) {
            break;
        }

        const kind = data[position..][0..4];
        const size: usize = std.mem.readInt(u32, data[position + 4 ..][0..4], .little);
        const start = position + 8;
        const end = @min(start + size, data.len);
        const body = data[start..end];

        if (std.mem.eql(u8, kind, "VP8L")) {
            return decode_lossless(body);
        }

        if (std.mem.eql(u8, kind, "ALPH")) {
            alpha_chunk = body;
        }

        if (std.mem.eql(u8, kind, "VP8 ")) {
            return decode_lossy(body, alpha_chunk);
        }

        position = start + size + (size & 1);
    }

    return null;
}
