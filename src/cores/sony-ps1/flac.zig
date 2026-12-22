const MAX_BLOCK = 8192;

var samples: [2][MAX_BLOCK]i32 = @splat(@splat(0));

const Bits = struct {
    data: []const u8,
    at: usize = 0,
    failed: bool = false,

    fn get(b: *Bits, count: u32) u32 {
        var value: u32 = 0;
        for (0..count) |_| {
            const byte = b.at >> 3;
            if (byte >= b.data.len) {
                b.failed = true;
                return 0;
            }
            value = (value << 1) | ((b.data[byte] >> @intCast(7 - (b.at & 7))) & 1);
            b.at = b.at + 1;
        }
        return value;
    }

    fn signed(b: *Bits, count: u32) i32 {
        if (count == 0) {
            return 0;
        }
        const shift: u5 = @intCast(32 - count);
        return @as(i32, @bitCast(b.get(count) << shift)) >> shift;
    }

    fn unary(b: *Bits) u32 {
        var zeros: u32 = 0;
        for (0..1 << 16) |_| {
            if (b.get(1) != 0 or b.failed) {
                break;
            }
            zeros = zeros + 1;
        }
        return zeros;
    }
};

fn residual(bits: *Bits, output: []i32, order: u32) bool {
    const method = bits.get(2);
    if (method > 1) {
        return false;
    }
    const parameter_bits: u32 = if (method == 0) 4 else 5;
    const escape: u32 = if (method == 0) 15 else 31;
    const partition_order = bits.get(4);
    const partitions = @as(u32, 1) << @intCast(partition_order);
    const length = @as(u32, @intCast(output.len)) >> @intCast(partition_order);
    var at: u32 = order;
    for (0..partitions) |partition| {
        const parameter = bits.get(parameter_bits);
        const end = length * (@as(u32, @intCast(partition)) + 1);
        if (end > output.len or end < at) {
            return false;
        }
        const raw = if (parameter == escape) bits.get(5) else 0;
        for (output[at..end]) |*sample| {
            if (parameter == escape) {
                sample.* = bits.signed(raw);
            } else {
                const high = bits.unary();
                const value = (high << @intCast(parameter)) | bits.get(parameter);
                sample.* = @as(i32, @intCast(value >> 1)) ^ -@as(i32, @intCast(value & 1));
            }
        }
        at = end;
    }
    return !bits.failed;
}

fn predict(output: []i32, coefficients: []const i32, shift: u32) void {
    const order = coefficients.len;
    for (order..output.len) |i| {
        var sum: i64 = 0;
        for (coefficients, 0..) |coefficient, j| {
            sum = sum +% @as(i64, coefficient) * output[i - 1 - j];
        }
        output[i] = output[i] +% @as(i32, @truncate(sum >> @intCast(shift)));
    }
}

const fixed = [5][]const i32{ &.{}, &.{1}, &.{ 2, -1 }, &.{ 3, -3, 1 }, &.{ 4, -6, 4, -1 } };

fn subframe(bits: *Bits, output: []i32, sample_bits: u32) bool {
    _ = bits.get(1);
    const kind = bits.get(6);
    var wasted: u32 = 0;
    if (bits.get(1) != 0) {
        wasted = bits.unary() + 1;
    }
    if (wasted >= sample_bits) {
        return false;
    }
    const depth = sample_bits - wasted;
    if (kind == 0) {
        @memset(output, bits.signed(depth));
    } else if (kind == 1) {
        for (output) |*sample| {
            sample.* = bits.signed(depth);
        }
    } else if (kind >= 8 and kind <= 12) {
        const order = kind - 8;
        if (order > output.len) {
            return false;
        }
        for (output[0..order]) |*sample| {
            sample.* = bits.signed(depth);
        }
        if (!residual(bits, output, order)) {
            return false;
        }
        predict(output, fixed[order], 0);
    } else if (kind >= 32) {
        const order = kind - 31;
        if (order > output.len) {
            return false;
        }
        for (output[0..order]) |*sample| {
            sample.* = bits.signed(depth);
        }
        const precision = bits.get(4) + 1;
        const shift = bits.signed(5);
        if (shift < 0) {
            return false;
        }
        var coefficients: [32]i32 = @splat(0);
        for (coefficients[0..order]) |*coefficient| {
            coefficient.* = bits.signed(precision);
        }
        if (!residual(bits, output, order)) {
            return false;
        }
        predict(output, coefficients[0..order], @intCast(shift));
    } else {
        return false;
    }
    if (wasted != 0) {
        for (output) |*sample| {
            sample.* = sample.* << @intCast(wasted);
        }
    }
    return !bits.failed;
}

fn frame(bits: *Bits) u32 {
    if (bits.get(14) != 0x3ffe) {
        return 0;
    }
    _ = bits.get(2);
    const size_code = bits.get(4);
    const rate_code = bits.get(4);
    const assignment = bits.get(4);
    _ = bits.get(4);
    const first = bits.get(8);
    for (0..6) |i| {
        if ((first << @intCast(i)) & 0xc0 != 0xc0) {
            break;
        }
        _ = bits.get(8);
    }
    var size: u32 = 0;
    switch (size_code) {
        0 => return 0,
        1 => size = 192,
        2...5 => size = @as(u32, 576) << @intCast(size_code - 2),
        6 => size = bits.get(8) + 1,
        7 => size = bits.get(16) + 1,
        else => size = @as(u32, 256) << @intCast(size_code - 8),
    }
    if (rate_code == 12) {
        _ = bits.get(8);
    } else if (rate_code == 13 or rate_code == 14) {
        _ = bits.get(16);
    }
    _ = bits.get(8);
    if (size > MAX_BLOCK or assignment < 1 or assignment > 10 or (assignment > 1 and assignment < 8)) {
        return 0;
    }
    for (0..2) |channel| {
        const side = (assignment == 8 and channel == 1) or (assignment == 9 and channel == 0) or (assignment == 10 and channel == 1);
        if (!subframe(bits, samples[channel][0..size], 16 + @as(u32, @intFromBool(side)))) {
            return 0;
        }
    }
    for (samples[0][0..size], samples[1][0..size]) |*left, *right| {
        if (assignment == 8) {
            right.* = left.* - right.*;
        } else if (assignment == 9) {
            left.* = left.* + right.*;
        } else if (assignment == 10) {
            const side = right.*;
            const middle = (left.* << 1) | (side & 1);
            left.* = (middle + side) >> 1;
            right.* = (middle - side) >> 1;
        }
    }
    bits.at = (bits.at + 7) & ~@as(usize, 7);
    _ = bits.get(16);
    return size;
}

pub fn decode(source: []const u8, output: []u8) bool {
    var bits = Bits{ .data = source };
    var at: usize = 0;
    for (0..output.len) |_| {
        if (at >= output.len) {
            break;
        }
        const size = frame(&bits);
        if (size == 0 or bits.failed) {
            return false;
        }
        for (0..size) |i| {
            if (at + 4 > output.len) {
                break;
            }
            for (0..2) |channel| {
                const value: u32 = @bitCast(samples[channel][i]);
                output[at] = @truncate(value >> 8);
                output[at + 1] = @truncate(value);
                at = at + 2;
            }
        }
    }
    return at >= output.len;
}
