const core_module = @import("a64core.zig");
const fp = @import("a64fp.zig");

const Core = core_module.Core;

fn mask_bits(bits: u32) u64 {
    if (bits >= 64) {
        return 0xFFFFFFFFFFFFFFFF;
    }
    return (@as(u64, 1) << @as(u6, @intCast(bits))) - 1;
}

fn lane(v: u128, esize: u32, i: u32) u64 {
    const shift: u7 = @intCast(i * esize);
    return @truncate((v >> shift) & mask_bits(esize));
}

fn put_lane(v: u128, esize: u32, i: u32, value: u64) u128 {
    const shift: u7 = @intCast(i * esize);
    const m: u128 = @as(u128, mask_bits(esize)) << shift;
    return (v & ~m) | ((@as(u128, value) & mask_bits(esize)) << shift);
}

fn sext(value: u64, bits: u32) i64 {
    if (bits >= 64) {
        return @bitCast(value);
    }
    const shift: u6 = @intCast(64 - bits);
    const signed: i64 = @bitCast(value << shift);
    return signed >> shift;
}

threadlocal var scalar_mode: bool = false;

fn lanes_of(q: bool, esize: u32) u32 {
    if (scalar_mode) {
        return 1;
    }
    return (if (q) @as(u32, 128) else 64) / esize;
}

fn finish(core: *Core, rd: u32, q: bool, value: u128) void {
    core.q[rd] = if (q) value else value & 0xFFFFFFFFFFFFFFFF;
}

fn log2_of(esize: u32) u32 {
    var n: u32 = 0;
    for (0..8) |i| {
        if ((@as(u32, 1) << @as(u5, @intCast(i))) == esize) {
            n = @intCast(i);
        }
    }
    return n;
}

fn is_float_size(size: u32) u32 {
    return if ((size & 1) != 0) 64 else 32;
}

fn f_get(esize: u32, v: u64) f64 {
    if (esize == 32) {
        return @floatCast(fp.from32(@truncate(v)));
    }
    return fp.from64(v);
}

fn f_put(esize: u32, x: f64) u64 {
    if (esize == 32) {
        return fp.bits32(@floatCast(x));
    }
    return fp.bits64(x);
}

fn f_binary(core: *Core, esize: u32, op: u32, a: u64, b: u64) u64 {
    if (esize == 32) {
        const x = fp.from32(@truncate(a));
        const y = fp.from32(@truncate(b));
        const ab: u32 = @truncate(a);
        const bb: u32 = @truncate(b);
        switch (op) {
            0 => return fp.fix32(core, x + y, ab, bb),
            1 => return fp.fix32(core, x - y, ab, bb),
            2 => return fp.fix32(core, x * y, ab, bb),
            3 => return fp.fix32(core, x / y, ab, bb),
            4 => return fp.fmax32(core, x, y, ab, bb, false),
            5 => return fp.fmin32(core, x, y, ab, bb, false),
            6 => return fp.fmax32(core, x, y, ab, bb, true),
            7 => return fp.fmin32(core, x, y, ab, bb, true),
            else => {
                const d = fp.fix32(core, x - y, ab, bb);
                return d & 0x7FFFFFFF;
            },
        }
    }
    const x = fp.from64(a);
    const y = fp.from64(b);
    switch (op) {
        0 => return fp.fix64(core, x + y, a, b),
        1 => return fp.fix64(core, x - y, a, b),
        2 => return fp.fix64(core, x * y, a, b),
        3 => return fp.fix64(core, x / y, a, b),
        4 => return fp.fmax64(core, x, y, a, b, false),
        5 => return fp.fmin64(core, x, y, a, b, false),
        6 => return fp.fmax64(core, x, y, a, b, true),
        7 => return fp.fmin64(core, x, y, a, b, true),
        else => {
            const d = fp.fix64(core, x - y, a, b);
            return d & 0x7FFFFFFFFFFFFFFF;
        },
    }
}

fn f_fma(core: *Core, esize: u32, a: u64, b: u64, c: u64) u64 {
    if (esize == 32) {
        return fp.fused32(core, fp.from32(@truncate(b)), fp.from32(@truncate(c)), fp.from32(@truncate(a)), @truncate(b), @truncate(c), @truncate(a));
    }
    return fp.fused64(core, fp.from64(b), fp.from64(c), fp.from64(a), b, c, a);
}

fn f_compare(esize: u32, kind: u32, a: u64, b: u64) u64 {
    const x = f_get(esize, a);
    const y = f_get(esize, b);
    var r = false;
    switch (kind) {
        0 => r = x == y,
        1 => r = x >= y,
        2 => r = x > y,
        3 => r = @abs(x) >= @abs(y),
        4 => r = @abs(x) > @abs(y),
        else => r = false,
    }
    return if (r) mask_bits(esize) else 0;
}

fn copy_group(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const op = (inst >> 29) & 1;
    const imm5 = (inst >> 16) & 0x1F;
    const imm4 = (inst >> 11) & 0xF;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (imm5 == 0) {
        return false;
    }
    var size: u32 = 0;
    for (0..4) |i| {
        if (((imm5 >> @as(u5, @intCast(i))) & 1) != 0) {
            size = @intCast(i);
            break;
        }
    }
    const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    const index = imm5 >> @as(u5, @intCast(size + 1));
    if (op == 1) {
        const src_index = imm4 >> @as(u5, @intCast(size));
        const value = lane(core.q[rn], esize, src_index);
        core.q[rd] = put_lane(core.q[rd], esize, index, value);
        return true;
    }
    switch (imm4) {
        0 => {
            const value = lane(core.q[rn], esize, index);
            var out: u128 = 0;
            for (0..lanes_of(q, esize)) |i| {
                out = put_lane(out, esize, @intCast(i), value);
            }
            core.q[rd] = out;
        },
        1 => {
            const value = core.reg(rn);
            var out: u128 = 0;
            for (0..lanes_of(q, esize)) |i| {
                out = put_lane(out, esize, @intCast(i), value);
            }
            core.q[rd] = out;
        },
        3 => core.q[rd] = put_lane(core.q[rd], esize, index, core.reg(rn)),
        5 => {
            const value: u64 = @bitCast(sext(lane(core.q[rn], esize, index), esize));
            core.set_reg(rd, if (q) value else value & 0xFFFFFFFF);
        },
        7 => core.set_reg(rd, lane(core.q[rn], esize, index)),
        else => return false,
    }
    return true;
}

pub fn expand_immediate(inst: u32) ?u64 {
    const cmode = (inst >> 12) & 0xF;
    const op = (inst >> 29) & 1;
    const imm8: u64 = (((inst >> 16) & 7) << 5) | ((inst >> 5) & 0x1F);
    switch (cmode >> 1) {
        0 => return imm8 | (imm8 << 32),
        1 => return (imm8 << 8) | (imm8 << 40),
        2 => return (imm8 << 16) | (imm8 << 48),
        3 => return (imm8 << 24) | (imm8 << 56),
        4 => return imm8 | (imm8 << 16) | (imm8 << 32) | (imm8 << 48),
        5 => return (imm8 << 8) | (imm8 << 24) | (imm8 << 40) | (imm8 << 56),
        6 => {
            if ((cmode & 1) == 0) {
                const v = (imm8 << 8) | 0xFF;
                return v | (v << 32);
            }
            const v = (imm8 << 16) | 0xFFFF;
            return v | (v << 32);
        },
        else => {
            if ((cmode & 1) == 0) {
                if (op == 0) {
                    var v: u64 = 0;
                    for (0..8) |i| {
                        v = v | (imm8 << @as(u6, @intCast(i * 8)));
                    }
                    return v;
                }
                var v: u64 = 0;
                for (0..8) |i| {
                    if (((imm8 >> @as(u6, @intCast(i))) & 1) != 0) {
                        v = v | (@as(u64, 0xFF) << @as(u6, @intCast(i * 8)));
                    }
                }
                return v;
            }
            const sign = (imm8 >> 7) & 1;
            const b6 = (imm8 >> 6) & 1;
            const low = imm8 & 0x3F;
            if (op == 0) {
                const rep: u64 = if (b6 != 0) 0x1F else 0;
                const v = (sign << 31) | ((b6 ^ 1) << 30) | (rep << 25) | (low << 19);
                return v | (v << 32);
            }
            const rep: u64 = if (b6 != 0) 0xFF else 0;
            return (sign << 63) | ((b6 ^ 1) << 62) | (rep << 54) | (low << 48);
        },
    }
}

fn modified_immediate(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const op = (inst >> 29) & 1;
    const cmode = (inst >> 12) & 0xF;
    const rd = inst & 0x1F;
    const imm = if (expand_immediate(inst)) |value| value else return false;
    const wide: u128 = @as(u128, imm) | (@as(u128, imm) << 64);
    const current = core.q[rd];
    var result: u128 = 0;
    const logical = (cmode < 12) and ((cmode & 1) == 1);
    if (logical) {
        if (op == 0) {
            result = current | wide;
        } else {
            result = current & ~wide;
        }
    } else if (op == 1 and cmode < 14 and !logical) {
        result = ~wide;
    } else {
        result = wide;
    }
    finish(core, rd, q, result);
    return true;
}

fn int_binary(esize: u32, op: u32, a: u64, b: u64, unsigned: bool) u64 {
    const m = mask_bits(esize);
    const sa = sext(a, esize);
    const sb = sext(b, esize);
    switch (op) {
        0 => return (a +% b) & m,
        1 => return (a -% b) & m,
        2 => return (a *% b) & m,
        3 => {
            if (unsigned) {
                return if (a > b) a else b;
            }
            return @bitCast(if (sa > sb) sa else sb);
        },
        4 => {
            if (unsigned) {
                return if (a < b) a else b;
            }
            return @bitCast(if (sa < sb) sa else sb);
        },
        5 => {
            if (unsigned) {
                return if (a > b) a - b else b - a;
            }
            const d = if (sa > sb) sa -% sb else sb -% sa;
            return @as(u64, @bitCast(d)) & m;
        },
        else => return 0,
    }
}

fn saturate(value: i128, esize: u32, unsigned: bool) u64 {
    const bits: u7 = @intCast(esize);
    if (unsigned) {
        const max: i128 = (@as(i128, 1) << bits) - 1;
        if (value < 0) {
            return 0;
        }
        if (value > max) {
            return @intCast(max);
        }
        return @intCast(value);
    }
    const max: i128 = (@as(i128, 1) << (bits - 1)) - 1;
    const min: i128 = -(@as(i128, 1) << (bits - 1));
    var v = value;
    if (v > max) {
        v = max;
    }
    if (v < min) {
        v = min;
    }
    const raw: u64 = @truncate(@as(u128, @bitCast(v)));
    return raw & mask_bits(esize);
}

fn shift_lane(esize: u32, a: u64, count_byte: u64, unsigned: bool, rounding: bool) u64 {
    const m = mask_bits(esize);
    const amount: i64 = @as(i8, @bitCast(@as(u8, @truncate(count_byte))));
    if (amount >= 0) {
        if (amount >= esize) {
            return 0;
        }
        return (a << @as(u6, @intCast(amount))) & m;
    }
    const right: u32 = @intCast(-amount);
    var value: i128 = if (unsigned) @as(i128, a) else @as(i128, sext(a, esize));
    if (rounding) {
        value = value + (@as(i128, 1) << @as(u7, @intCast(right - 1)));
    }
    const shifted: i128 = value >> @as(u7, @intCast(if (right > 120) 120 else right));
    return @as(u64, @truncate(@as(u128, @bitCast(shifted)))) & m;
}

fn three_same(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const rm = (inst >> 16) & 0x1F;
    const opcode = (inst >> 11) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const a = core.q[rn];
    const b = core.q[rm];
    if (opcode == 3) {
        var result: u128 = 0;
        if (!u) {
            switch (size) {
                0 => result = a & b,
                1 => result = a & ~b,
                2 => result = a | b,
                else => result = a | ~b,
            }
        } else {
            const d = core.q[rd];
            switch (size) {
                0 => result = a ^ b,
                1 => result = (d & a) | (~d & b),
                2 => result = (b & a) | (~b & d),
                else => result = (~b & a) | (b & d),
            }
        }
        finish(core, rd, q, result);
        return true;
    }
    if (opcode >= 0x18) {
        const esize = is_float_size(size);
        if (esize == 64 and !q) {
            return false;
        }
        const high = (size >> 1) != 0;
        var out: u128 = 0;
        const count = lanes_of(q, esize);
        if (opcode == 0x1A and u and !high) {
            return pairwise_float(core, inst, q, esize, rn, rm, rd, 0);
        }
        if (opcode == 0x18 and u) {
            return pairwise_float(core, inst, q, esize, rn, rm, rd, if (high) 7 else 6);
        }
        if (opcode == 0x1E and u) {
            return pairwise_float(core, inst, q, esize, rn, rm, rd, if (high) 5 else 4);
        }
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const x = lane(a, esize, idx);
            const y = lane(b, esize, idx);
            var r: u64 = 0;
            switch (opcode) {
                0x18 => r = f_binary(core, esize, if (high) 7 else 6, x, y),
                0x19 => {
                    const acc = lane(core.q[rd], esize, idx);
                    if (high) {
                        const negated = if (esize == 32) x ^ 0x80000000 else x ^ 0x8000000000000000;
                        r = f_fma(core, esize, acc, negated, y);
                    } else {
                        r = f_fma(core, esize, acc, x, y);
                    }
                },
                0x1A => {
                    if (u) {
                        r = f_binary(core, esize, 8, x, y);
                    } else {
                        r = f_binary(core, esize, if (high) 1 else 0, x, y);
                    }
                },
                0x1B => r = f_binary(core, esize, 2, x, y),
                0x1C => r = f_compare(esize, if (u) (if (high) 2 else 1) else 0, x, y),
                0x1D => r = f_compare(esize, if (high) 4 else 3, x, y),
                0x1E => r = f_binary(core, esize, if (high) 5 else 4, x, y),
                else => {
                    if (u) {
                        r = f_binary(core, esize, 3, x, y);
                    } else if (high) {
                        r = f_put(esize, 1.5 - 0.5 * f_get(esize, x) * f_get(esize, y));
                    } else {
                        r = f_put(esize, 2.0 - f_get(esize, x) * f_get(esize, y));
                    }
                },
            }
            out = put_lane(out, esize, idx, r);
        }
        finish(core, rd, q, out);
        return true;
    }
    const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    if (esize == 64 and !q and opcode != 0x10 and opcode != 0x11 and opcode != 0x06 and opcode != 0x07 and opcode != 0x08 and opcode != 0x0a) {
        return false;
    }
    const count = lanes_of(q, esize);
    var out: u128 = 0;
    if (opcode == 0x17 and !u) {
        const total = lanes_of(q, esize);
        var combined: u128 = 0;
        for (0..total) |i| {
            const idx: u32 = @intCast(i);
            const half = total / 2;
            var x: u64 = 0;
            var y: u64 = 0;
            if (idx < half) {
                x = lane(a, esize, idx * 2);
                y = lane(a, esize, idx * 2 + 1);
            } else {
                x = lane(b, esize, (idx - half) * 2);
                y = lane(b, esize, (idx - half) * 2 + 1);
            }
            combined = put_lane(combined, esize, idx, (x +% y) & mask_bits(esize));
        }
        finish(core, rd, q, combined);
        return true;
    }
    if (opcode == 0x14 or opcode == 0x15) {
        const total = lanes_of(q, esize);
        var combined: u128 = 0;
        for (0..total) |i| {
            const idx: u32 = @intCast(i);
            const half = total / 2;
            var x: u64 = 0;
            var y: u64 = 0;
            if (idx < half) {
                x = lane(a, esize, idx * 2);
                y = lane(a, esize, idx * 2 + 1);
            } else {
                x = lane(b, esize, (idx - half) * 2);
                y = lane(b, esize, (idx - half) * 2 + 1);
            }
            combined = put_lane(combined, esize, idx, int_binary(esize, if (opcode == 0x14) 3 else 4, x, y, u));
        }
        finish(core, rd, q, combined);
        return true;
    }
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        const x = lane(a, esize, idx);
        const y = lane(b, esize, idx);
        const sx = sext(x, esize);
        const sy = sext(y, esize);
        const m = mask_bits(esize);
        var r: u64 = 0;
        switch (opcode) {
            0x00 => {
                const sum: i128 = if (u) @as(i128, x) + @as(i128, y) else @as(i128, sx) + @as(i128, sy);
                r = @as(u64, @truncate(@as(u128, @bitCast(sum >> 1)))) & m;
            },
            0x01 => {
                const sum: i128 = if (u) @as(i128, x) + @as(i128, y) else @as(i128, sx) + @as(i128, sy);
                r = saturate(sum, esize, u);
            },
            0x02 => {
                const sum: i128 = (if (u) @as(i128, x) + @as(i128, y) else @as(i128, sx) + @as(i128, sy)) + 1;
                r = @as(u64, @truncate(@as(u128, @bitCast(sum >> 1)))) & m;
            },
            0x04 => {
                const diff: i128 = if (u) @as(i128, x) - @as(i128, y) else @as(i128, sx) - @as(i128, sy);
                r = @as(u64, @truncate(@as(u128, @bitCast(diff >> 1)))) & m;
            },
            0x05 => {
                const diff: i128 = if (u) @as(i128, x) - @as(i128, y) else @as(i128, sx) - @as(i128, sy);
                r = saturate(diff, esize, u);
            },
            0x06 => r = if (u) (if (x > y) m else 0) else (if (sx > sy) m else 0),
            0x07 => r = if (u) (if (x >= y) m else 0) else (if (sx >= sy) m else 0),
            0x08 => r = shift_lane(esize, x, y, u, false),
            0x0A => r = shift_lane(esize, x, y, u, true),
            0x0C => r = int_binary(esize, 3, x, y, u),
            0x0D => r = int_binary(esize, 4, x, y, u),
            0x0E => r = int_binary(esize, 5, x, y, u),
            0x0F => r = (lane(core.q[rd], esize, idx) +% int_binary(esize, 5, x, y, u)) & m,
            0x10 => r = int_binary(esize, if (u) 1 else 0, x, y, u),
            0x11 => r = if (u) (if (x == y) m else 0) else (if ((x & y) != 0) m else 0),
            0x12 => {
                const acc = lane(core.q[rd], esize, idx);
                r = if (u) (acc -% (x *% y)) & m else (acc +% (x *% y)) & m;
            },
            0x13 => r = (x *% y) & m,
            0x16 => {
                const prod: i128 = @as(i128, sx) * @as(i128, sy) * 2;
                const shift: u7 = @intCast(esize);
                const rounded: i128 = if (u) prod + (@as(i128, 1) << (shift - 1)) else prod;
                r = saturate(rounded >> shift, esize, false);
            },
            else => return false,
        }
        out = put_lane(out, esize, idx, r);
    }
    finish(core, rd, q, out);
    return true;
}

fn pairwise_float(core: *Core, inst: u32, q: bool, esize: u32, rn: u32, rm: u32, rd: u32, op: u32) bool {
    _ = inst;
    const a = core.q[rn];
    const b = core.q[rm];
    const total = lanes_of(q, esize);
    const half = total / 2;
    var out: u128 = 0;
    for (0..total) |i| {
        const idx: u32 = @intCast(i);
        var x: u64 = 0;
        var y: u64 = 0;
        if (idx < half) {
            x = lane(a, esize, idx * 2);
            y = lane(a, esize, idx * 2 + 1);
        } else {
            x = lane(b, esize, (idx - half) * 2);
            y = lane(b, esize, (idx - half) * 2 + 1);
        }
        out = put_lane(out, esize, idx, f_binary(core, esize, op, x, y));
    }
    finish(core, rd, q, out);
    return true;
}

fn permute(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const size = (inst >> 22) & 3;
    const rm = (inst >> 16) & 0x1F;
    const opcode = (inst >> 12) & 7;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    if (esize == 64 and !q) {
        return false;
    }
    const count = lanes_of(q, esize);
    const a = core.q[rn];
    const b = core.q[rm];
    var out: u128 = 0;
    const part = opcode >> 2;
    const kind = opcode & 3;
    const half = count / 2;
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        var value: u64 = 0;
        switch (kind) {
            1 => {
                if (idx < half) {
                    value = lane(a, esize, idx * 2 + part);
                } else {
                    value = lane(b, esize, (idx - half) * 2 + part);
                }
            },
            2 => {
                const base = (idx & ~@as(u32, 1)) + part;
                value = if ((idx & 1) == 0) lane(a, esize, base) else lane(b, esize, base);
            },
            3 => {
                const base = (idx >> 1) + part * half;
                value = if ((idx & 1) == 0) lane(a, esize, base) else lane(b, esize, base);
            },
            else => return false,
        }
        out = put_lane(out, esize, idx, value);
    }
    finish(core, rd, q, out);
    return true;
}

fn extract(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const rm = (inst >> 16) & 0x1F;
    const position = (inst >> 11) & 0xF;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (!q and position >= 8) {
        return false;
    }
    const bytes: u32 = if (q) 16 else 8;
    var combined: [32]u8 = undefined;
    for (0..16) |i| {
        combined[i] = @truncate(core.q[rn] >> @as(u7, @intCast(i * 8)));
        combined[16 + i] = @truncate(core.q[rm] >> @as(u7, @intCast(i * 8)));
    }
    if (!q) {
        for (0..8) |i| {
            combined[8 + i] = combined[16 + i];
        }
    }
    var out: u128 = 0;
    for (0..bytes) |i| {
        out = out | (@as(u128, combined[position + i]) << @as(u7, @intCast(i * 8)));
    }
    finish(core, rd, q, out);
    return true;
}

fn table_lookup(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const rm = (inst >> 16) & 0x1F;
    const len = ((inst >> 13) & 3) + 1;
    const extension = ((inst >> 12) & 1) != 0;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const bytes: u32 = if (q) 16 else 8;
    var out: u128 = 0;
    for (0..bytes) |i| {
        const index: u32 = @intCast(lane(core.q[rm], 8, @intCast(i)));
        var value: u64 = 0;
        if (index < len * 16) {
            const reg = (rn + index / 16) & 31;
            value = lane(core.q[reg], 8, index % 16);
        } else if (extension) {
            value = lane(core.q[rd], 8, @intCast(i));
        }
        out = put_lane(out, 8, @intCast(i), value);
    }
    finish(core, rd, q, out);
    return true;
}

fn widen_source(core: *Core, reg: u32, q: bool, esize: u32, i: u32) u64 {
    const offset: u32 = if (q) 64 / esize else 0;
    return lane(core.q[reg], esize, i + offset);
}

fn three_different(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const rm = (inst >> 16) & 0x1F;
    const opcode = (inst >> 12) & 0xF;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (size == 3) {
        return false;
    }
    const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    const wide = esize * 2;
    const count = 64 / esize;
    if (opcode == 4 or opcode == 6) {
        var out: u128 = if (q) core.q[rd] & 0xFFFFFFFFFFFFFFFF else 0;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const x = lane(core.q[rn], wide, idx);
            const y = lane(core.q[rm], wide, idx);
            var sum: u64 = if (opcode == 4) x +% y else x -% y;
            if (u) {
                sum = sum +% (@as(u64, 1) << @as(u6, @intCast(esize - 1)));
            }
            const value = (sum >> @as(u6, @intCast(esize))) & mask_bits(esize);
            const target: u32 = if (q) idx + count else idx;
            out = put_lane(out, esize, target, value);
        }
        core.q[rd] = out;
        return true;
    }
    var out: u128 = 0;
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        const x = if (opcode == 1 or opcode == 3) lane(core.q[rn], wide, idx) else widen_source(core, rn, q, esize, idx);
        const y = widen_source(core, rm, q, esize, idx);
        const sx: i64 = if (opcode == 1 or opcode == 3) sext(x, wide) else sext(x, esize);
        const sy = sext(y, esize);
        const ux: u64 = if (opcode == 1 or opcode == 3) x else x & mask_bits(esize);
        const uy = y & mask_bits(esize);
        const acc = lane(core.q[rd], wide, idx);
        var r: u64 = 0;
        switch (opcode) {
            0, 1 => r = if (u) ux +% uy else @bitCast(sx +% sy),
            2, 3 => r = if (u) ux -% uy else @bitCast(sx -% sy),
            5 => {
                const d: u64 = if (u) (if (ux > uy) ux - uy else uy - ux) else @bitCast(if (sx > sy) sx - sy else sy - sx);
                r = acc +% d;
            },
            7 => r = if (u) (if (ux > uy) ux - uy else uy - ux) else @bitCast(if (sx > sy) sx - sy else sy - sx),
            8 => r = acc +% (if (u) ux *% uy else @as(u64, @bitCast(sx *% sy))),
            10 => r = acc -% (if (u) ux *% uy else @as(u64, @bitCast(sx *% sy))),
            12 => r = if (u) ux *% uy else @bitCast(sx *% sy),
            else => return false,
        }
        out = put_lane(out, wide, idx, r & mask_bits(wide));
    }
    core.q[rd] = out;
    return true;
}

fn float_unary(core: *Core, esize: u32, op: u32, x: u64) u64 {
    const f = f_get(esize, x);
    switch (op) {
        0 => return if (esize == 32) x & 0x7FFFFFFF else x & 0x7FFFFFFFFFFFFFFF,
        1 => return if (esize == 32) x ^ 0x80000000 else x ^ 0x8000000000000000,
        2 => {
            if (esize == 32) {
                const r = @sqrt(fp.from32(@truncate(x)));
                return fp.fix32(core, r, @truncate(x), @truncate(x));
            }
            return fp.fix64(core, @sqrt(f), x, x);
        },
        else => return x,
    }
}

fn two_reg_misc(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const a = core.q[rn];
    const high = (size >> 1) != 0;
    if (opcode >= 0x0C and opcode != 0x12 and opcode != 0x13 and opcode != 0x14 and !(opcode == 0x0B or opcode == 0x0A)) {
        return float_misc(core, inst, q, u, size, opcode, rn, rd);
    }
    var esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    if (opcode == 0x12 or opcode == 0x13 or opcode == 0x14) {
        if (size == 3) {
            return false;
        }
        const count = 64 / esize;
        const wide = esize * 2;
        if (opcode == 0x13) {
            if (!u) {
                return false;
            }
            var out: u128 = 0;
            for (0..count) |i| {
                const idx: u32 = @intCast(i);
                const v = widen_source(core, rn, q, esize, idx) & mask_bits(esize);
                out = put_lane(out, wide, idx, (v << @as(u6, @intCast(esize))) & mask_bits(wide));
            }
            core.q[rd] = out;
            return true;
        }
        var out: u128 = if (q) core.q[rd] & 0xFFFFFFFFFFFFFFFF else 0;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const v = lane(a, wide, idx);
            var r: u64 = 0;
            if (opcode == 0x12 and !u) {
                r = v & mask_bits(esize);
            } else if (opcode == 0x12) {
                r = saturate(sext(v, wide), esize, true);
            } else if (u) {
                r = saturate(@as(i128, v), esize, true);
            } else {
                r = saturate(@as(i128, sext(v, wide)), esize, false);
            }
            out = put_lane(out, esize, if (q) idx + count else idx, r);
        }
        core.q[rd] = out;
        return true;
    }
    if (esize == 64 and !q) {
        if (opcode != 0x0B and opcode != 0x0A and opcode != 0x08 and opcode != 0x09 and opcode != 0x0A) {
            return false;
        }
    }
    const count = lanes_of(q, esize);
    var out: u128 = 0;
    const m = mask_bits(esize);
    if (opcode == 0) {
        const group: u32 = if (u) 32 else 64;
        const per = group / esize;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const base = (idx / per) * per;
            out = put_lane(out, esize, idx, lane(a, esize, base + per - 1 - (idx - base)));
        }
        finish(core, rd, q, out);
        return true;
    }
    if (opcode == 1) {
        const per = 16 / esize;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const base = (idx / per) * per;
            out = put_lane(out, esize, idx, lane(a, esize, base + per - 1 - (idx - base)));
        }
        finish(core, rd, q, out);
        return true;
    }
    if (opcode == 2 or opcode == 6) {
        const wide = esize * 2;
        const pairs = lanes_of(q, wide);
        for (0..pairs) |i| {
            const idx: u32 = @intCast(i);
            const x = lane(a, esize, idx * 2);
            const y = lane(a, esize, idx * 2 + 1);
            var r: u64 = if (u) x +% y else @bitCast(sext(x, esize) +% sext(y, esize));
            if (opcode == 6) {
                r = r +% lane(core.q[rd], wide, idx);
            }
            out = put_lane(out, wide, idx, r & mask_bits(wide));
        }
        finish(core, rd, q, out);
        return true;
    }
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        const x = lane(a, esize, idx);
        const sx = sext(x, esize);
        var r: u64 = 0;
        switch (opcode) {
            4 => {
                if (u) {
                    var n: u64 = 0;
                    for (0..esize) |b| {
                        if (((x >> @as(u6, @intCast(esize - 1 - b))) & 1) != 0) {
                            break;
                        }
                        n = n + 1;
                    }
                    r = n;
                } else {
                    var n: u64 = 0;
                    const sign = (x >> @as(u6, @intCast(esize - 1))) & 1;
                    for (1..esize) |b| {
                        if (((x >> @as(u6, @intCast(esize - 1 - b))) & 1) != sign) {
                            break;
                        }
                        n = n + 1;
                    }
                    r = n;
                }
            },
            5 => {
                if (!u) {
                    r = @popCount(x);
                } else if (size == 0) {
                    r = ~x & m;
                } else {
                    var v: u64 = 0;
                    for (0..8) |b| {
                        if (((x >> @as(u6, @intCast(b))) & 1) != 0) {
                            v = v | (@as(u64, 1) << @as(u6, @intCast(7 - b)));
                        }
                    }
                    r = v;
                }
            },
            8 => r = if (u) (if (sx >= 0) m else 0) else (if (sx > 0) m else 0),
            9 => r = if (u) (if (sx <= 0) m else 0) else (if (sx == 0) m else 0),
            10 => r = if (sx < 0) m else 0,
            11 => r = if (u) @as(u64, @bitCast(-%sx)) & m else @as(u64, @bitCast(if (sx < 0) -%sx else sx)) & m,
            7 => {
                if (u) {
                    r = saturate(-@as(i128, sx), esize, false);
                } else {
                    r = saturate(if (sx < 0) -@as(i128, sx) else @as(i128, sx), esize, false);
                }
            },
            else => return false,
        }
        out = put_lane(out, esize, idx, r);
    }
    esize = esize;
    _ = high;
    finish(core, rd, q, out);
    return true;
}

fn float_misc(core: *Core, inst: u32, q: bool, u: bool, size: u32, opcode: u32, rn: u32, rd: u32) bool {
    _ = inst;
    const high = (size >> 1) != 0;
    const esize = is_float_size(size);
    if (esize == 64 and !q and !scalar_mode and opcode != 0x16 and opcode != 0x17) {
        return false;
    }
    const a = core.q[rn];
    if (opcode == 0x16 or opcode == 0x17) {
        if (opcode == 0x17) {
            const src: u32 = if (esize == 64) 32 else 16;
            const cnt = 64 / src;
            var out: u128 = 0;
            for (0..cnt) |i| {
                const idx: u32 = @intCast(i);
                const offset: u32 = if (q) cnt else 0;
                const v = lane(a, src, idx + offset);
                if (esize == 64) {
                    out = put_lane(out, 64, idx, fp.bits64(@floatCast(fp.from32(@truncate(v)))));
                } else {
                    const half: f16 = @bitCast(@as(u16, @truncate(v)));
                    out = put_lane(out, 32, idx, fp.bits32(@floatCast(half)));
                }
            }
            core.q[rd] = out;
            return true;
        }
        const dst: u32 = if (esize == 64) 32 else 16;
        const cnt = 64 / dst;
        var out: u128 = if (q) core.q[rd] & 0xFFFFFFFFFFFFFFFF else 0;
        for (0..cnt) |i| {
            const idx: u32 = @intCast(i);
            const v = lane(a, dst * 2, idx);
            var r: u64 = 0;
            if (esize == 64) {
                r = fp.bits32(@floatCast(fp.from64(v)));
            } else {
                const f: f16 = @floatCast(fp.from32(@truncate(v)));
                r = @as(u16, @bitCast(f));
            }
            out = put_lane(out, dst, if (q) idx + cnt else idx, r);
        }
        core.q[rd] = out;
        return true;
    }
    const count = lanes_of(q, esize);
    var out: u128 = 0;
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        const x = lane(a, esize, idx);
        const f = f_get(esize, x);
        var r: u64 = 0;
        switch (opcode) {
            0x0C => r = if (u) (if (f >= 0) mask_bits(esize) else 0) else (if (f > 0) mask_bits(esize) else 0),
            0x0D => r = if (u) (if (f <= 0) mask_bits(esize) else 0) else (if (f == 0) mask_bits(esize) else 0),
            0x0E => r = if (f < 0) mask_bits(esize) else 0,
            0x0F => r = float_unary(core, esize, if (u) 1 else 0, x),
            0x18, 0x19 => {
                var mode: u32 = 0;
                if (opcode == 0x18) {
                    mode = if (u) 4 else (if (high) 1 else 0);
                } else {
                    mode = if (u) 0 else (if (high) 3 else 2);
                    if (u and high) {
                        mode = 0;
                    }
                }
                if (x != x or f != f) {
                    r = x;
                } else if (@abs(f) >= 4503599627370496.0 or f == 0) {
                    r = x;
                } else {
                    var rounded = fp.round_mode(f, mode);
                    if (rounded == 0 and f < 0) {
                        rounded = -0.0;
                    }
                    r = f_put(esize, rounded);
                }
            },
            0x1A, 0x1B, 0x1C => {
                var mode: u32 = 0;
                if (opcode == 0x1A) {
                    mode = if (high) 1 else 0;
                } else if (opcode == 0x1B) {
                    mode = if (high) 3 else 2;
                } else {
                    mode = 4;
                }
                if (u) {
                    r = fp.to_unsigned(f, esize, mode) & mask_bits(esize);
                } else {
                    r = @as(u64, @bitCast(fp.to_signed(f, esize, mode))) & mask_bits(esize);
                }
            },
            0x1D => {
                if (!high) {
                    if (u) {
                        r = f_put(esize, if (esize == 32) @floatFromInt(@as(u32, @truncate(x))) else @floatFromInt(x));
                    } else {
                        r = f_put(esize, if (esize == 32) @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(x))))) else @floatFromInt(@as(i64, @bitCast(x))));
                    }
                } else if (u) {
                    r = f_put(esize, 1.0 / @sqrt(f));
                } else {
                    r = f_put(esize, 1.0 / f);
                }
            },
            0x1F => r = float_unary(core, esize, 2, x),
            else => return false,
        }
        out = put_lane(out, esize, idx, r);
    }
    finish(core, rd, q, out);
    return true;
}

fn across_lanes(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const a = core.q[rn];
    if (opcode == 0x0C or opcode == 0x0F) {
        if (!q or !u) {
            return false;
        }
        const high = (size >> 1) != 0;
        var best = lane(a, 32, 0);
        for (1..4) |i| {
            const v = lane(a, 32, @intCast(i));
            const bb: u32 = @truncate(best);
            const vb: u32 = @truncate(v);
            best = if (high) fp.fmin32(core, fp.from32(bb), fp.from32(vb), bb, vb, opcode == 0x0C) else fp.fmax32(core, fp.from32(bb), fp.from32(vb), bb, vb, opcode == 0x0C);
        }
        core.q[rd] = best;
        return true;
    }
    const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    const count = lanes_of(q, esize);
    if (esize == 64 or (esize == 32 and !q)) {
        return false;
    }
    var acc: i128 = if (u) @as(i128, lane(a, esize, 0)) else @as(i128, sext(lane(a, esize, 0), esize));
    var result: u64 = 0;
    for (1..count) |i| {
        const v = lane(a, esize, @intCast(i));
        const value: i128 = if (u) @as(i128, v) else @as(i128, sext(v, esize));
        switch (opcode) {
            0x03, 0x1B => acc = acc + value,
            0x0A => acc = if (value > acc) value else acc,
            0x1A => acc = if (value < acc) value else acc,
            else => return false,
        }
    }
    var out_bits = esize;
    if (opcode == 0x03) {
        out_bits = esize * 2;
    }
    result = @as(u64, @truncate(@as(u128, @bitCast(acc)))) & mask_bits(out_bits);
    core.q[rd] = result;
    return true;
}

fn shift_immediate(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const immh = (inst >> 19) & 0xF;
    const immb = (inst >> 16) & 7;
    const opcode = (inst >> 11) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (immh == 0) {
        return false;
    }
    var size: u32 = 0;
    for (0..4) |i| {
        if (((immh >> @as(u5, @intCast(3 - i))) & 1) != 0) {
            size = @intCast(3 - i);
            break;
        }
    }
    const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
    const total = (immh << 3) | immb;
    const left = total - esize;
    const right = 2 * esize - total;
    const a = core.q[rn];
    if (opcode == 0x1C or opcode == 0x1F) {
        const fesize: u32 = if (immh >= 8) 64 else 32;
        const fbits = 2 * fesize - total;
        var factor: f64 = 1.0;
        for (0..fbits) |_| {
            factor = factor * 2.0;
        }
        const count = lanes_of(q, fesize);
        var out: u128 = 0;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const x = lane(a, fesize, idx);
            var r: u64 = 0;
            if (opcode == 0x1C) {
                var f: f64 = 0;
                if (u) {
                    f = if (fesize == 32) @floatFromInt(@as(u32, @truncate(x))) else @floatFromInt(x);
                } else {
                    f = if (fesize == 32) @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(x))))) else @floatFromInt(@as(i64, @bitCast(x)));
                }
                if (fesize == 32) {
                    const single: f32 = @floatCast(f / factor);
                    r = fp.bits32(single);
                    if (u) {
                        const exact: f32 = @floatFromInt(@as(u32, @truncate(x)));
                        r = fp.bits32(exact / @as(f32, @floatCast(factor)));
                    } else {
                        const exact: f32 = @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(x)))));
                        r = fp.bits32(exact / @as(f32, @floatCast(factor)));
                    }
                } else {
                    r = fp.bits64(f / factor);
                }
            } else {
                const f = f_get(fesize, x) * factor;
                if (u) {
                    r = fp.to_unsigned(f, fesize, 3) & mask_bits(fesize);
                } else {
                    r = @as(u64, @bitCast(fp.to_signed(f, fesize, 3))) & mask_bits(fesize);
                }
            }
            out = put_lane(out, fesize, idx, r);
        }
        finish(core, rd, q, out);
        return true;
    }
    if (opcode == 0x14 or opcode == 0x10 or opcode == 0x11) {
        if (immh >= 8) {
            return false;
        }
        const wide = esize * 2;
        const count = 64 / esize;
        if (opcode == 0x14) {
            var out: u128 = 0;
            for (0..count) |i| {
                const idx: u32 = @intCast(i);
                const v = widen_source(core, rn, q, esize, idx) & mask_bits(esize);
                const value: u64 = if (u) v else @bitCast(sext(v, esize));
                out = put_lane(out, wide, idx, (value << @as(u6, @intCast(left))) & mask_bits(wide));
            }
            core.q[rd] = out;
            return true;
        }
        var out: u128 = if (q) core.q[rd] & 0xFFFFFFFFFFFFFFFF else 0;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const v = lane(a, wide, idx);
            var shifted: u64 = v >> @as(u6, @intCast(right));
            if (opcode == 0x11) {
                shifted = (v +% (@as(u64, 1) << @as(u6, @intCast(right - 1)))) >> @as(u6, @intCast(right));
            }
            out = put_lane(out, esize, if (q) idx + count else idx, shifted & mask_bits(esize));
        }
        core.q[rd] = out;
        return true;
    }
    if (esize == 64 and !q and !scalar_mode) {
        return false;
    }
    const count = lanes_of(q, esize);
    var out: u128 = 0;
    const m = mask_bits(esize);
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        const x = lane(a, esize, idx);
        const sx = sext(x, esize);
        const dst = lane(core.q[rd], esize, idx);
        var r: u64 = 0;
        switch (opcode) {
            0x00 => r = if (u) (if (right >= 64) 0 else x >> @as(u6, @intCast(right))) else @as(u64, @bitCast(sx >> @as(u6, @intCast(if (right > 63) 63 else right)))) & m,
            0x02 => {
                const shifted = if (u) (if (right >= 64) 0 else x >> @as(u6, @intCast(right))) else @as(u64, @bitCast(sx >> @as(u6, @intCast(if (right > 63) 63 else right)))) & m;
                r = (dst +% shifted) & m;
            },
            0x04, 0x06 => {
                const value: i128 = if (u) @as(i128, x) else @as(i128, sx);
                const shifted: i128 = (value + (@as(i128, 1) << @as(u7, @intCast(right - 1)))) >> @as(u7, @intCast(right));
                r = @as(u64, @truncate(@as(u128, @bitCast(shifted)))) & m;
                if (opcode == 0x06) {
                    r = (dst +% r) & m;
                }
            },
            0x08 => {
                const keep: u64 = if (right >= 64) 0 else ~(m >> @as(u6, @intCast(right))) & m;
                const moved: u64 = if (right >= 64) 0 else x >> @as(u6, @intCast(right));
                r = (dst & ~(if (right >= 64) 0 else m >> @as(u6, @intCast(right))) & m) | moved;
                _ = keep;
            },
            0x0A => {
                if (u) {
                    const keep: u64 = (@as(u64, 1) << @as(u6, @intCast(left))) - 1;
                    r = ((x << @as(u6, @intCast(left))) & m) | (dst & keep);
                } else {
                    r = (x << @as(u6, @intCast(left))) & m;
                }
            },
            else => return false,
        }
        out = put_lane(out, esize, idx, r);
    }
    finish(core, rd, q, out);
    return true;
}

fn by_element(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0xF;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const l = (inst >> 21) & 1;
    const m_bit = (inst >> 20) & 1;
    const h = (inst >> 11) & 1;
    var rm = (inst >> 16) & 0xF;
    var index: u32 = 0;
    var esize: u32 = 0;
    const is_float = opcode == 1 or opcode == 5 or opcode == 9;
    if (is_float) {
        esize = if ((size & 1) != 0) 64 else 32;
        rm = rm | (m_bit << 4);
        index = if (esize == 64) h else (h << 1) | l;
    } else if (size == 1) {
        esize = 16;
        index = (h << 2) | (l << 1) | m_bit;
    } else if (size == 2) {
        esize = 32;
        rm = rm | (m_bit << 4);
        index = (h << 1) | l;
    } else {
        return false;
    }
    const scalar_elem = lane(core.q[rm], esize, index);
    if (opcode == 0xA or opcode == 2 or opcode == 6) {
        const wide = esize * 2;
        const count = 64 / esize;
        var out: u128 = 0;
        for (0..count) |i| {
            const idx: u32 = @intCast(i);
            const x = widen_source(core, rn, q, esize, idx) & mask_bits(esize);
            var prod: u64 = 0;
            if (u) {
                prod = x *% (scalar_elem & mask_bits(esize));
            } else {
                prod = @bitCast(sext(x, esize) *% sext(scalar_elem, esize));
            }
            const acc = lane(core.q[rd], wide, idx);
            var r: u64 = prod;
            if (opcode == 2) {
                r = acc +% prod;
            } else if (opcode == 6) {
                r = acc -% prod;
            }
            out = put_lane(out, wide, idx, r & mask_bits(wide));
        }
        core.q[rd] = out;
        return true;
    }
    if (esize == 64 and !q and !scalar_mode) {
        return false;
    }
    const count = lanes_of(q, esize);
    var out: u128 = 0;
    for (0..count) |i| {
        const idx: u32 = @intCast(i);
        const x = lane(core.q[rn], esize, idx);
        const acc = lane(core.q[rd], esize, idx);
        var r: u64 = 0;
        switch (opcode) {
            0 => r = (acc +% (x *% scalar_elem)) & mask_bits(esize),
            4 => r = (acc -% (x *% scalar_elem)) & mask_bits(esize),
            8 => r = (x *% scalar_elem) & mask_bits(esize),
            1 => r = f_fma(core, esize, acc, x, scalar_elem),
            5 => r = f_fma(core, esize, acc, if (esize == 32) x ^ 0x80000000 else x ^ 0x8000000000000000, scalar_elem),
            9 => r = f_binary(core, esize, 2, x, scalar_elem),
            else => return false,
        }
        out = put_lane(out, esize, idx, r);
    }
    finish(core, rd, q, out);
    return true;
}

fn scalar_group(core: *Core, inst: u32) bool {
    scalar_mode = true;
    defer scalar_mode = false;
    const top = (inst >> 24) & 0x1F;
    if (top == 0x1F) {
        return by_element(core, inst);
    }
    if (((inst >> 21) & 0xFF) == 0xF0 and ((inst >> 15) & 1) == 0 and ((inst >> 10) & 1) == 1 and ((inst >> 11) & 0xF) == 0) {
        return copy_group(core, inst);
    }
    if (((inst >> 21) & 1) == 1 and ((inst >> 10) & 1) == 1) {
        return three_same(core, inst);
    }
    if (((inst >> 17) & 0x1F) == 0x10 and ((inst >> 10) & 3) == 2) {
        return two_reg_misc(core, inst);
    }
    if (((inst >> 17) & 0x1F) == 0x18 and ((inst >> 10) & 3) == 2) {
        return scalar_pairwise(core, inst);
    }
    if (((inst >> 23) & 1) == 1 or ((inst >> 22) & 1) == 1 or ((inst >> 21) & 1) == 1 or ((inst >> 20) & 1) == 1 or ((inst >> 19) & 1) == 1) {
        if (((inst >> 10) & 1) == 1 and ((inst >> 19) & 0xF) != 0) {
            return shift_immediate(core, inst);
        }
    }
    return false;
}

fn scalar_pairwise(core: *Core, inst: u32) bool {
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const a = core.q[rn];
    if (opcode == 0x1B and !u) {
        core.q[rd] = (lane(a, 64, 0) +% lane(a, 64, 1));
        return true;
    }
    if (u and (opcode == 0x0D or opcode == 0x0C or opcode == 0x0F)) {
        const esize: u32 = if ((size & 1) != 0) 64 else 32;
        const high = (size >> 1) != 0;
        var op: u32 = 0;
        switch (opcode) {
            0x0D => op = 0,
            0x0C => op = if (high) 7 else 6,
            else => op = if (high) 5 else 4,
        }
        core.q[rd] = f_binary(core, esize, op, lane(a, esize, 0), lane(a, esize, 1));
        return true;
    }
    return false;
}

fn structure_registers(opcode: u32) u32 {
    return switch (opcode) {
        0 => 4,
        2 => 4,
        4 => 3,
        6 => 3,
        7 => 1,
        8 => 2,
        10 => 2,
        else => 0,
    };
}

pub fn load_store_structure(core: *Core, inst: u32) bool {
    const q = ((inst >> 30) & 1) != 0;
    const post = ((inst >> 23) & 1) != 0;
    const load = ((inst >> 22) & 1) != 0;
    const rm = (inst >> 16) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    const multiple = ((inst >> 24) & 1) == 0;
    const base = core.reg_sp(rn);
    var address = base;
    var total: u64 = 0;
    if (multiple) {
        const opcode = (inst >> 12) & 0xF;
        const size = (inst >> 10) & 3;
        const regs = structure_registers(opcode);
        if (regs == 0) {
            return false;
        }
        const esize: u32 = @as(u32, 8) << @as(u5, @intCast(size));
        const interleave = opcode == 0 or opcode == 4 or opcode == 8;
        const selem: u32 = if (interleave) (if (opcode == 0) 4 else if (opcode == 4) 3 else 2) else 1;
        const bytes: u32 = if (q) 16 else 8;
        const count = bytes * 8 / esize;
        if (esize == 64 and !q and selem > 1) {
            return false;
        }
        if (interleave) {
            for (0..count) |e| {
                for (0..selem) |s| {
                    const reg = (rt + @as(u32, @intCast(s))) & 31;
                    const slot: u64 = (@as(u64, @intCast(e)) * selem + s) * (esize / 8);
                    const bsz = esize / 8;
                    if (load) {
                        const value = core.bus.read(address + slot, bsz);
                        if (e == 0) {
                            core.q[reg] = 0;
                        }
                        core.q[reg] = put_lane(core.q[reg], esize, @intCast(e), value);
                    } else {
                        core.bus.write(address + slot, bsz, lane(core.q[reg], esize, @intCast(e)));
                    }
                }
            }
            total = @as(u64, bytes) * selem;
        } else {
            for (0..regs) |r| {
                const reg = (rt + @as(u32, @intCast(r))) & 31;
                const offset: u64 = @as(u64, @intCast(r)) * bytes;
                if (load) {
                    var v: u128 = 0;
                    for (0..bytes / 8) |h| {
                        v = v | (@as(u128, core.bus.read(address + offset + h * 8, 8)) << @as(u7, @intCast(h * 64)));
                    }
                    core.q[reg] = v;
                } else {
                    for (0..bytes / 8) |h| {
                        core.bus.write(address + offset + h * 8, 8, @truncate(core.q[reg] >> @as(u7, @intCast(h * 64))));
                    }
                }
            }
            total = @as(u64, bytes) * regs;
        }
    } else {
        const opcode = (inst >> 13) & 7;
        const s_bit = (inst >> 12) & 1;
        const size = (inst >> 10) & 3;
        const r_bit = (inst >> 21) & 1;
        const selem: u32 = (((opcode & 1) << 1) | r_bit) + 1;
        var esize: u32 = 8;
        var index: u32 = 0;
        var replicate = false;
        switch (opcode >> 1) {
            0 => {
                esize = 8;
                index = (@as(u32, @intFromBool(q)) << 3) | (s_bit << 2) | size;
            },
            1 => {
                esize = 16;
                index = (@as(u32, @intFromBool(q)) << 2) | (s_bit << 1) | (size >> 1);
            },
            2 => {
                if ((size & 1) == 0) {
                    esize = 32;
                    index = (@as(u32, @intFromBool(q)) << 1) | s_bit;
                } else {
                    esize = 64;
                    index = @intFromBool(q);
                }
            },
            else => {
                replicate = true;
                esize = @as(u32, 8) << @as(u5, @intCast(size));
            },
        }
        const bsz = esize / 8;
        for (0..selem) |s| {
            const reg = (rt + @as(u32, @intCast(s))) & 31;
            const slot: u64 = @as(u64, @intCast(s)) * bsz;
            if (replicate) {
                const value = core.bus.read(address + slot, bsz);
                var v: u128 = 0;
                const cnt: u32 = (if (q) @as(u32, 128) else 64) / esize;
                for (0..cnt) |i| {
                    v = put_lane(v, esize, @intCast(i), value);
                }
                core.q[reg] = v;
            } else if (load) {
                core.q[reg] = put_lane(core.q[reg], esize, index, core.bus.read(address + slot, bsz));
            } else {
                core.bus.write(address + slot, bsz, lane(core.q[reg], esize, index));
            }
        }
        total = @as(u64, selem) * bsz;
    }
    address = base;
    if (post) {
        const offset: u64 = if (rm == 31) total else core.reg(rm);
        core.set_reg_sp(rn, base +% offset);
    }
    return true;
}

pub fn execute(core: *Core, inst: u32) bool {
    const top = (inst >> 24) & 0x1F;
    if (((inst >> 31) & 1) != 0) {
        return false;
    }
    if ((top == 0x1E or top == 0x1F) and ((inst >> 30) & 1) != 0) {
        return scalar_group(core, inst);
    }
    if (top == 0x0E) {
        if (((inst >> 21) & 0xFF) == 0x70 and ((inst >> 15) & 1) == 0 and ((inst >> 10) & 1) == 1) {
            return copy_group(core, inst);
        }
        if (((inst >> 21) & 1) == 1) {
            if (((inst >> 10) & 1) == 1) {
                return three_same(core, inst);
            }
            if (((inst >> 10) & 3) == 0) {
                return three_different(core, inst);
            }
            if (((inst >> 17) & 0x1F) == 0x10 and ((inst >> 10) & 3) == 2) {
                return two_reg_misc(core, inst);
            }
            if (((inst >> 17) & 0x1F) == 0x18 and ((inst >> 10) & 3) == 2) {
                return across_lanes(core, inst);
            }
            return false;
        }
        if (((inst >> 29) & 1) == 1) {
            if (((inst >> 15) & 1) == 0 and ((inst >> 10) & 1) == 0) {
                return extract(core, inst);
            }
            return false;
        }
        if (((inst >> 15) & 1) == 0) {
            if (((inst >> 10) & 3) == 2) {
                return permute(core, inst);
            }
            if (((inst >> 10) & 3) == 0) {
                return table_lookup(core, inst);
            }
        }
        return false;
    }
    if (top == 0x0F) {
        if (((inst >> 19) & 0xF) == 0 and ((inst >> 10) & 1) == 1) {
            return modified_immediate(core, inst);
        }
        if (((inst >> 10) & 1) == 1) {
            return shift_immediate(core, inst);
        }
        return by_element(core, inst);
    }
    return false;
}
