const MATRIX_ROTATION = 0;
const MATRIX_LIGHT = 1;
const MATRIX_COLOR = 2;
const MATRIX_ODD = 3;
const VECTOR_T = 0;
const VECTOR_B = 1;
const VECTOR_FAR = 2;
const VECTOR_NONE = 3;
const VECTOR_IR = 3;

const masks = [32]u32{
    0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0x0000ffff, 0xffffffff, 0xffffffff, 0xffffffff,
    0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0x0000ffff, 0xffffffff, 0xffffffff, 0xffffffff,
    0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0x0000ffff, 0xffffffff, 0xffffffff, 0xffffffff,
    0xffffffff, 0xffffffff, 0x0000ffff, 0x0000ffff, 0xffffffff, 0x0000ffff, 0x0000ffff, 0xffffffff,
};

var control: [32]u32 = @splat(0);
var data: [32]u32 = @splat(0);
var flags: u32 = 0;
var reciprocals: [0x101]u8 = @splat(0);

pub fn power() void {
    control = @splat(0);
    data = @splat(0);
    flags = 0;
    var divisor: u32 = 0x8000;
    for (0..256) |_| {
        var x: u32 = 512;
        for (1..5) |_| {
            x = (x *% (1024 * 512 -% ((divisor >> 7) *% x))) >> 18;
        }
        reciprocals[(divisor >> 7) & 0xff] = @truncate(((x +% 1) >> 1) -% 0x101);
        divisor = divisor + 0x80;
    }
    reciprocals[0x100] = reciprocals[0xff];
}

fn flag(bit: u32) void {
    flags = flags | (@as(u32, 1) << @intCast(bit));
}

fn low(value: u32) i32 {
    const half: i16 = @bitCast(@as(u16, @truncate(value)));
    return half;
}

fn high(value: u32) i32 {
    return low(value >> 16);
}

fn word(value: u32) i32 {
    return @bitCast(value);
}

fn truncated(value: i64) i32 {
    return @truncate(value);
}

fn ir(index: usize) i32 {
    return low(data[8 + index]);
}

fn set_ir(index: usize, value: i32) void {
    data[8 + index] = @bitCast(low(@bitCast(value)));
}

fn mac(index: usize) i32 {
    return word(data[24 + index]);
}

fn set_mac(index: usize, value: i64) void {
    data[24 + index] = @bitCast(truncated(value));
}

fn component(vector: u32, element: u32) i32 {
    const value = data[vector * 2 + @intFromBool(element == 2)];
    return if (element == 1) high(value) else low(value);
}

fn color(shift: u5) i32 {
    return @intCast((data[6] >> shift) & 0xff);
}

fn saturate(which: u32, value: i32, lm: bool) i32 {
    const minimum: i32 = if (lm) 0 else -32768;
    if (value < minimum) {
        flag(24 - which);
        return minimum;
    }
    if (value > 32767) {
        flag(24 - which);
        return 32767;
    }
    return value;
}

fn overflow_44(which: u32, value: i64) i64 {
    if (value >= (1 << 43)) {
        flag(30 - which);
    }
    if (value < -(1 << 43)) {
        flag(27 - which);
    }
    return (value << 20) >> 20;
}

fn narrow_44(which: u32, value: i64) i64 {
    if (value >= 0x7ffffffffff) {
        flag(30 - which);
    }
    if (value < -0x80000000000) {
        flag(27 - which);
    }
    return (value << 20) >> 20;
}

fn checked_32(value: i64) i64 {
    if (value < -2147483648) {
        flag(15);
    }
    if (value > 2147483647) {
        flag(16);
    }
    return value;
}

fn clamp_color(which: u32, value: i32) u32 {
    if (value & ~@as(i32, 0xff) != 0) {
        flag(21 - which);
    }
    return @intCast(@max(0, @min(255, value)));
}

fn clamp_depth(value: i32) u32 {
    if (value < 0) {
        flag(18);
        return 0;
    }
    if (value > 65535) {
        flag(18);
        return 65535;
    }
    return @intCast(value);
}

fn clamp_screen(which: u32, value: i32) u32 {
    var result = value;
    if (value < -1024) {
        result = -1024;
        flag(14 - which);
    }
    if (value > 1023) {
        result = 1023;
        flag(14 - which);
    }
    return @as(u32, @bitCast(result)) & 0xffff;
}

fn clamp_unit(value: i32) i32 {
    if (value < 0 or value > 4096) {
        flag(12);
    }
    return @max(0, @min(4096, value));
}

fn ordering_depth(value: i32) u32 {
    if (flags & (1 << 15) != 0) {
        flag(18);
        return 0;
    }
    if (flags & (1 << 16) != 0) {
        flag(18);
        return 0xffff;
    }
    return clamp_depth(value);
}

fn push_color() void {
    const red = clamp_color(0, mac(1) >> 4);
    const green = clamp_color(1, mac(2) >> 4);
    const blue = clamp_color(2, mac(3) >> 4);
    data[20] = data[21];
    data[21] = data[22];
    data[22] = red | (green << 8) | (blue << 16) | (data[6] & 0xff000000);
}

fn mac_to_ir(lm: bool) void {
    set_ir(1, saturate(0, mac(1), lm));
    set_ir(2, saturate(1, mac(2), lm));
    set_ir(3, saturate(2, mac(3), lm));
}

fn row_of(matrix: u32, row: usize) [3]i32 {
    if (matrix == MATRIX_ODD) {
        if (row == 0) {
            const red = color(0) << 4;
            return .{ -red, red, ir(0) };
        }
        const value = low(control[row]);
        return .{ value, value, value };
    }
    const base = matrix * 8;
    return switch (row) {
        0 => .{ low(control[base]), high(control[base]), low(control[base + 1]) },
        1 => .{ high(control[base + 1]), low(control[base + 2]), high(control[base + 2]) },
        else => .{ low(control[base + 3]), high(control[base + 3]), low(control[base + 4]) },
    };
}

fn operand(vector: u32) [3]i32 {
    if (vector == VECTOR_IR) {
        return .{ ir(1), ir(2), ir(3) };
    }
    return .{ component(vector, 0), component(vector, 1), component(vector, 2) };
}

fn translation(which: u32, row: usize) i64 {
    if (which == VECTOR_NONE) {
        return 0;
    }
    return @as(i64, word(control[which * 8 + 5 + row])) << 12;
}

fn multiply(matrix: u32, vector: u32, offset: u32, shift: u6, lm: bool) void {
    const values = operand(vector);
    for (0..3) |i| {
        const which: u32 = @intCast(i);
        const row = row_of(matrix, i);
        var total = overflow_44(which, translation(offset, i) + @as(i64, row[0]) * values[0]);
        if (offset == VECTOR_FAR) {
            _ = saturate(which, truncated(total >> shift), false);
            total = 0;
        }
        total = overflow_44(which, total + @as(i64, row[1]) * values[1]);
        total = overflow_44(which, total + @as(i64, row[2]) * values[2]);
        set_mac(1 + i, total >> shift);
    }
    mac_to_ir(lm);
}

fn transform(vector: u32, shift: u6, lm: bool) void {
    const values = operand(vector);
    var depth: i64 = 0;
    for (0..3) |i| {
        const which: u32 = @intCast(i);
        const row = row_of(MATRIX_ROTATION, i);
        var total = translation(VECTOR_T, i);
        total = overflow_44(which, total + @as(i64, row[0]) * values[0]);
        total = overflow_44(which, total + @as(i64, row[1]) * values[1]);
        total = overflow_44(which, total + @as(i64, row[2]) * values[2]);
        set_mac(1 + i, total >> shift);
        depth = total;
    }
    set_ir(1, saturate(0, mac(1), lm));
    set_ir(2, saturate(1, mac(2), lm));
    const z = truncated(depth >> 12);
    if (z < -32768 or z > 32767) {
        flag(22);
    }
    const minimum: i32 = if (lm) 0 else -32768;
    set_ir(3, @max(minimum, @min(32767, mac(3))));
    data[16] = data[17];
    data[17] = data[18];
    data[18] = data[19];
    data[19] = clamp_depth(z);
}

fn reciprocal(divisor: u32) i32 {
    const x: i32 = 0x101 + @as(i32, reciprocals[((divisor & 0x7fff) + 0x40) >> 7]);
    const first = (@as(i32, @intCast(divisor)) * -x + 0x80) >> 8;
    return (x * (131072 + first) + 0x80) >> 8;
}

fn divide(dividend: u32, divisor: u32) i64 {
    if (divisor * 2 > dividend) {
        const bias: u5 = @intCast(@clz(@as(u16, @truncate(divisor))));
        const top = dividend << bias;
        const bottom = divisor << bias;
        const factor: u64 = @intCast(reciprocal(bottom | 0x8000));
        const result = (@as(u64, top) * factor + 32768) >> 16;
        return @intCast(@min(result, 0x1ffff));
    }
    flag(17);
    return 0x1ffff;
}

fn project() i64 {
    const scale = divide(control[26] & 0xffff, data[19] & 0xffff);
    set_mac(0, checked_32(@as(i64, word(control[24])) + ir(1) * scale) >> 16);
    const x = clamp_screen(0, mac(0));
    set_mac(0, checked_32(@as(i64, word(control[25])) + ir(2) * scale) >> 16);
    data[15] = x | (clamp_screen(1, mac(0)) << 16);
    data[12] = data[13];
    data[13] = data[14];
    data[14] = data[15];
    return scale;
}

fn depth_cue_factor(scale: i64) void {
    const value = @as(i64, word(control[28])) + low(control[27]) * scale;
    set_mac(0, checked_32(value));
    set_ir(0, clamp_unit(truncated(value >> 12)));
}

fn perspective(count: u32, shift: u6, lm: bool) void {
    for (0..count) |i| {
        transform(@intCast(i), shift, lm);
        const scale = project();
        if (i + 1 == count) {
            depth_cue_factor(scale);
        }
    }
}

fn far(index: usize) i64 {
    return @as(i64, word(control[21 + index])) << 12;
}

fn fade(source: [3]i32, shift: u6, lm: bool) void {
    for (0..3) |i| {
        const which: u32 = @intCast(i);
        const base = @as(i64, source[i]);
        set_mac(1 + i, narrow_44(which, far(i) - base) >> shift);
        const step = @as(i64, ir(0)) * saturate(which, mac(1 + i), false);
        set_mac(1 + i, narrow_44(which, base + step) >> shift);
    }
    mac_to_ir(lm);
    push_color();
}

fn shifted_color(value: u32) [3]i32 {
    return .{
        @intCast((value & 0xff) << 16),
        @intCast(((value >> 8) & 0xff) << 16),
        @intCast(((value >> 16) & 0xff) << 16),
    };
}

fn lit_color() [3]i32 {
    return .{ (color(0) << 4) * ir(1), (color(8) << 4) * ir(2), (color(16) << 4) * ir(3) };
}

fn apply_color(shift: u6, lm: bool) void {
    const product = lit_color();
    for (0..3) |i| {
        set_mac(1 + i, product[i] >> @intCast(shift));
    }
    mac_to_ir(lm);
    push_color();
}

fn light(vector: u32, shift: u6, lm: bool) void {
    multiply(MATRIX_LIGHT, vector, VECTOR_NONE, shift, lm);
    multiply(MATRIX_COLOR, VECTOR_IR, VECTOR_B, shift, lm);
}

fn interpolate(shift: u6, lm: bool) void {
    for (0..3) |i| {
        const which: u32 = @intCast(i);
        const base = @as(i64, ir(1 + i)) << 12;
        set_mac(1 + i, narrow_44(which, far(i) - base) >> shift);
    }
    for (0..3) |i| {
        const which: u32 = @intCast(i);
        const base = @as(i64, ir(1 + i)) << 12;
        const step = @as(i64, ir(0)) * saturate(which, mac(1 + i), false);
        set_mac(1 + i, narrow_44(which, (base + step) >> shift));
    }
    mac_to_ir(lm);
    push_color();
}

fn outer_product(shift: u6, lm: bool) void {
    const x: i64 = ir(1);
    const y: i64 = ir(2);
    const z: i64 = ir(3);
    const r0: i64 = low(control[0]);
    const r1: i64 = low(control[2]);
    const r2: i64 = low(control[4]);
    set_mac(1, truncated(r1 * z - r2 * y) >> @intCast(shift));
    set_mac(2, truncated(r2 * x - r0 * z) >> @intCast(shift));
    set_mac(3, truncated(r0 * y - r1 * x) >> @intCast(shift));
    mac_to_ir(lm);
}

fn general(shift: u6, lm: bool, accumulate: bool) void {
    for (0..3) |i| {
        const product = @as(i64, ir(0)) * ir(1 + i);
        if (accumulate) {
            const base = @as(i64, mac(1 + i)) << shift;
            set_mac(1 + i, narrow_44(@intCast(i), base + product) >> shift);
        } else {
            set_mac(1 + i, product >> shift);
        }
    }
    mac_to_ir(lm);
    push_color();
}

fn clip_winding() void {
    const x0: i64 = low(data[12]);
    const y0: i64 = high(data[12]);
    const x1: i64 = low(data[13]);
    const y1: i64 = high(data[13]);
    const x2: i64 = low(data[14]);
    const y2: i64 = high(data[14]);
    set_mac(0, checked_32(x0 * (y1 - y2) + x1 * (y2 - y0) + x2 * (y0 - y1)));
}

fn average(factor: u32, first: usize) void {
    var sum: i64 = 0;
    for (first..4) |i| {
        sum = sum + (data[16 + i] & 0xffff);
    }
    set_mac(0, checked_32(low(factor) * sum));
    data[7] = ordering_depth(mac(0) >> 12);
}

pub fn instruction(instr: u32) i32 {
    flags = 0;
    const shift: u6 = if (instr & (1 << 19) != 0) 12 else 0;
    const matrix = (instr >> 17) & 3;
    const vector = (instr >> 15) & 3;
    const offset = (instr >> 13) & 3;
    const lm = instr & (1 << 10) != 0;
    var cycles: i32 = 1;
    switch (instr & 0x3f) {
        0x00, 0x01 => {
            perspective(1, shift, lm);
            cycles = 15;
        },
        0x30 => {
            perspective(3, shift, lm);
            cycles = 23;
        },
        0x06 => {
            clip_winding();
            cycles = 8;
        },
        0x0c => {
            outer_product(shift, lm);
            cycles = 6;
        },
        0x10 => {
            fade(shifted_color(data[6]), shift, lm);
            cycles = 8;
        },
        0x11 => {
            interpolate(shift, lm);
            cycles = 8;
        },
        0x12 => {
            multiply(matrix, vector, offset, shift, lm);
            cycles = 8;
        },
        0x13 => {
            light(0, shift, lm);
            fade(lit_color(), shift, lm);
            cycles = 19;
        },
        0x16 => {
            for (0..3) |i| {
                light(@intCast(i), shift, lm);
                fade(lit_color(), shift, lm);
            }
            cycles = 44;
        },
        0x14 => {
            multiply(MATRIX_COLOR, VECTOR_IR, VECTOR_B, shift, lm);
            fade(lit_color(), shift, lm);
            cycles = 13;
        },
        0x1a, 0x29 => {
            fade(lit_color(), shift, lm);
            cycles = 8;
        },
        0x1b => {
            light(0, shift, lm);
            apply_color(shift, lm);
            cycles = 17;
        },
        0x3f => {
            for (0..3) |i| {
                light(@intCast(i), shift, lm);
                apply_color(shift, lm);
            }
            cycles = 39;
        },
        0x1c => {
            multiply(MATRIX_COLOR, VECTOR_IR, VECTOR_B, shift, lm);
            apply_color(shift, lm);
            cycles = 11;
        },
        0x1e => {
            light(0, shift, lm);
            push_color();
            cycles = 14;
        },
        0x20 => {
            for (0..3) |i| {
                light(@intCast(i), shift, lm);
                push_color();
            }
            cycles = 30;
        },
        0x28 => {
            for (1..4) |i| {
                set_mac(i, (ir(i) * ir(i)) >> @intCast(shift));
            }
            mac_to_ir(lm);
            cycles = 5;
        },
        0x2a => {
            for (0..3) |_| {
                fade(shifted_color(data[20]), shift, lm);
            }
            cycles = 17;
        },
        0x2d => {
            average(control[29], 1);
            cycles = 5;
        },
        0x2e => {
            average(control[30], 0);
            cycles = 5;
        },
        0x3d => {
            general(shift, lm, false);
            cycles = 5;
        },
        0x3e => {
            general(shift, lm, true);
            cycles = 5;
        },
        else => {},
    }
    if (flags & 0x7f87e000 != 0) {
        flag(31);
    }
    control[31] = flags;
    return cycles - 1;
}

pub fn write_control(which: u32, value: u32) void {
    const mask = masks[which];
    control[which] = (value & mask) | (control[which] & ~mask);
    if (which == 31) {
        const summary: u32 = if (value & 0x7f87e000 != 0) 0x80000000 else 0;
        control[31] = (value & 0x7ffff000) | summary;
    }
}

pub fn read_control(which: u32) u32 {
    return switch (which) {
        4, 12, 20, 26, 27, 29, 30 => @bitCast(low(control[which])),
        else => control[which],
    };
}

pub fn write_data(which: u32, value: u32) void {
    switch (which) {
        1, 3, 5, 8, 9, 10, 11 => data[which] = @bitCast(low(value)),
        7, 16, 17, 18, 19 => data[which] = value & 0xffff,
        14 => {
            data[14] = value;
            data[15] = value;
        },
        15 => {
            data[15] = value;
            data[12] = data[13];
            data[13] = data[14];
            data[14] = data[15];
        },
        28 => {
            set_ir(1, @intCast((value & 0x1f) << 7));
            set_ir(2, @intCast(((value >> 5) & 0x1f) << 7));
            set_ir(3, @intCast(((value >> 10) & 0x1f) << 7));
        },
        30 => {
            data[30] = value;
            data[31] = @clz(value ^ (0 -% (value >> 31)));
        },
        29, 31 => {},
        else => data[which] = value,
    }
}

fn five_bits(value: i32) u32 {
    return @intCast(@max(0, @min(31, value >> 7)));
}

pub fn read_data(which: u32) u32 {
    return switch (which) {
        1, 3, 5 => @bitCast(low(data[which])),
        15 => data[14],
        28, 29 => five_bits(ir(1)) | (five_bits(ir(2)) << 5) | (five_bits(ir(3)) << 10),
        else => data[which],
    };
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &control,
        &data,
        &flags,
    });
}
