const Encoding = enum { bits, quint, trit };

const Value = struct {
    encoding: Encoding = .bits,
    num_bits: u32 = 0,
    bit_value: u32 = 0,
    extra: u32 = 0,
};

fn popcount(value: u32) u32 {
    return @popCount(value);
}

fn make_encoding(maximum: u32) Value {
    var value = maximum;
    for (0..256) |_| {
        if (value == 0) {
            break;
        }
        const check = value + 1;
        if ((check & (check - 1)) == 0) {
            return .{ .encoding = .bits, .num_bits = popcount(value) };
        }
        if (check % 3 == 0 and ((check / 3) & ((check / 3) - 1)) == 0) {
            return .{ .encoding = .trit, .num_bits = popcount(check / 3 - 1) };
        }
        if (check % 5 == 0 and ((check / 5) & ((check / 5) - 1)) == 0) {
            return .{ .encoding = .quint, .num_bits = popcount(check / 5 - 1) };
        }
        value = value - 1;
    }
    return .{ .encoding = .bits, .num_bits = 0 };
}

fn bit_length(value: Value, count: u32) u32 {
    var total = value.num_bits * count;
    if (value.encoding == .trit) {
        total = total + (count * 8 + 4) / 5;
    } else if (value.encoding == .quint) {
        total = total + (count * 7 + 2) / 3;
    }
    return total;
}

const Reader = struct {
    data: [16]u8,
    position: u32 = 0,

    fn bit(self: *Reader) u32 {
        if (self.position >= 128) {
            return 0;
        }
        const result = (self.data[self.position >> 3] >> @intCast(self.position & 7)) & 1;
        self.position = self.position + 1;
        return result;
    }

    fn bits(self: *Reader, count: u32) u32 {
        var result: u32 = 0;
        for (0..count) |i| {
            result = result | (self.bit() << @intCast(i));
        }
        return result;
    }
};

fn bits_of(value: u32, start: u5, end: u5) u32 {
    const width: u5 = end - start + 1;
    const mask: u32 = (@as(u32, 1) << width) - 1;
    return (value >> start) & mask;
}

fn bit_of(value: u32, position: u5) u32 {
    return (value >> position) & 1;
}

const Sequence = struct {
    items: [256]Value = undefined,
    count: usize = 0,

    fn push(self: *Sequence, value: Value) void {
        if (self.count < self.items.len) {
            self.items[self.count] = value;
            self.count = self.count + 1;
        }
    }
};

fn decode_trits(reader: *Reader, sequence: *Sequence, width: u32) void {
    var m: [5]u32 = undefined;
    var t: [5]u32 = undefined;
    m[0] = reader.bits(width);
    var packed_value: u32 = reader.bits(2);
    m[1] = reader.bits(width);
    packed_value = packed_value | (reader.bits(2) << 2);
    m[2] = reader.bits(width);
    packed_value = packed_value | (reader.bit() << 4);
    m[3] = reader.bits(width);
    packed_value = packed_value | (reader.bits(2) << 5);
    m[4] = reader.bits(width);
    packed_value = packed_value | (reader.bit() << 7);
    var c: u32 = 0;
    if (bits_of(packed_value, 2, 4) == 7) {
        c = (bits_of(packed_value, 5, 7) << 2) | bits_of(packed_value, 0, 1);
        t[4] = 2;
        t[3] = 2;
    } else {
        c = bits_of(packed_value, 0, 4);
        if (bits_of(packed_value, 5, 6) == 3) {
            t[4] = 2;
            t[3] = bit_of(packed_value, 7);
        } else {
            t[4] = bit_of(packed_value, 7);
            t[3] = bits_of(packed_value, 5, 6);
        }
    }
    if (bits_of(c, 0, 1) == 3) {
        t[2] = 2;
        t[1] = bit_of(c, 4);
        t[0] = (bit_of(c, 3) << 1) | (bit_of(c, 2) & (~bit_of(c, 3) & 1));
    } else if (bits_of(c, 2, 3) == 3) {
        t[2] = 2;
        t[1] = 2;
        t[0] = bits_of(c, 0, 1);
    } else {
        t[2] = bit_of(c, 4);
        t[1] = bits_of(c, 2, 3);
        t[0] = (bit_of(c, 1) << 1) | (bit_of(c, 0) & (~bit_of(c, 1) & 1));
    }
    for (0..5) |i| {
        sequence.push(.{ .encoding = .trit, .num_bits = width, .bit_value = m[i], .extra = t[i] });
    }
}

fn decode_quints(reader: *Reader, sequence: *Sequence, width: u32) void {
    var m: [3]u32 = undefined;
    var q: [3]u32 = undefined;
    m[0] = reader.bits(width);
    var packed_value: u32 = reader.bits(3);
    m[1] = reader.bits(width);
    packed_value = packed_value | (reader.bits(2) << 3);
    m[2] = reader.bits(width);
    packed_value = packed_value | (reader.bits(2) << 5);
    if (bits_of(packed_value, 1, 2) == 3 and bits_of(packed_value, 5, 6) == 0) {
        q[0] = 4;
        q[1] = 4;
        q[2] = (bit_of(packed_value, 0) << 2) | ((bit_of(packed_value, 4) & (~bit_of(packed_value, 0) & 1)) << 1) | (bit_of(packed_value, 3) & (~bit_of(packed_value, 0) & 1));
    } else {
        var c: u32 = 0;
        if (bits_of(packed_value, 1, 2) == 3) {
            q[2] = 4;
            c = (bits_of(packed_value, 3, 4) << 3) | ((~bits_of(packed_value, 5, 6) & 3) << 1) | bit_of(packed_value, 0);
        } else {
            q[2] = bits_of(packed_value, 5, 6);
            c = bits_of(packed_value, 0, 4);
        }
        if (bits_of(c, 0, 2) == 5) {
            q[1] = 4;
            q[0] = bits_of(c, 3, 4);
        } else {
            q[1] = bits_of(c, 3, 4);
            q[0] = bits_of(c, 0, 2);
        }
    }
    for (0..3) |i| {
        sequence.push(.{ .encoding = .quint, .num_bits = width, .bit_value = m[i], .extra = q[i] });
    }
}

fn decode_sequence(sequence: *Sequence, reader: *Reader, maximum: u32, count: u32) void {
    var template = make_encoding(maximum);
    var decoded: u32 = 0;
    for (0..256) |_| {
        if (decoded >= count) {
            break;
        }
        switch (template.encoding) {
            .quint => {
                decode_quints(reader, sequence, template.num_bits);
                decoded = decoded + 3;
            },
            .trit => {
                decode_trits(reader, sequence, template.num_bits);
                decoded = decoded + 5;
            },
            .bits => {
                template.bit_value = reader.bits(template.num_bits);
                sequence.push(template);
                decoded = decoded + 1;
            },
        }
    }
}

fn replicate(value: u32, from: u32, to: u32) u32 {
    if (from == 0) {
        return 0;
    }
    var result: u32 = 0;
    var shift: i32 = @as(i32, @intCast(to)) - @as(i32, @intCast(from));
    const masked = value & ((@as(u32, 1) << @intCast(from)) - 1);
    for (0..32) |_| {
        if (shift <= -@as(i32, @intCast(from))) {
            break;
        }
        if (shift >= 0) {
            result = result | (masked << @intCast(shift));
        } else {
            result = result | (masked >> @intCast(-shift));
        }
        shift = shift - @as(i32, @intCast(from));
    }
    return result;
}

const Info = struct {
    width: u32 = 0,
    height: u32 = 0,
    dual: bool = false,
    maximum: u32 = 0,
    failed: bool = false,
    void_extent: bool = false,
    void_extent_hdr: bool = false,

    fn count(self: Info) u32 {
        const base = self.width * self.height;
        return if (self.dual) base * 2 else base;
    }

    fn packed_bits(self: Info) u32 {
        return bit_length(make_encoding(self.maximum), self.count());
    }
};

fn block_info(reader: *Reader) Info {
    var info: Info = .{};
    const mode = reader.bits(11);
    if ((mode & 0x1FF) == 0x1FC) {
        if ((mode & 0x200) != 0) {
            info.void_extent_hdr = true;
        } else {
            info.void_extent = true;
        }
        if ((mode & 0x400) == 0 or reader.bit() == 0) {
            info.failed = true;
        }
        return info;
    }
    if ((mode & 0xF) == 0) {
        info.failed = true;
        return info;
    }
    if ((mode & 0x3) == 0 and (mode & 0x1C0) == 0x1C0) {
        info.failed = true;
        return info;
    }
    var layout: u32 = 0;
    if ((mode & 0x3) != 0) {
        if ((mode & 0x8) != 0) {
            if ((mode & 0x4) != 0) {
                layout = if ((mode & 0x100) != 0) 4 else 3;
            } else {
                layout = 2;
            }
        } else {
            layout = if ((mode & 0x4) != 0) 1 else 0;
        }
    } else {
        if ((mode & 0x100) != 0) {
            if ((mode & 0x80) != 0) {
                layout = if ((mode & 0x20) != 0) 8 else 7;
            } else {
                layout = 9;
            }
        } else {
            layout = if ((mode & 0x80) != 0) 6 else 5;
        }
    }
    var r: u32 = if ((mode & 0x10) != 0) 1 else 0;
    if (layout < 5) {
        r = r | ((mode & 0x3) << 1);
    } else {
        r = r | ((mode & 0xC) >> 1);
    }
    if (r < 2 or r > 7) {
        info.failed = true;
        return info;
    }
    const a = (mode >> 5) & 0x3;
    switch (layout) {
        0 => {
            info.width = ((mode >> 7) & 3) + 4;
            info.height = a + 2;
        },
        1 => {
            info.width = ((mode >> 7) & 3) + 8;
            info.height = a + 2;
        },
        2 => {
            info.width = a + 2;
            info.height = ((mode >> 7) & 3) + 8;
        },
        3 => {
            info.width = a + 2;
            info.height = ((mode >> 7) & 1) + 6;
        },
        4 => {
            info.width = ((mode >> 7) & 1) + 2;
            info.height = a + 2;
        },
        5 => {
            info.width = 12;
            info.height = a + 2;
        },
        6 => {
            info.width = a + 2;
            info.height = 12;
        },
        7 => {
            info.width = 6;
            info.height = 10;
        },
        8 => {
            info.width = 10;
            info.height = 6;
        },
        else => {
            info.width = a + 6;
            info.height = ((mode >> 9) & 3) + 6;
        },
    }
    const dual = layout != 9 and (mode & 0x400) != 0;
    const high = layout != 9 and (mode & 0x200) != 0;
    const low_table = [6]u32{ 1, 2, 3, 4, 5, 7 };
    const high_table = [6]u32{ 9, 11, 15, 19, 23, 31 };
    info.maximum = if (high) high_table[r - 2] else low_table[r - 2];
    info.dual = dual;
    return info;
}

fn unquantize_weight(value: Value) u32 {
    const bit_value = value.bit_value;
    const width = value.num_bits;
    const a: u32 = if ((bit_value & 1) != 0) 0x7F else 0;
    var b: u32 = 0;
    var c: u32 = 0;
    var result: u32 = 0;
    switch (value.encoding) {
        .bits => result = replicate(bit_value, width, 6),
        .trit => {
            switch (width) {
                0 => {
                    const table = [3]u32{ 0, 32, 63 };
                    result = table[@min(value.extra, 2)];
                },
                1 => c = 50,
                2 => {
                    c = 23;
                    const bb = (bit_value >> 1) & 1;
                    b = (bb << 6) | (bb << 2) | bb;
                },
                else => {
                    c = 11;
                    const cb = (bit_value >> 1) & 3;
                    b = (cb << 5) | cb;
                },
            }
        },
        .quint => {
            switch (width) {
                0 => {
                    const table = [5]u32{ 0, 16, 32, 47, 63 };
                    result = table[@min(value.extra, 4)];
                },
                1 => c = 28,
                else => {
                    c = 13;
                    const bb = (bit_value >> 1) & 1;
                    b = (bb << 6) | (bb << 1);
                },
            }
        },
    }
    if (value.encoding != .bits and width > 0) {
        result = value.extra * c + b;
        result = result ^ a;
        result = (a & 0x20) | (result >> 2);
    }
    if (result > 32) {
        result = result + 1;
    }
    return result;
}

fn unquantize_color(value: Value) u32 {
    const bit_value = value.bit_value;
    const width = value.num_bits;
    const a: u32 = if ((bit_value & 1) != 0) 0x1FF else 0;
    var b: u32 = 0;
    var c: u32 = 0;
    switch (value.encoding) {
        .bits => return replicate(bit_value, width, 8),
        .trit => {
            switch (width) {
                1 => c = 204,
                2 => {
                    c = 93;
                    const bb = (bit_value >> 1) & 1;
                    b = (bb << 8) | (bb << 4) | (bb << 2) | (bb << 1);
                },
                3 => {
                    c = 44;
                    const cb = (bit_value >> 1) & 3;
                    b = (cb << 7) | (cb << 2) | cb;
                },
                4 => {
                    c = 22;
                    const dcb = (bit_value >> 1) & 7;
                    b = (dcb << 6) | dcb;
                },
                5 => {
                    c = 11;
                    const edcb = (bit_value >> 1) & 0xF;
                    b = (edcb << 5) | (edcb >> 2);
                },
                else => {
                    c = 5;
                    const fedcb = (bit_value >> 1) & 0x1F;
                    b = (fedcb << 4) | (fedcb >> 4);
                },
            }
        },
        .quint => {
            switch (width) {
                1 => c = 113,
                2 => {
                    c = 54;
                    const bb = (bit_value >> 1) & 1;
                    b = (bb << 8) | (bb << 3) | (bb << 2);
                },
                3 => {
                    c = 26;
                    const cb = (bit_value >> 1) & 3;
                    b = (cb << 7) | (cb << 1) | (cb >> 1);
                },
                4 => {
                    c = 13;
                    const dcb = (bit_value >> 1) & 7;
                    b = (dcb << 6) | (dcb >> 1);
                },
                else => {
                    c = 6;
                    const edcb = (bit_value >> 1) & 0xF;
                    b = (edcb << 5) | (edcb >> 3);
                },
            }
        },
    }
    var t = value.extra * c + b;
    t = t ^ a;
    return (a & 0x80) | (t >> 2);
}

fn hash52(input: u32) u32 {
    var p = input;
    p = p ^ (p >> 15);
    p = p -% (p << 17);
    p = p +% (p << 7);
    p = p +% (p << 4);
    p = p ^ (p >> 5);
    p = p +% (p << 16);
    p = p ^ (p >> 7);
    p = p ^ (p >> 3);
    p = p ^ (p << 6);
    p = p ^ (p >> 17);
    return p;
}

fn select_partition(seed_in: i32, x_in: i32, y_in: i32, count: i32, small: bool) u32 {
    if (count == 1) {
        return 0;
    }
    var x = x_in;
    var y = y_in;
    if (small) {
        x = x << 1;
        y = y << 1;
    }
    const seed = seed_in + (count - 1) * 1024;
    const rnum = hash52(@bitCast(seed));
    var s: [12]u32 = undefined;
    s[0] = rnum & 0xF;
    s[1] = (rnum >> 4) & 0xF;
    s[2] = (rnum >> 8) & 0xF;
    s[3] = (rnum >> 12) & 0xF;
    s[4] = (rnum >> 16) & 0xF;
    s[5] = (rnum >> 20) & 0xF;
    s[6] = (rnum >> 24) & 0xF;
    s[7] = (rnum >> 28) & 0xF;
    s[8] = (rnum >> 18) & 0xF;
    s[9] = (rnum >> 22) & 0xF;
    s[10] = (rnum >> 26) & 0xF;
    s[11] = ((rnum >> 30) | (rnum << 2)) & 0xF;
    for (0..12) |i| {
        s[i] = (s[i] * s[i]) & 0xFF;
    }
    var sh1: u5 = 0;
    var sh2: u5 = 0;
    if ((seed & 1) != 0) {
        sh1 = if ((seed & 2) != 0) 4 else 5;
        sh2 = if (count == 3) 6 else 5;
    } else {
        sh1 = if (count == 3) 6 else 5;
        sh2 = if ((seed & 2) != 0) 4 else 5;
    }
    const sh3: u5 = if ((seed & 0x10) != 0) sh1 else sh2;
    s[0] = s[0] >> sh1;
    s[1] = s[1] >> sh2;
    s[2] = s[2] >> sh1;
    s[3] = s[3] >> sh2;
    s[4] = s[4] >> sh1;
    s[5] = s[5] >> sh2;
    s[6] = s[6] >> sh1;
    s[7] = s[7] >> sh2;
    s[8] = s[8] >> sh3;
    s[9] = s[9] >> sh3;
    s[10] = s[10] >> sh3;
    s[11] = s[11] >> sh3;
    const xs: i32 = x;
    const ys: i32 = y;
    var a: i32 = @as(i32, @intCast(s[0])) * xs + @as(i32, @intCast(s[1])) * ys + @as(i32, @bitCast(rnum >> 14));
    var b: i32 = @as(i32, @intCast(s[2])) * xs + @as(i32, @intCast(s[3])) * ys + @as(i32, @bitCast(rnum >> 10));
    var c: i32 = @as(i32, @intCast(s[4])) * xs + @as(i32, @intCast(s[5])) * ys + @as(i32, @bitCast(rnum >> 6));
    var d: i32 = @as(i32, @intCast(s[6])) * xs + @as(i32, @intCast(s[7])) * ys + @as(i32, @bitCast(rnum >> 2));
    a = a & 0x3F;
    b = b & 0x3F;
    c = c & 0x3F;
    d = d & 0x3F;
    if (count < 4) {
        d = 0;
    }
    if (count < 3) {
        c = 0;
    }
    if (a >= b and a >= c and a >= d) {
        return 0;
    }
    if (b >= c and b >= d) {
        return 1;
    }
    if (c >= d) {
        return 2;
    }
    return 3;
}

const Pixel = struct { a: i32 = 0, r: i32 = 0, g: i32 = 0, b: i32 = 0 };

fn pixel(a: i32, r: i32, g: i32, b: i32) Pixel {
    return .{ .a = a, .r = r, .g = g, .b = b };
}

fn clamp_byte(value: i32) i32 {
    return @max(0, @min(255, value));
}

fn clamp_pixel(p: Pixel) Pixel {
    return pixel(clamp_byte(p.a), clamp_byte(p.r), clamp_byte(p.g), clamp_byte(p.b));
}

fn transfer_signed(a: *i32, b: *i32) void {
    b.* = b.* >> 1;
    b.* = b.* | (a.* & 0x80);
    a.* = a.* >> 1;
    a.* = a.* & 0x3F;
    if ((a.* & 0x20) != 0) {
        a.* = a.* - 0x40;
    }
}

fn blue_contract(a: i32, r: i32, g: i32, b: i32) Pixel {
    return pixel(a, (r + b) >> 1, (g + b) >> 1, b);
}

fn is_hdr(mode: u32) bool {
    return mode == 2 or mode == 3 or mode == 7 or mode == 11 or mode == 14 or mode == 15;
}

fn endpoints(low: *Pixel, high: *Pixel, v: []const u32, mode: u32) bool {
    switch (mode) {
        0 => {
            low.* = pixel(255, @intCast(v[0]), @intCast(v[0]), @intCast(v[0]));
            high.* = pixel(255, @intCast(v[1]), @intCast(v[1]), @intCast(v[1]));
        },
        1 => {
            const l0: u32 = (v[0] >> 2) | (v[1] & 0xC0);
            const l1: u32 = @min(l0 + (v[1] & 0x3F), 255);
            low.* = pixel(255, @intCast(l0), @intCast(l0), @intCast(l0));
            high.* = pixel(255, @intCast(l1), @intCast(l1), @intCast(l1));
        },
        4 => {
            low.* = pixel(@intCast(v[2]), @intCast(v[0]), @intCast(v[0]), @intCast(v[0]));
            high.* = pixel(@intCast(v[3]), @intCast(v[1]), @intCast(v[1]), @intCast(v[1]));
        },
        5 => {
            var i: [4]i32 = .{ @intCast(v[0]), @intCast(v[1]), @intCast(v[2]), @intCast(v[3]) };
            transfer_signed(&i[1], &i[0]);
            transfer_signed(&i[3], &i[2]);
            low.* = clamp_pixel(pixel(i[2], i[0], i[0], i[0]));
            high.* = clamp_pixel(pixel(i[2] + i[3], i[0] + i[1], i[0] + i[1], i[0] + i[1]));
        },
        6 => {
            const r: i32 = @intCast(v[0]);
            const g: i32 = @intCast(v[1]);
            const b: i32 = @intCast(v[2]);
            const s: i32 = @intCast(v[3]);
            low.* = pixel(255, (r * s) >> 8, (g * s) >> 8, (b * s) >> 8);
            high.* = pixel(255, r, g, b);
        },
        8 => {
            const i: [6]i32 = .{ @intCast(v[0]), @intCast(v[1]), @intCast(v[2]), @intCast(v[3]), @intCast(v[4]), @intCast(v[5]) };
            if (i[1] + i[3] + i[5] >= i[0] + i[2] + i[4]) {
                low.* = pixel(255, i[0], i[2], i[4]);
                high.* = pixel(255, i[1], i[3], i[5]);
            } else {
                low.* = blue_contract(255, i[1], i[3], i[5]);
                high.* = blue_contract(255, i[0], i[2], i[4]);
            }
        },
        9 => {
            var i: [6]i32 = .{ @intCast(v[0]), @intCast(v[1]), @intCast(v[2]), @intCast(v[3]), @intCast(v[4]), @intCast(v[5]) };
            transfer_signed(&i[1], &i[0]);
            transfer_signed(&i[3], &i[2]);
            transfer_signed(&i[5], &i[4]);
            if (i[1] + i[3] + i[5] >= 0) {
                low.* = pixel(255, i[0], i[2], i[4]);
                high.* = pixel(255, i[0] + i[1], i[2] + i[3], i[4] + i[5]);
            } else {
                low.* = blue_contract(255, i[0] + i[1], i[2] + i[3], i[4] + i[5]);
                high.* = blue_contract(255, i[0], i[2], i[4]);
            }
            low.* = clamp_pixel(low.*);
            high.* = clamp_pixel(high.*);
        },
        10 => {
            const r: i32 = @intCast(v[0]);
            const g: i32 = @intCast(v[1]);
            const b: i32 = @intCast(v[2]);
            const s: i32 = @intCast(v[3]);
            low.* = pixel(@intCast(v[4]), (r * s) >> 8, (g * s) >> 8, (b * s) >> 8);
            high.* = pixel(@intCast(v[5]), r, g, b);
        },
        12 => {
            const i: [8]i32 = .{ @intCast(v[0]), @intCast(v[1]), @intCast(v[2]), @intCast(v[3]), @intCast(v[4]), @intCast(v[5]), @intCast(v[6]), @intCast(v[7]) };
            if (i[1] + i[3] + i[5] >= i[0] + i[2] + i[4]) {
                low.* = pixel(i[6], i[0], i[2], i[4]);
                high.* = pixel(i[7], i[1], i[3], i[5]);
            } else {
                low.* = blue_contract(i[7], i[1], i[3], i[5]);
                high.* = blue_contract(i[6], i[0], i[2], i[4]);
            }
        },
        13 => {
            var i: [8]i32 = .{ @intCast(v[0]), @intCast(v[1]), @intCast(v[2]), @intCast(v[3]), @intCast(v[4]), @intCast(v[5]), @intCast(v[6]), @intCast(v[7]) };
            transfer_signed(&i[1], &i[0]);
            transfer_signed(&i[3], &i[2]);
            transfer_signed(&i[5], &i[4]);
            transfer_signed(&i[7], &i[6]);
            if (i[1] + i[3] + i[5] >= 0) {
                low.* = pixel(i[6], i[0], i[2], i[4]);
                high.* = pixel(i[7] + i[6], i[0] + i[1], i[2] + i[3], i[4] + i[5]);
            } else {
                low.* = blue_contract(i[6] + i[7], i[0] + i[1], i[2] + i[3], i[4] + i[5]);
                high.* = blue_contract(i[6], i[0], i[2], i[4]);
            }
            low.* = clamp_pixel(low.*);
            high.* = clamp_pixel(high.*);
        },
        else => return false,
    }
    return true;
}

fn values_per_mode(mode: u32) u32 {
    return ((mode >> 2) + 1) << 1;
}

fn pack(r: i32, g: i32, b: i32, a: i32) u32 {
    const rr: u32 = @intCast(clamp_byte(r));
    const gg: u32 = @intCast(clamp_byte(g));
    const bb: u32 = @intCast(clamp_byte(b));
    const aa: u32 = @intCast(clamp_byte(a));
    return rr | (gg << 8) | (bb << 16) | (aa << 24);
}

fn fill(out: []u32, count: usize, value: u32) void {
    for (0..count) |i| {
        out[i] = value;
    }
}

pub fn decode_block(data: *const [16]u8, block_width: u32, block_height: u32, out: *[144]u32) void {
    const total = block_width * block_height;
    var reader: Reader = .{ .data = data.* };
    const info = block_info(&reader);
    if (info.failed or info.void_extent_hdr) {
        fill(out, total, 0);
        return;
    }
    if (info.void_extent) {
        for (0..4) |_| {
            _ = reader.bits(13);
        }
        const r = reader.bits(16);
        const g = reader.bits(16);
        const b = reader.bits(16);
        const a = reader.bits(16);
        fill(out, total, (r >> 8) | (g & 0xFF00) | ((b & 0xFF00) << 8) | ((a & 0xFF00) << 16));
        return;
    }
    if (info.width > block_width or info.height > block_height or info.count() > 64) {
        fill(out, total, 0);
        return;
    }
    const partitions = reader.bits(2) + 1;
    if (partitions == 4 and info.dual) {
        fill(out, total, 0);
        return;
    }
    var partition_index: u32 = 0;
    var base_cem: u32 = 0;
    var modes: [4]u32 = .{ 0, 0, 0, 0 };
    if (partitions == 1) {
        modes[0] = reader.bits(4);
    } else {
        partition_index = reader.bits(10);
        base_cem = reader.bits(6);
    }
    const base_mode = base_cem & 3;
    const weight_bits = info.packed_bits();
    if (weight_bits < 24 or weight_bits > 96) {
        fill(out, total, 0);
        return;
    }
    var remaining: i32 = 128 - @as(i32, @intCast(weight_bits)) - @as(i32, @intCast(reader.position));
    var extra_cem_bits: u32 = 0;
    if (base_mode != 0) {
        extra_cem_bits = switch (partitions) {
            2 => 2,
            3 => 5,
            else => 8,
        };
    }
    remaining = remaining - @as(i32, @intCast(extra_cem_bits));
    const plane_bits: u32 = if (info.dual) 2 else 0;
    remaining = remaining - @as(i32, @intCast(plane_bits));
    const color_bits: u32 = if (remaining > 0) @intCast(remaining) else 0;
    var color_data: [16]u8 = @splat(0);
    var written: u32 = 0;
    for (0..32) |_| {
        if (remaining <= 0) {
            break;
        }
        const take: u32 = @intCast(@min(remaining, 8));
        const chunk = reader.bits(take);
        for (0..take) |i| {
            const position = written + @as(u32, @intCast(i));
            if (position < 128 and ((chunk >> @intCast(i)) & 1) != 0) {
                color_data[position >> 3] = color_data[position >> 3] | (@as(u8, 1) << @intCast(position & 7));
            }
        }
        written = written + take;
        remaining = remaining - 8;
    }
    const plane = reader.bits(plane_bits);
    if (base_mode != 0) {
        var cem = ((reader.bits(extra_cem_bits)) << 6) | base_cem;
        cem = cem >> 2;
        var c: [4]u32 = .{ 0, 0, 0, 0 };
        for (0..partitions) |i| {
            c[i] = cem & 1;
            cem = cem >> 1;
        }
        var m: [4]u32 = .{ 0, 0, 0, 0 };
        for (0..partitions) |i| {
            m[i] = cem & 3;
            cem = cem >> 2;
        }
        for (0..partitions) |i| {
            var mode = base_mode;
            if (c[i] == 0) {
                mode = mode -% 1;
            }
            modes[i] = (mode << 2) | m[i];
        }
    } else if (partitions > 1) {
        const cem = base_cem >> 2;
        for (0..partitions) |i| {
            modes[i] = cem;
        }
    }
    var value_count: u32 = 0;
    for (0..partitions) |i| {
        if (modes[i] >= 16 or is_hdr(modes[i])) {
            fill(out, total, 0);
            return;
        }
        value_count = value_count + values_per_mode(modes[i]);
    }
    var range: u32 = 256;
    for (0..256) |_| {
        range = range - 1;
        if (range == 0) {
            break;
        }
        const encoding = make_encoding(range);
        if (bit_length(encoding, value_count) <= color_bits) {
            for (0..256) |_| {
                range = range - 1;
                if (range == 0) {
                    break;
                }
                const next = make_encoding(range);
                if (next.encoding != encoding.encoding or next.num_bits != encoding.num_bits) {
                    break;
                }
            }
            range = range + 1;
            break;
        }
    }
    var color_reader: Reader = .{ .data = color_data };
    var color_sequence: Sequence = .{};
    decode_sequence(&color_sequence, &color_reader, range, value_count);
    var colors: [32]u32 = @splat(0);
    for (0..@min(@as(usize, value_count), color_sequence.count)) |i| {
        colors[i] = unquantize_color(color_sequence.items[i]);
    }
    var low: [4]Pixel = undefined;
    var high: [4]Pixel = undefined;
    var cursor: usize = 0;
    for (0..partitions) |i| {
        const needed = values_per_mode(modes[i]);
        if (!endpoints(&low[i], &high[i], colors[cursor .. cursor + needed], modes[i])) {
            fill(out, total, 0);
            return;
        }
        cursor = cursor + needed;
    }
    var weight_data: [16]u8 = data.*;
    for (0..8) |i| {
        const first = @bitReverse(weight_data[i]);
        const second = @bitReverse(weight_data[15 - i]);
        weight_data[i] = second;
        weight_data[15 - i] = first;
    }
    const clear_start = (weight_bits >> 3) + 1;
    if (clear_start > 0 and clear_start <= 16) {
        weight_data[clear_start - 1] = weight_data[clear_start - 1] & @as(u8, @truncate((@as(u32, 1) << @intCast(weight_bits % 8)) - 1));
        for (clear_start..16) |i| {
            weight_data[i] = 0;
        }
    }
    var weight_reader: Reader = .{ .data = weight_data };
    var weight_sequence: Sequence = .{};
    decode_sequence(&weight_sequence, &weight_reader, info.maximum, info.count());
    var raw: [2][144]u32 = @splat(@splat(0));
    var index: usize = 0;
    var item: usize = 0;
    for (0..weight_sequence.count) |_| {
        if (item >= weight_sequence.count) {
            break;
        }
        raw[0][index] = unquantize_weight(weight_sequence.items[item]);
        item = item + 1;
        if (info.dual) {
            if (item >= weight_sequence.count) {
                break;
            }
            raw[1][index] = unquantize_weight(weight_sequence.items[item]);
            item = item + 1;
        }
        index = index + 1;
        if (index >= info.width * info.height) {
            break;
        }
    }
    var weights: [2][144]u32 = @splat(@splat(0));
    const ds = (1024 + block_width / 2) / (block_width - 1);
    const dt = (1024 + block_height / 2) / (block_height - 1);
    const planes: usize = if (info.dual) 2 else 1;
    for (0..planes) |p| {
        for (0..block_height) |t| {
            for (0..block_width) |s| {
                const cs = ds * @as(u32, @intCast(s));
                const ct = dt * @as(u32, @intCast(t));
                const gs = (cs * (info.width - 1) + 32) >> 6;
                const gt = (ct * (info.height - 1) + 32) >> 6;
                const js = gs >> 4;
                const fs = gs & 0xF;
                const jt = gt >> 4;
                const ft = gt & 0xF;
                const w11 = (fs * ft + 8) >> 4;
                const w10 = ft - w11;
                const w01 = fs - w11;
                const w00 = 16 + w11 - fs - ft;
                const v0 = js + jt * info.width;
                const limit = info.width * info.height;
                const p00: u32 = if (v0 < limit) raw[p][v0] else 0;
                const p01: u32 = if (v0 + 1 < limit) raw[p][v0 + 1] else 0;
                const p10: u32 = if (v0 + info.width < limit) raw[p][v0 + info.width] else 0;
                const p11: u32 = if (v0 + info.width + 1 < limit) raw[p][v0 + info.width + 1] else 0;
                weights[p][t * block_width + s] = (p00 * w00 + p01 * w01 + p10 * w10 + p11 * w11 + 8) >> 4;
            }
        }
    }
    const small = total < 32;
    for (0..block_height) |j| {
        for (0..block_width) |i| {
            const partition = select_partition(@intCast(partition_index), @intCast(i), @intCast(j), @intCast(partitions), small);
            var channel: [4]i32 = undefined;
            for (0..4) |ch| {
                const lo = switch (ch) {
                    0 => low[partition].r,
                    1 => low[partition].g,
                    2 => low[partition].b,
                    else => low[partition].a,
                };
                const hi = switch (ch) {
                    0 => high[partition].r,
                    1 => high[partition].g,
                    2 => high[partition].b,
                    else => high[partition].a,
                };
                var plane_index: usize = 0;
                if (info.dual and ((plane + 1) & 3) == ch) {
                    plane_index = 1;
                }
                const weight: i32 = @intCast(weights[plane_index][j * block_width + i]);
                const lo16: i64 = @as(i64, lo) * 257;
                const hi16: i64 = @as(i64, hi) * 257;
                const mixed = @divTrunc(lo16 * (64 - @as(i64, weight)) + hi16 * @as(i64, weight) + 32, 64);
                channel[ch] = if (mixed >= 65535) 255 else if (mixed <= 0) 0 else @intCast((@as(u64, @intCast(mixed)) * 255 + 32768) >> 16);
            }
            out[j * block_width + i] = pack(channel[0], channel[1], channel[2], channel[3]);
        }
    }
}
