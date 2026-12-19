const std = @import("std");
const memory = @import("memory.zig");
const image = @import("image.zig");
const tables = @import("vp8_tables.zig");

const zigzag = [16]u8{ 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15 };
const bands = [17]u8{ 0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0 };
const category_3 = [3]u8{ 173, 148, 140 };
const category_4 = [4]u8{ 176, 155, 140, 135 };
const category_5 = [5]u8{ 180, 157, 141, 134, 130 };
const category_6 = [11]u8{ 254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129 };
const bmode_tree = [18]i8{ 0, 1, -1, 2, -2, 3, 4, 6, -3, 5, -4, -5, -6, 7, -7, 8, -8, -9 };

pub const Planes = struct {
    y: []u8,
    u: []u8,
    v: []u8,
    y_stride: usize,
    uv_stride: usize,
    width: usize,
    height: usize,
};

const Bool = struct {
    data: []const u8,
    position: usize,
    value: u32,
    range: u32,
    bits: u32,

    fn init(data: []const u8) Bool {
        var reader: Bool = .{ .data = data, .position = 0, .value = 0, .range = 255, .bits = 0 };
        reader.value = (reader.next_byte() << 8) | reader.next_byte();
        return reader;
    }

    fn next_byte(self: *Bool) u32 {
        const byte: u32 = if (self.position < self.data.len) self.data[self.position] else 0;
        self.position = self.position + 1;
        return byte;
    }

    fn bit(self: *Bool, probability: u32) u32 {
        const split = 1 + (((self.range - 1) * probability) >> 8);
        const big = split << 8;
        var result: u32 = 0;

        if (self.value >= big) {
            result = 1;
            self.range = self.range - split;
            self.value = self.value - big;
        } else {
            self.range = split;
        }

        for (0..8) |_| {
            if (self.range >= 128) {
                break;
            }
            self.value = self.value << 1;
            self.range = self.range << 1;
            self.bits = self.bits + 1;
            if (self.bits == 8) {
                self.bits = 0;
                self.value = self.value | self.next_byte();
            }
        }

        return result;
    }

    fn literal(self: *Bool, count: u32) u32 {
        var value: u32 = 0;
        for (0..count) |_| {
            value = (value << 1) | self.bit(128);
        }
        return value;
    }

    fn signed(self: *Bool, count: u32) i32 {
        const value: i32 = @intCast(self.literal(count));
        return if (self.bit(128) != 0) -value else value;
    }

    fn flag_signed(self: *Bool, count: u32) i32 {
        return if (self.bit(128) != 0) self.signed(count) else 0;
    }
};

const Quant = struct {
    y1_dc: i32,
    y1_ac: i32,
    y2_dc: i32,
    y2_ac: i32,
    uv_dc: i32,
    uv_ac: i32,
};

const Filter = struct {
    limit: u8,
    ilevel: u8,
    hev: u8,
    inner: u8,
};

fn clip8(value: i32) u8 {
    return @intCast(std.math.clamp(value, 0, 255));
}

fn clip_index(value: i32, maximum: i32) usize {
    return @intCast(std.math.clamp(value, 0, maximum));
}

fn average2(a: i32, b: i32) i32 {
    return (a + b + 1) >> 1;
}

fn average3(a: i32, b: i32, c: i32) i32 {
    return (a + 2 * b + c + 2) >> 2;
}

fn probability_offset(kind: usize, band: usize, context: usize) usize {
    return ((kind * 8 + band) * 3 + context) * 11;
}

fn large_value(reader: *Bool, p: []const u8) i32 {
    if (reader.bit(p[3]) == 0) {
        if (reader.bit(p[4]) == 0) {
            return 2;
        }
        return 3 + @as(i32, @intCast(reader.bit(p[5])));
    }

    if (reader.bit(p[6]) == 0) {
        if (reader.bit(p[7]) == 0) {
            return 5 + @as(i32, @intCast(reader.bit(159)));
        }
        const high: i32 = @intCast(reader.bit(165));
        const low: i32 = @intCast(reader.bit(145));
        return 7 + 2 * high + low;
    }

    const bit1 = reader.bit(p[8]);
    const bit0 = reader.bit(p[9 + bit1]);
    const category = 2 * bit1 + bit0;
    var value: i32 = 0;

    if (category == 0) {
        for (category_3) |probability| {
            value = value + value + @as(i32, @intCast(reader.bit(probability)));
        }
    } else if (category == 1) {
        for (category_4) |probability| {
            value = value + value + @as(i32, @intCast(reader.bit(probability)));
        }
    } else if (category == 2) {
        for (category_5) |probability| {
            value = value + value + @as(i32, @intCast(reader.bit(probability)));
        }
    } else {
        for (category_6) |probability| {
            value = value + value + @as(i32, @intCast(reader.bit(probability)));
        }
    }

    return value + 3 + (@as(i32, 8) << @intCast(category));
}

fn get_coefficients(reader: *Bool, probabilities: []const u8, kind: usize, context: usize, dc: i32, ac: i32, first: usize, out: *[16]i16) usize {
    var n = first;
    var p = probability_offset(kind, bands[n], context);

    for (0..16) |_| {
        if (n >= 16) {
            break;
        }

        if (reader.bit(probabilities[p]) == 0) {
            return n;
        }

        for (0..17) |_| {
            if (reader.bit(probabilities[p + 1]) != 0) {
                break;
            }
            n = n + 1;
            if (n == 16) {
                return 16;
            }
            p = probability_offset(kind, bands[n], 0);
        }

        var value: i32 = 1;
        var next_context: usize = 1;
        if (reader.bit(probabilities[p + 2]) != 0) {
            value = large_value(reader, probabilities[p .. p + 11]);
            next_context = 2;
        }

        const factor = if (n > 0) ac else dc;
        const signed_value = if (reader.bit(128) != 0) -value else value;
        out[zigzag[n]] = @truncate(signed_value * factor);

        n = n + 1;
        p = probability_offset(kind, bands[n], next_context);
    }

    return 16;
}

fn multiply_1(value: i32) i32 {
    return ((value * 20091) >> 16) + value;
}

fn multiply_2(value: i32) i32 {
    return (value * 35468) >> 16;
}

fn add_transform(plane: []u8, stride: usize, x: usize, y: usize, input: *const [16]i16) void {
    var temp: [16]i32 = undefined;

    for (0..4) |column| {
        const in0: i32 = input[column];
        const in4: i32 = input[4 + column];
        const in8: i32 = input[8 + column];
        const in12: i32 = input[12 + column];
        const a = in0 + in8;
        const b = in0 - in8;
        const c = multiply_2(in4) - multiply_1(in12);
        const d = multiply_1(in4) + multiply_2(in12);
        temp[column * 4 + 0] = a + d;
        temp[column * 4 + 1] = b + c;
        temp[column * 4 + 2] = b - c;
        temp[column * 4 + 3] = a - d;
    }

    for (0..4) |row| {
        const dc = temp[row] + 4;
        const a = dc + temp[8 + row];
        const b = dc - temp[8 + row];
        const c = multiply_2(temp[4 + row]) - multiply_1(temp[12 + row]);
        const d = multiply_1(temp[4 + row]) + multiply_2(temp[12 + row]);
        const base = (y + row) * stride + x;
        plane[base + 0] = clip8(@as(i32, plane[base + 0]) + ((a + d) >> 3));
        plane[base + 1] = clip8(@as(i32, plane[base + 1]) + ((b + c) >> 3));
        plane[base + 2] = clip8(@as(i32, plane[base + 2]) + ((b - c) >> 3));
        plane[base + 3] = clip8(@as(i32, plane[base + 3]) + ((a - d) >> 3));
    }
}

fn inverse_walsh(input: *const [16]i16, blocks: *[16][16]i16) void {
    var temp: [16]i32 = undefined;

    for (0..4) |i| {
        const a0 = @as(i32, input[i]) + input[12 + i];
        const a1 = @as(i32, input[4 + i]) + input[8 + i];
        const a2 = @as(i32, input[4 + i]) - input[8 + i];
        const a3 = @as(i32, input[i]) - input[12 + i];
        temp[i] = a0 + a1;
        temp[8 + i] = a0 - a1;
        temp[4 + i] = a3 + a2;
        temp[12 + i] = a3 - a2;
    }

    for (0..4) |i| {
        const dc = temp[i * 4] + 3;
        const a0 = dc + temp[3 + i * 4];
        const a1 = temp[1 + i * 4] + temp[2 + i * 4];
        const a2 = temp[1 + i * 4] - temp[2 + i * 4];
        const a3 = dc - temp[3 + i * 4];
        blocks[i * 4 + 0][0] = @truncate((a0 + a1) >> 3);
        blocks[i * 4 + 1][0] = @truncate((a3 + a2) >> 3);
        blocks[i * 4 + 2][0] = @truncate((a0 - a1) >> 3);
        blocks[i * 4 + 3][0] = @truncate((a3 - a2) >> 3);
    }
}

fn predict_square(plane: []u8, stride: usize, x0: usize, y0: usize, size: usize, mode: u32) void {
    var top: [16]i32 = undefined;
    var left: [16]i32 = undefined;
    var corner: i32 = 127;

    for (0..size) |i| {
        top[i] = if (y0 > 0) plane[(y0 - 1) * stride + x0 + i] else 127;
        left[i] = if (x0 > 0) plane[(y0 + i) * stride + x0 - 1] else 129;
    }
    if (y0 > 0) {
        corner = if (x0 > 0) plane[(y0 - 1) * stride + x0 - 1] else 129;
    }

    if (mode == 0) {
        var sum_top: i32 = 0;
        var sum_left: i32 = 0;
        for (0..size) |i| {
            sum_top = sum_top + top[i];
            sum_left = sum_left + left[i];
        }
        const shift: u5 = if (size == 16) 4 else 3;
        const count: i32 = @intCast(size);
        var value: i32 = 128;
        if (y0 > 0 and x0 > 0) {
            value = (sum_top + sum_left + count) >> (shift + 1);
        } else if (y0 > 0) {
            value = (sum_top + (count >> 1)) >> shift;
        } else if (x0 > 0) {
            value = (sum_left + (count >> 1)) >> shift;
        }
        for (0..size) |row| {
            for (0..size) |column| {
                plane[(y0 + row) * stride + x0 + column] = clip8(value);
            }
        }
        return;
    }

    for (0..size) |row| {
        for (0..size) |column| {
            var value: i32 = 0;
            if (mode == 1) {
                value = left[row] + top[column] - corner;
            } else if (mode == 2) {
                value = top[column];
            } else {
                value = left[row];
            }
            plane[(y0 + row) * stride + x0 + column] = clip8(value);
        }
    }
}

fn put(out: *[16]u8, x: usize, y: usize, value: i32) void {
    out[y * 4 + x] = clip8(value);
}

fn predict_subblock(mode: u32, top: *const [8]i32, left: *const [4]i32, corner: i32, out: *[16]u8) void {
    const a = top[0];
    const b = top[1];
    const c = top[2];
    const d = top[3];
    const e = top[4];
    const f = top[5];
    const g = top[6];
    const h = top[7];
    const i = left[0];
    const j = left[1];
    const k = left[2];
    const l = left[3];
    const x = corner;

    switch (mode) {
        0 => {
            var sum: i32 = 4;
            for (0..4) |n| {
                sum = sum + top[n] + left[n];
            }
            for (0..16) |n| {
                out[n] = clip8(sum >> 3);
            }
        },
        1 => {
            for (0..4) |row| {
                for (0..4) |column| {
                    put(out, column, row, left[row] + top[column] - corner);
                }
            }
        },
        2 => {
            const values = [4]i32{ average3(x, a, b), average3(a, b, c), average3(b, c, d), average3(c, d, e) };
            for (0..4) |row| {
                for (0..4) |column| {
                    put(out, column, row, values[column]);
                }
            }
        },
        3 => {
            const values = [4]i32{ average3(x, i, j), average3(i, j, k), average3(j, k, l), average3(k, l, l) };
            for (0..4) |row| {
                for (0..4) |column| {
                    put(out, column, row, values[row]);
                }
            }
        },
        4 => {
            put(out, 0, 3, average3(j, k, l));
            put(out, 1, 3, average3(i, j, k));
            put(out, 0, 2, average3(i, j, k));
            put(out, 2, 3, average3(x, i, j));
            put(out, 1, 2, average3(x, i, j));
            put(out, 0, 1, average3(x, i, j));
            put(out, 3, 3, average3(a, x, i));
            put(out, 2, 2, average3(a, x, i));
            put(out, 1, 1, average3(a, x, i));
            put(out, 0, 0, average3(a, x, i));
            put(out, 3, 2, average3(b, a, x));
            put(out, 2, 1, average3(b, a, x));
            put(out, 1, 0, average3(b, a, x));
            put(out, 3, 1, average3(c, b, a));
            put(out, 2, 0, average3(c, b, a));
            put(out, 3, 0, average3(d, c, b));
        },
        5 => {
            put(out, 0, 0, average2(x, a));
            put(out, 1, 2, average2(x, a));
            put(out, 1, 0, average2(a, b));
            put(out, 2, 2, average2(a, b));
            put(out, 2, 0, average2(b, c));
            put(out, 3, 2, average2(b, c));
            put(out, 3, 0, average2(c, d));
            put(out, 0, 3, average3(k, j, i));
            put(out, 0, 2, average3(j, i, x));
            put(out, 0, 1, average3(i, x, a));
            put(out, 1, 3, average3(i, x, a));
            put(out, 1, 1, average3(x, a, b));
            put(out, 2, 3, average3(x, a, b));
            put(out, 2, 1, average3(a, b, c));
            put(out, 3, 3, average3(a, b, c));
            put(out, 3, 1, average3(b, c, d));
        },
        6 => {
            put(out, 0, 0, average3(a, b, c));
            put(out, 1, 0, average3(b, c, d));
            put(out, 0, 1, average3(b, c, d));
            put(out, 2, 0, average3(c, d, e));
            put(out, 1, 1, average3(c, d, e));
            put(out, 0, 2, average3(c, d, e));
            put(out, 3, 0, average3(d, e, f));
            put(out, 2, 1, average3(d, e, f));
            put(out, 1, 2, average3(d, e, f));
            put(out, 0, 3, average3(d, e, f));
            put(out, 3, 1, average3(e, f, g));
            put(out, 2, 2, average3(e, f, g));
            put(out, 1, 3, average3(e, f, g));
            put(out, 3, 2, average3(f, g, h));
            put(out, 2, 3, average3(f, g, h));
            put(out, 3, 3, average3(g, h, h));
        },
        7 => {
            put(out, 0, 0, average2(a, b));
            put(out, 1, 0, average2(b, c));
            put(out, 0, 2, average2(b, c));
            put(out, 2, 0, average2(c, d));
            put(out, 1, 2, average2(c, d));
            put(out, 3, 0, average2(d, e));
            put(out, 2, 2, average2(d, e));
            put(out, 0, 1, average3(a, b, c));
            put(out, 1, 1, average3(b, c, d));
            put(out, 0, 3, average3(b, c, d));
            put(out, 2, 1, average3(c, d, e));
            put(out, 1, 3, average3(c, d, e));
            put(out, 3, 1, average3(d, e, f));
            put(out, 2, 3, average3(d, e, f));
            put(out, 3, 2, average3(e, f, g));
            put(out, 3, 3, average3(f, g, h));
        },
        8 => {
            put(out, 0, 0, average2(i, x));
            put(out, 2, 1, average2(i, x));
            put(out, 0, 1, average2(j, i));
            put(out, 2, 2, average2(j, i));
            put(out, 0, 2, average2(k, j));
            put(out, 2, 3, average2(k, j));
            put(out, 0, 3, average2(l, k));
            put(out, 3, 0, average3(a, b, c));
            put(out, 2, 0, average3(x, a, b));
            put(out, 1, 0, average3(i, x, a));
            put(out, 3, 1, average3(i, x, a));
            put(out, 1, 1, average3(j, i, x));
            put(out, 3, 2, average3(j, i, x));
            put(out, 1, 2, average3(k, j, i));
            put(out, 3, 3, average3(k, j, i));
            put(out, 1, 3, average3(l, k, j));
        },
        else => {
            put(out, 0, 0, average2(i, j));
            put(out, 2, 0, average2(j, k));
            put(out, 0, 1, average2(j, k));
            put(out, 2, 1, average2(k, l));
            put(out, 0, 2, average2(k, l));
            put(out, 1, 0, average3(i, j, k));
            put(out, 3, 0, average3(j, k, l));
            put(out, 1, 1, average3(j, k, l));
            put(out, 3, 1, average3(k, l, l));
            put(out, 1, 2, average3(k, l, l));
            put(out, 3, 2, l);
            put(out, 2, 2, l);
            put(out, 0, 3, l);
            put(out, 1, 3, l);
            put(out, 2, 3, l);
            put(out, 3, 3, l);
        },
    }
}

fn absolute(value: i32) i32 {
    return if (value < 0) -value else value;
}

fn signed_clip_1(value: i32) i32 {
    return std.math.clamp(value, -128, 127);
}

fn signed_clip_2(value: i32) i32 {
    return std.math.clamp(value, -16, 15);
}

fn needs_filter(p: []const u8, pos: usize, step: usize, threshold: i32) bool {
    const p1: i32 = p[pos - 2 * step];
    const p0: i32 = p[pos - step];
    const q0: i32 = p[pos];
    const q1: i32 = p[pos + step];
    return 4 * absolute(p0 - q0) + absolute(p1 - q1) <= threshold;
}

fn needs_filter_inner(p: []const u8, pos: usize, step: usize, threshold: i32, inner: i32) bool {
    const p3: i32 = p[pos - 4 * step];
    const p2: i32 = p[pos - 3 * step];
    const p1: i32 = p[pos - 2 * step];
    const p0: i32 = p[pos - step];
    const q0: i32 = p[pos];
    const q1: i32 = p[pos + step];
    const q2: i32 = p[pos + 2 * step];
    const q3: i32 = p[pos + 3 * step];
    if (4 * absolute(p0 - q0) + absolute(p1 - q1) > threshold) {
        return false;
    }
    return absolute(p3 - p2) <= inner and absolute(p2 - p1) <= inner and absolute(p1 - p0) <= inner and absolute(q3 - q2) <= inner and absolute(q2 - q1) <= inner and absolute(q1 - q0) <= inner;
}

fn high_edge_variance(p: []const u8, pos: usize, step: usize, threshold: i32) bool {
    const p1: i32 = p[pos - 2 * step];
    const p0: i32 = p[pos - step];
    const q0: i32 = p[pos];
    const q1: i32 = p[pos + step];
    return absolute(p1 - p0) > threshold or absolute(q1 - q0) > threshold;
}

fn filter_2(p: []u8, pos: usize, step: usize) void {
    const p1: i32 = p[pos - 2 * step];
    const p0: i32 = p[pos - step];
    const q0: i32 = p[pos];
    const q1: i32 = p[pos + step];
    const a = 3 * (q0 - p0) + signed_clip_1(p1 - q1);
    const a1 = signed_clip_2((a + 4) >> 3);
    const a2 = signed_clip_2((a + 3) >> 3);
    p[pos - step] = clip8(p0 + a2);
    p[pos] = clip8(q0 - a1);
}

fn filter_4(p: []u8, pos: usize, step: usize) void {
    const p1: i32 = p[pos - 2 * step];
    const p0: i32 = p[pos - step];
    const q0: i32 = p[pos];
    const q1: i32 = p[pos + step];
    const a = 3 * (q0 - p0);
    const a1 = signed_clip_2((a + 4) >> 3);
    const a2 = signed_clip_2((a + 3) >> 3);
    const a3 = (a1 + 1) >> 1;
    p[pos - 2 * step] = clip8(p1 + a3);
    p[pos - step] = clip8(p0 + a2);
    p[pos] = clip8(q0 - a1);
    p[pos + step] = clip8(q1 - a3);
}

fn filter_6(p: []u8, pos: usize, step: usize) void {
    const p2: i32 = p[pos - 3 * step];
    const p1: i32 = p[pos - 2 * step];
    const p0: i32 = p[pos - step];
    const q0: i32 = p[pos];
    const q1: i32 = p[pos + step];
    const q2: i32 = p[pos + 2 * step];
    const a = signed_clip_1(3 * (q0 - p0) + signed_clip_1(p1 - q1));
    const a1 = (27 * a + 63) >> 7;
    const a2 = (18 * a + 63) >> 7;
    const a3 = (9 * a + 63) >> 7;
    p[pos - 3 * step] = clip8(p2 + a3);
    p[pos - 2 * step] = clip8(p1 + a2);
    p[pos - step] = clip8(p0 + a1);
    p[pos] = clip8(q0 - a1);
    p[pos + step] = clip8(q1 - a2);
    p[pos + 2 * step] = clip8(q2 - a3);
}

fn simple_loop(p: []u8, pos: usize, hstride: usize, vstride: usize, size: usize, threshold: i32) void {
    const limit = 2 * threshold + 1;
    for (0..size) |n| {
        const at = pos + n * vstride;
        if (needs_filter(p, at, hstride, limit)) {
            filter_2(p, at, hstride);
        }
    }
}

fn complex_loop(p: []u8, pos: usize, hstride: usize, vstride: usize, size: usize, threshold: i32, inner: i32, hev: i32, edge: bool) void {
    const limit = 2 * threshold + 1;
    for (0..size) |n| {
        const at = pos + n * vstride;
        if (needs_filter_inner(p, at, hstride, limit, inner)) {
            if (high_edge_variance(p, at, hstride, hev)) {
                filter_2(p, at, hstride);
            } else if (edge) {
                filter_6(p, at, hstride);
            } else {
                filter_4(p, at, hstride);
            }
        }
    }
}

fn run_loop_filter(planes: *const Planes, filters: []const Filter, mb_width: usize, mb_height: usize, simple: bool) void {
    const y_stride = planes.y_stride;
    const uv_stride = planes.uv_stride;

    for (0..mb_height) |mb_y| {
        for (0..mb_width) |mb_x| {
            const info = filters[mb_y * mb_width + mb_x];
            const limit: i32 = info.limit;
            if (limit == 0) {
                continue;
            }
            const inner = info.inner != 0;
            const ilevel: i32 = info.ilevel;
            const hev: i32 = info.hev;
            const y_pos = mb_y * 16 * y_stride + mb_x * 16;
            const uv_pos = mb_y * 8 * uv_stride + mb_x * 8;

            if (simple) {
                if (mb_x > 0) {
                    simple_loop(planes.y, y_pos, 1, y_stride, 16, limit + 4);
                }
                if (inner) {
                    for (1..4) |k| {
                        simple_loop(planes.y, y_pos + 4 * k, 1, y_stride, 16, limit);
                    }
                }
                if (mb_y > 0) {
                    simple_loop(planes.y, y_pos, y_stride, 1, 16, limit + 4);
                }
                if (inner) {
                    for (1..4) |k| {
                        simple_loop(planes.y, y_pos + 4 * k * y_stride, y_stride, 1, 16, limit);
                    }
                }
                continue;
            }

            if (mb_x > 0) {
                complex_loop(planes.y, y_pos, 1, y_stride, 16, limit + 4, ilevel, hev, true);
                complex_loop(planes.u, uv_pos, 1, uv_stride, 8, limit + 4, ilevel, hev, true);
                complex_loop(planes.v, uv_pos, 1, uv_stride, 8, limit + 4, ilevel, hev, true);
            }
            if (inner) {
                for (1..4) |k| {
                    complex_loop(planes.y, y_pos + 4 * k, 1, y_stride, 16, limit, ilevel, hev, false);
                }
                complex_loop(planes.u, uv_pos + 4, 1, uv_stride, 8, limit, ilevel, hev, false);
                complex_loop(planes.v, uv_pos + 4, 1, uv_stride, 8, limit, ilevel, hev, false);
            }
            if (mb_y > 0) {
                complex_loop(planes.y, y_pos, y_stride, 1, 16, limit + 4, ilevel, hev, true);
                complex_loop(planes.u, uv_pos, uv_stride, 1, 8, limit + 4, ilevel, hev, true);
                complex_loop(planes.v, uv_pos, uv_stride, 1, 8, limit + 4, ilevel, hev, true);
            }
            if (inner) {
                for (1..4) |k| {
                    complex_loop(planes.y, y_pos + 4 * k * y_stride, y_stride, 1, 16, limit, ilevel, hev, false);
                }
                complex_loop(planes.u, uv_pos + 4 * uv_stride, uv_stride, 1, 8, limit, ilevel, hev, false);
                complex_loop(planes.v, uv_pos + 4 * uv_stride, uv_stride, 1, 8, limit, ilevel, hev, false);
            }
        }
    }
}

pub fn free_planes(planes: Planes) void {
    memory.free_bytes(planes.y);
    memory.free_bytes(planes.u);
    memory.free_bytes(planes.v);
}

pub fn decode(data: []const u8) ?Planes {
    if (data.len < 10) {
        return null;
    }

    const tag: u32 = @as(u32, data[0]) | (@as(u32, data[1]) << 8) | (@as(u32, data[2]) << 16);
    if (tag & 1 != 0 or ((tag >> 1) & 7) > 3) {
        return null;
    }
    const first_size: usize = tag >> 5;
    if (data[3] != 0x9d or data[4] != 0x01 or data[5] != 0x2a) {
        return null;
    }

    const width: usize = (@as(usize, data[6]) | (@as(usize, data[7]) << 8)) & 0x3fff;
    const height: usize = (@as(usize, data[8]) | (@as(usize, data[9]) << 8)) & 0x3fff;
    if (width == 0 or height == 0 or width * height > image.pixels_maximum or 10 + first_size > data.len) {
        return null;
    }

    var reader = Bool.init(data[10 .. 10 + first_size]);

    _ = reader.bit(128);
    _ = reader.bit(128);

    var segments_enabled = false;
    var update_map = false;
    var absolute_delta = true;
    var segment_quant = [4]i32{ 0, 0, 0, 0 };
    var segment_filter = [4]i32{ 0, 0, 0, 0 };
    var segment_probability = [3]u32{ 255, 255, 255 };

    if (reader.bit(128) != 0) {
        segments_enabled = true;
        update_map = reader.bit(128) != 0;
        if (reader.bit(128) != 0) {
            absolute_delta = reader.bit(128) != 0;
            for (0..4) |s| {
                segment_quant[s] = reader.flag_signed(7);
            }
            for (0..4) |s| {
                segment_filter[s] = reader.flag_signed(6);
            }
        }
        if (update_map) {
            for (0..3) |s| {
                segment_probability[s] = if (reader.bit(128) != 0) reader.literal(8) else 255;
            }
        }
    }

    const simple_filter = reader.bit(128) != 0;
    const filter_level: i32 = @intCast(reader.literal(6));
    const sharpness: i32 = @intCast(reader.literal(3));
    var use_deltas = false;
    var reference_delta = [4]i32{ 0, 0, 0, 0 };
    var mode_delta = [4]i32{ 0, 0, 0, 0 };

    if (reader.bit(128) != 0) {
        use_deltas = true;
        if (reader.bit(128) != 0) {
            for (0..4) |s| {
                if (reader.bit(128) != 0) {
                    reference_delta[s] = reader.signed(6);
                }
            }
            for (0..4) |s| {
                if (reader.bit(128) != 0) {
                    mode_delta[s] = reader.signed(6);
                }
            }
        }
    }

    const filter_type: u32 = if (filter_level == 0) 0 else if (simple_filter) 1 else 2;

    const partition_count: usize = @as(usize, 1) << @intCast(reader.literal(2));
    const after_first = 10 + first_size;
    const sizes_length = 3 * (partition_count - 1);
    if (after_first + sizes_length > data.len) {
        return null;
    }

    var partitions: [8]Bool = undefined;
    var cursor = after_first + sizes_length;
    for (0..partition_count) |index| {
        var length = data.len - cursor;
        if (index + 1 < partition_count) {
            const at = after_first + 3 * index;
            const declared: usize = @as(usize, data[at]) | (@as(usize, data[at + 1]) << 8) | (@as(usize, data[at + 2]) << 16);
            length = @min(declared, length);
        }
        partitions[index] = Bool.init(data[cursor .. cursor + length]);
        cursor = cursor + length;
    }

    const base_q: i32 = @intCast(reader.literal(7));
    const y1_dc_delta = reader.flag_signed(4);
    const y2_dc_delta = reader.flag_signed(4);
    const y2_ac_delta = reader.flag_signed(4);
    const uv_dc_delta = reader.flag_signed(4);
    const uv_ac_delta = reader.flag_signed(4);

    _ = reader.bit(128);

    var probabilities: [1056]u8 = undefined;
    for (0..1056) |index| {
        probabilities[index] = if (reader.bit(tables.coefficients_update[index]) != 0) @intCast(reader.literal(8)) else tables.coefficients_default[index];
    }

    var use_skip = false;
    var skip_probability: u32 = 0;
    if (reader.bit(128) != 0) {
        use_skip = true;
        skip_probability = reader.literal(8);
    }

    var quant: [4]Quant = undefined;
    for (0..4) |s| {
        var q = base_q;
        if (segments_enabled) {
            q = segment_quant[s];
            if (!absolute_delta) {
                q = q + base_q;
            }
        }
        const y2_ac = (@as(i32, tables.ac_quant[clip_index(q + y2_ac_delta, 127)]) * 101581) >> 16;
        quant[s] = .{
            .y1_dc = tables.dc_quant[clip_index(q + y1_dc_delta, 127)],
            .y1_ac = tables.ac_quant[clip_index(q, 127)],
            .y2_dc = @as(i32, tables.dc_quant[clip_index(q + y2_dc_delta, 127)]) * 2,
            .y2_ac = if (y2_ac < 8) 8 else y2_ac,
            .uv_dc = tables.dc_quant[clip_index(q + uv_dc_delta, 117)],
            .uv_ac = tables.ac_quant[clip_index(q + uv_ac_delta, 127)],
        };
    }

    var strengths: [4][2]Filter = undefined;
    for (0..4) |s| {
        var base_level = filter_level;
        if (segments_enabled) {
            base_level = segment_filter[s];
            if (!absolute_delta) {
                base_level = base_level + filter_level;
            }
        }
        for (0..2) |is_sub| {
            var level = base_level;
            if (use_deltas) {
                level = level + reference_delta[0];
                if (is_sub == 1) {
                    level = level + mode_delta[0];
                }
            }
            level = std.math.clamp(level, 0, 63);
            var info: Filter = .{ .limit = 0, .ilevel = 0, .hev = 0, .inner = @intCast(is_sub) };
            if (level > 0) {
                var ilevel = level;
                if (sharpness > 0) {
                    ilevel = if (sharpness > 4) ilevel >> 2 else ilevel >> 1;
                    if (ilevel > 9 - sharpness) {
                        ilevel = 9 - sharpness;
                    }
                }
                if (ilevel < 1) {
                    ilevel = 1;
                }
                info.ilevel = @intCast(ilevel);
                info.limit = @intCast(2 * level + ilevel);
                info.hev = if (level >= 40) 2 else if (level >= 15) 1 else 0;
            }
            strengths[s][is_sub] = info;
        }
    }

    const mb_width = (width + 15) >> 4;
    const mb_height = (height + 15) >> 4;
    const y_stride = mb_width * 16;
    const uv_stride = mb_width * 8;

    const planes: Planes = .{
        .y = memory.allocate_bytes(y_stride * mb_height * 16),
        .u = memory.allocate_bytes(uv_stride * mb_height * 8),
        .v = memory.allocate_bytes(uv_stride * mb_height * 8),
        .y_stride = y_stride,
        .uv_stride = uv_stride,
        .width = width,
        .height = height,
    };
    @memset(planes.y, 0);
    @memset(planes.u, 0);
    @memset(planes.v, 0);

    const filters = if (std.heap.page_allocator.alloc(Filter, mb_width * mb_height)) |value| value else |_| @panic("memory error");
    defer std.heap.page_allocator.free(filters);
    const top_modes = memory.allocate_bytes(mb_width * 4);
    defer memory.free_bytes(top_modes);
    const top_nz = memory.allocate_bytes(mb_width * 9);
    defer memory.free_bytes(top_nz);
    @memset(top_modes, 0);
    @memset(top_nz, 0);

    for (0..mb_height) |mb_y| {
        var left_modes = [4]u8{ 0, 0, 0, 0 };
        var left_nz = [9]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0 };
        const tokens = &partitions[mb_y & (partition_count - 1)];

        for (0..mb_width) |mb_x| {
            var segment: usize = 0;
            if (update_map) {
                if (reader.bit(segment_probability[0]) == 0) {
                    segment = @intCast(reader.bit(segment_probability[1]));
                } else {
                    segment = 2 + @as(usize, @intCast(reader.bit(segment_probability[2])));
                }
            }

            var skip = false;
            if (use_skip) {
                skip = reader.bit(skip_probability) != 0;
            }

            const is_i4x4 = reader.bit(145) == 0;
            var y_mode: u32 = 0;
            var sub_modes: [16]u32 = undefined;
            const top_slice = top_modes[mb_x * 4 .. mb_x * 4 + 4];

            if (!is_i4x4) {
                if (reader.bit(156) != 0) {
                    y_mode = if (reader.bit(128) != 0) 1 else 3;
                } else {
                    y_mode = if (reader.bit(163) != 0) 2 else 0;
                }
                for (0..4) |n| {
                    top_slice[n] = @intCast(y_mode);
                    left_modes[n] = @intCast(y_mode);
                }
            } else {
                for (0..4) |row| {
                    var mode: u32 = left_modes[row];
                    for (0..4) |column| {
                        const offset = (@as(usize, top_slice[column]) * 10 + mode) * 9;
                        const p = tables.bmodes[offset .. offset + 9];
                        var node: i32 = bmode_tree[reader.bit(p[0])];
                        for (0..9) |_| {
                            if (node <= 0) {
                                break;
                            }
                            const index: usize = @intCast(node);
                            node = bmode_tree[2 * index + reader.bit(p[index])];
                        }
                        mode = @intCast(-node);
                        top_slice[column] = @intCast(mode);
                        sub_modes[row * 4 + column] = mode;
                    }
                    left_modes[row] = @intCast(mode);
                }
            }

            var uv_mode: u32 = 0;
            if (reader.bit(142) != 0) {
                if (reader.bit(114) == 0) {
                    uv_mode = 2;
                } else {
                    uv_mode = if (reader.bit(183) != 0) 1 else 3;
                }
            }

            var coefficients_y: [16][16]i16 = undefined;
            var coefficients_u: [4][16]i16 = undefined;
            var coefficients_v: [4][16]i16 = undefined;
            for (&coefficients_y) |*block| {
                @memset(block, 0);
            }
            for (&coefficients_u) |*block| {
                @memset(block, 0);
            }
            for (&coefficients_v) |*block| {
                @memset(block, 0);
            }

            const top_state = top_nz[mb_x * 9 .. mb_x * 9 + 9];
            var any_nonzero = false;

            if (skip) {
                for (0..8) |n| {
                    top_state[n] = 0;
                    left_nz[n] = 0;
                }
                if (!is_i4x4) {
                    top_state[8] = 0;
                    left_nz[8] = 0;
                }
            } else {
                const q = quant[segment];
                var first: usize = 0;
                var kind: usize = 3;

                if (!is_i4x4) {
                    var dc_block: [16]i16 = undefined;
                    @memset(&dc_block, 0);
                    const context: usize = top_state[8] + left_nz[8];
                    const count = get_coefficients(tokens, &probabilities, 1, context, q.y2_dc, q.y2_ac, 0, &dc_block);
                    top_state[8] = if (count > 0) 1 else 0;
                    left_nz[8] = top_state[8];
                    if (count > 1) {
                        inverse_walsh(&dc_block, &coefficients_y);
                    } else {
                        const dc0: i16 = @truncate((@as(i32, dc_block[0]) + 3) >> 3);
                        for (&coefficients_y) |*block| {
                            block[0] = dc0;
                        }
                    }
                    first = 1;
                    kind = 0;
                }

                for (0..4) |row| {
                    var l: u8 = left_nz[row];
                    for (0..4) |column| {
                        const context: usize = l + top_state[column];
                        const block = &coefficients_y[row * 4 + column];
                        const count = get_coefficients(tokens, &probabilities, kind, context, q.y1_dc, q.y1_ac, first, block);
                        l = if (count > first) 1 else 0;
                        top_state[column] = l;
                        if (count > 1 or block[0] != 0) {
                            any_nonzero = true;
                        }
                    }
                    left_nz[row] = l;
                }

                for (0..2) |channel| {
                    const blocks = if (channel == 0) &coefficients_u else &coefficients_v;
                    const top_base = 4 + channel * 2;
                    for (0..2) |row| {
                        var l: u8 = left_nz[top_base + row];
                        for (0..2) |column| {
                            const context: usize = l + top_state[top_base + column];
                            const block = &blocks[row * 2 + column];
                            const count = get_coefficients(tokens, &probabilities, 2, context, q.uv_dc, q.uv_ac, 0, block);
                            l = if (count > 0) 1 else 0;
                            top_state[top_base + column] = l;
                            if (count > 1 or block[0] != 0) {
                                any_nonzero = true;
                            }
                        }
                        left_nz[top_base + row] = l;
                    }
                }

                skip = !any_nonzero;
            }

            if (filter_type > 0) {
                var info = strengths[segment][if (is_i4x4) 1 else 0];
                if (!skip) {
                    info.inner = 1;
                }
                filters[mb_y * mb_width + mb_x] = info;
            }

            const x0 = mb_x * 16;
            const y0 = mb_y * 16;

            if (!is_i4x4) {
                predict_square(planes.y, y_stride, x0, y0, 16, y_mode);
                for (0..16) |n| {
                    add_transform(planes.y, y_stride, x0 + (n & 3) * 4, y0 + (n >> 2) * 4, &coefficients_y[n]);
                }
            } else {
                for (0..16) |n| {
                    const bx = x0 + (n & 3) * 4;
                    const by = y0 + (n >> 2) * 4;
                    var top: [8]i32 = undefined;
                    var left: [4]i32 = undefined;
                    var corner: i32 = 127;

                    for (0..4) |i| {
                        top[i] = if (by > 0) planes.y[(by - 1) * y_stride + bx + i] else 127;
                        left[i] = if (bx > 0) planes.y[(by + i) * y_stride + bx - 1] else 129;
                    }
                    if (by > 0) {
                        corner = if (bx > 0) planes.y[(by - 1) * y_stride + bx - 1] else 129;
                    }

                    const column = n & 3;
                    for (0..4) |i| {
                        var value: i32 = 127;
                        if (column < 3) {
                            if (by > 0) {
                                value = planes.y[(by - 1) * y_stride + bx + 4 + i];
                            }
                        } else if (mb_y > 0) {
                            if (mb_x + 1 < mb_width) {
                                value = planes.y[(y0 - 1) * y_stride + x0 + 16 + i];
                            } else {
                                value = planes.y[(y0 - 1) * y_stride + x0 + 15];
                            }
                        }
                        top[4 + i] = value;
                    }

                    var predicted: [16]u8 = undefined;
                    predict_subblock(sub_modes[n], &top, &left, corner, &predicted);
                    for (0..4) |i| {
                        @memcpy(planes.y[(by + i) * y_stride + bx ..][0..4], predicted[i * 4 ..][0..4]);
                    }
                    add_transform(planes.y, y_stride, bx, by, &coefficients_y[n]);
                }
            }

            const cx = mb_x * 8;
            const cy = mb_y * 8;
            predict_square(planes.u, planes.uv_stride, cx, cy, 8, uv_mode);
            predict_square(planes.v, planes.uv_stride, cx, cy, 8, uv_mode);
            for (0..4) |n| {
                add_transform(planes.u, planes.uv_stride, cx + (n & 1) * 4, cy + (n >> 1) * 4, &coefficients_u[n]);
                add_transform(planes.v, planes.uv_stride, cx + (n & 1) * 4, cy + (n >> 1) * 4, &coefficients_v[n]);
            }
        }
    }

    if (filter_type > 0) {
        run_loop_filter(&planes, filters, mb_width, mb_height, filter_type == 1);
    }

    return planes;
}

fn convert_pixel(y: u32, u: u32, v: u32) [3]u32 {
    const luma: i32 = @intCast((y * 19077) >> 8);
    const r = luma + @as(i32, @intCast((v * 26149) >> 8)) - 14234;
    const g = luma - @as(i32, @intCast((u * 6419) >> 8)) - @as(i32, @intCast((v * 13320) >> 8)) + 8708;
    const b = luma + @as(i32, @intCast((u * 33050) >> 8)) - 17685;
    return .{ shift_clip(r), shift_clip(g), shift_clip(b) };
}

fn shift_clip(value: i32) u32 {
    const shifted = value >> 6;
    return @intCast(std.math.clamp(shifted, 0, 255));
}

fn store(target: []u32, x: usize, y: u32, u: u32, v: u32, alpha: u32) void {
    const rgb = convert_pixel(y, u, v);
    var red = rgb[0];
    var green = rgb[1];
    var blue = rgb[2];
    if (alpha != 255) {
        red = (red * alpha + 255 * (255 - alpha) + 127) / 255;
        green = (green * alpha + 255 * (255 - alpha) + 127) / 255;
        blue = (blue * alpha + 255 * (255 - alpha) + 127) / 255;
    }
    target[x] = 0xFF000000 | (red << 16) | (green << 8) | blue;
}

fn load_uv(u: []const u8, v: []const u8, x: usize) u32 {
    return @as(u32, u[x]) | (@as(u32, v[x]) << 16);
}

fn upsample_rows(top_y: []const u8, bottom_y: ?[]const u8, top_u: []const u8, top_v: []const u8, cur_u: []const u8, cur_v: []const u8, top_alpha: ?[]const u8, bottom_alpha: ?[]const u8, top_dst: []u32, bottom_dst: ?[]u32, length: usize) void {
    const last_pair = (length - 1) >> 1;
    var tl_uv = load_uv(top_u, top_v, 0);
    var l_uv = load_uv(cur_u, cur_v, 0);

    {
        const uv = (3 * tl_uv + l_uv + 0x00020002) >> 2;
        store(top_dst, 0, top_y[0], uv & 255, uv >> 16, if (top_alpha) |a| a[0] else 255);
    }
    if (bottom_y) |by| {
        const uv = (3 * l_uv + tl_uv + 0x00020002) >> 2;
        store(bottom_dst.?, 0, by[0], uv & 255, uv >> 16, if (bottom_alpha) |a| a[0] else 255);
    }

    for (1..last_pair + 1) |x| {
        const t_uv = load_uv(top_u, top_v, x);
        const uv = load_uv(cur_u, cur_v, x);
        const average = tl_uv + t_uv + l_uv + uv + 0x00080008;
        const diagonal_12 = (average + 2 * (t_uv + l_uv)) >> 3;
        const diagonal_03 = (average + 2 * (tl_uv + uv)) >> 3;

        {
            const uv0 = (diagonal_12 + tl_uv) >> 1;
            const uv1 = (diagonal_03 + t_uv) >> 1;
            store(top_dst, 2 * x - 1, top_y[2 * x - 1], uv0 & 255, uv0 >> 16, if (top_alpha) |a| a[2 * x - 1] else 255);
            store(top_dst, 2 * x, top_y[2 * x], uv1 & 255, uv1 >> 16, if (top_alpha) |a| a[2 * x] else 255);
        }
        if (bottom_y) |by| {
            const uv0 = (diagonal_03 + l_uv) >> 1;
            const uv1 = (diagonal_12 + uv) >> 1;
            store(bottom_dst.?, 2 * x - 1, by[2 * x - 1], uv0 & 255, uv0 >> 16, if (bottom_alpha) |a| a[2 * x - 1] else 255);
            store(bottom_dst.?, 2 * x, by[2 * x], uv1 & 255, uv1 >> 16, if (bottom_alpha) |a| a[2 * x] else 255);
        }

        tl_uv = t_uv;
        l_uv = uv;
    }

    if (length & 1 == 0) {
        {
            const uv = (3 * tl_uv + l_uv + 0x00020002) >> 2;
            store(top_dst, length - 1, top_y[length - 1], uv & 255, uv >> 16, if (top_alpha) |a| a[length - 1] else 255);
        }
        if (bottom_y) |by| {
            const uv = (3 * l_uv + tl_uv + 0x00020002) >> 2;
            store(bottom_dst.?, length - 1, by[length - 1], uv & 255, uv >> 16, if (bottom_alpha) |a| a[length - 1] else 255);
        }
    }
}

pub fn to_image(planes: Planes, alpha: []const u8) image.Image {
    const width = planes.width;
    const height = planes.height;
    const pixels = memory.allocate_pixels(width * height);
    const chroma_width = (width + 1) >> 1;
    const has_alpha = alpha.len >= width * height;

    const y_rows = planes.y;
    const stride = planes.y_stride;
    const uv_stride = planes.uv_stride;

    upsample_rows(
        y_rows[0..width],
        null,
        planes.u[0..chroma_width],
        planes.v[0..chroma_width],
        planes.u[0..chroma_width],
        planes.v[0..chroma_width],
        if (has_alpha) alpha[0..width] else null,
        null,
        pixels[0..width],
        null,
        width,
    );

    var y: usize = 1;
    for (0..height) |_| {
        if (y + 1 >= height) {
            break;
        }
        const k = (y - 1) >> 1;
        const top_u = planes.u[k * uv_stride ..][0..chroma_width];
        const top_v = planes.v[k * uv_stride ..][0..chroma_width];
        const cur_u = planes.u[(k + 1) * uv_stride ..][0..chroma_width];
        const cur_v = planes.v[(k + 1) * uv_stride ..][0..chroma_width];
        const has_bottom = true;
        upsample_rows(
            y_rows[y * stride ..][0..width],
            if (has_bottom) y_rows[(y + 1) * stride ..][0..width] else null,
            top_u,
            top_v,
            cur_u,
            cur_v,
            if (has_alpha) alpha[y * width ..][0..width] else null,
            if (has_alpha and has_bottom) alpha[(y + 1) * width ..][0..width] else null,
            pixels[y * width ..][0..width],
            if (has_bottom) pixels[(y + 1) * width ..][0..width] else null,
            width,
        );
        y = y + 2;
    }

    if (height > 1 and height & 1 == 0) {
        const k = (height >> 1) - 1;
        upsample_rows(
            y_rows[(height - 1) * stride ..][0..width],
            null,
            planes.u[k * uv_stride ..][0..chroma_width],
            planes.v[k * uv_stride ..][0..chroma_width],
            planes.u[k * uv_stride ..][0..chroma_width],
            planes.v[k * uv_stride ..][0..chroma_width],
            if (has_alpha) alpha[(height - 1) * width ..][0..width] else null,
            null,
            pixels[(height - 1) * width ..][0..width],
            null,
            width,
        );
    }

    free_planes(planes);
    return .{ .pixels = pixels, .width = width, .height = height };
}
