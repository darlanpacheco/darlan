const core_module = @import("a64core.zig");
const simd = @import("a64simd.zig");

const Core = core_module.Core;

pub const DEFAULT_NAN32: u32 = 0x7FC00000;
pub const DEFAULT_NAN64: u64 = 0x7FF8000000000000;

pub fn bits32(value: f32) u32 {
    return @bitCast(value);
}

pub fn from32(value: u32) f32 {
    return @bitCast(value);
}

pub fn bits64(value: f64) u64 {
    return @bitCast(value);
}

pub fn from64(value: u64) f64 {
    return @bitCast(value);
}

pub fn is_signaling32(v: u32) bool {
    return (v & 0x7F800000) == 0x7F800000 and (v & 0x007FFFFF) != 0 and (v & 0x00400000) == 0;
}

pub fn is_nan32(v: u32) bool {
    return (v & 0x7F800000) == 0x7F800000 and (v & 0x007FFFFF) != 0;
}

pub fn is_signaling64(v: u64) bool {
    return (v & 0x7FF0000000000000) == 0x7FF0000000000000 and (v & 0x000FFFFFFFFFFFFF) != 0 and (v & 0x0008000000000000) == 0;
}

pub fn is_nan64(v: u64) bool {
    return (v & 0x7FF0000000000000) == 0x7FF0000000000000 and (v & 0x000FFFFFFFFFFFFF) != 0;
}

pub fn nan_result32(core: *const Core, a: u32, b: u32) u32 {
    if ((core.fpcr & 0x02000000) != 0) {
        return DEFAULT_NAN32;
    }
    if (is_signaling32(a)) {
        return a | 0x00400000;
    }
    if (is_signaling32(b)) {
        return b | 0x00400000;
    }
    if (is_nan32(a)) {
        return a;
    }
    return b | 0x00400000;
}

pub fn nan_result64(core: *const Core, a: u64, b: u64) u64 {
    if ((core.fpcr & 0x02000000) != 0) {
        return DEFAULT_NAN64;
    }
    if (is_signaling64(a)) {
        return a | 0x0008000000000000;
    }
    if (is_signaling64(b)) {
        return b | 0x0008000000000000;
    }
    if (is_nan64(a)) {
        return a;
    }
    return b | 0x0008000000000000;
}

pub fn fix32(core: *const Core, result: f32, a: u32, b: u32) u32 {
    const r = bits32(result);
    if (is_nan32(a) or is_nan32(b)) {
        return nan_result32(core, a, b);
    }
    if (is_nan32(r)) {
        return DEFAULT_NAN32;
    }
    return r;
}

pub fn fix64(core: *const Core, result: f64, a: u64, b: u64) u64 {
    const r = bits64(result);
    if (is_nan64(a) or is_nan64(b)) {
        return nan_result64(core, a, b);
    }
    if (is_nan64(r)) {
        return DEFAULT_NAN64;
    }
    return r;
}

pub fn round_nearest_even(x: f64) f64 {
    const r = @round(x);
    if (@abs(x - @trunc(x)) == 0.5) {
        const t = @trunc(x);
        if (@mod(t, 2.0) == 0.0) {
            return t;
        }
        return r;
    }
    return r;
}

pub fn round_mode(x: f64, mode: u32) f64 {
    switch (mode) {
        0 => return round_nearest_even(x),
        1 => return @ceil(x),
        2 => return @floor(x),
        3 => return @trunc(x),
        else => return @round(x),
    }
}

pub fn to_signed(x: f64, bits: u32, mode: u32) i64 {
    if (x != x) {
        return 0;
    }
    const r = round_mode(x, mode);
    const limit: f64 = if (bits == 64) 9223372036854775808.0 else 2147483648.0;
    if (r >= limit) {
        return if (bits == 64) 0x7FFFFFFFFFFFFFFF else 0x7FFFFFFF;
    }
    if (r < -limit) {
        return if (bits == 64) -0x8000000000000000 else -0x80000000;
    }
    return @intFromFloat(r);
}

pub fn to_unsigned(x: f64, bits: u32, mode: u32) u64 {
    if (x != x) {
        return 0;
    }
    const r = round_mode(x, mode);
    const limit: f64 = if (bits == 64) 18446744073709551616.0 else 4294967296.0;
    if (r >= limit) {
        return if (bits == 64) 0xFFFFFFFFFFFFFFFF else 0xFFFFFFFF;
    }
    if (r <= 0) {
        return 0;
    }
    return @intFromFloat(r);
}

fn vfp_expand_imm(ftype: u32, imm8: u32) u64 {
    const sign: u64 = (imm8 >> 7) & 1;
    const b6: u64 = (imm8 >> 6) & 1;
    const low: u64 = imm8 & 0x3F;
    switch (ftype) {
        0 => {
            const rep: u64 = if (b6 != 0) 0x1F else 0;
            return (sign << 31) | ((b6 ^ 1) << 30) | (rep << 25) | (low << 19);
        },
        1 => {
            const rep: u64 = if (b6 != 0) 0xFF else 0;
            return (sign << 63) | ((b6 ^ 1) << 62) | (rep << 54) | (low << 48);
        },
        else => {
            const rep: u64 = if (b6 != 0) 0x3 else 0;
            return (sign << 15) | ((b6 ^ 1) << 14) | (rep << 12) | (low << 6);
        },
    }
}

fn read_scalar(core: *const Core, r: u32, ftype: u32) u64 {
    return switch (ftype) {
        0 => @as(u32, @truncate(core.q[r])),
        1 => @as(u64, @truncate(core.q[r])),
        else => @as(u16, @truncate(core.q[r])),
    };
}

fn write_scalar(core: *Core, r: u32, value: u64) void {
    core.q[r] = value;
}

fn to_f64(ftype: u32, v: u64) f64 {
    return switch (ftype) {
        0 => @floatCast(from32(@truncate(v))),
        1 => from64(v),
        else => @floatCast(@as(f16, @bitCast(@as(u16, @truncate(v))))),
    };
}

fn from_f64(ftype: u32, x: f64) u64 {
    return switch (ftype) {
        0 => bits32(@floatCast(x)),
        1 => bits64(x),
        else => @as(u16, @bitCast(@as(f16, @floatCast(x)))),
    };
}

fn binary_op(core: *Core, ftype: u32, op: u32, a_bits: u64, b_bits: u64) u64 {
    if (ftype == 0) {
        const a = from32(@truncate(a_bits));
        const b = from32(@truncate(b_bits));
        const ab: u32 = @truncate(a_bits);
        const bb: u32 = @truncate(b_bits);
        var r: f32 = 0;
        switch (op) {
            0 => r = a * b,
            1 => r = a / b,
            2 => r = a + b,
            3 => r = a - b,
            4, 6 => return fmax32(core, a, b, ab, bb, op == 6),
            5, 7 => return fmin32(core, a, b, ab, bb, op == 7),
            else => r = -(a * b),
        }
        if (op == 8) {
            const product = fix32(core, a * b, ab, bb);
            return product ^ (if (is_nan32(product)) @as(u32, 0) else 0x80000000);
        }
        return fix32(core, r, ab, bb);
    }
    const a = from64(a_bits);
    const b = from64(b_bits);
    var r: f64 = 0;
    switch (op) {
        0 => r = a * b,
        1 => r = a / b,
        2 => r = a + b,
        3 => r = a - b,
        4, 6 => return fmax64(core, a, b, a_bits, b_bits, op == 6),
        5, 7 => return fmin64(core, a, b, a_bits, b_bits, op == 7),
        else => r = -(a * b),
    }
    if (op == 8) {
        const product = fix64(core, a * b, a_bits, b_bits);
        return product ^ (if (is_nan64(product)) @as(u64, 0) else 0x8000000000000000);
    }
    return fix64(core, r, a_bits, b_bits);
}

pub fn fmax32(core: *const Core, a: f32, b: f32, ab: u32, bb: u32, number: bool) u32 {
    if (is_nan32(ab) or is_nan32(bb)) {
        if (number) {
            if (is_nan32(ab) and !is_signaling32(ab) and !is_nan32(bb)) {
                return bb;
            }
            if (is_nan32(bb) and !is_signaling32(bb) and !is_nan32(ab)) {
                return ab;
            }
        }
        return nan_result32(core, ab, bb);
    }
    if (a == b) {
        return ab & bb;
    }
    return if (a > b) ab else bb;
}

pub fn fmin32(core: *const Core, a: f32, b: f32, ab: u32, bb: u32, number: bool) u32 {
    if (is_nan32(ab) or is_nan32(bb)) {
        if (number) {
            if (is_nan32(ab) and !is_signaling32(ab) and !is_nan32(bb)) {
                return bb;
            }
            if (is_nan32(bb) and !is_signaling32(bb) and !is_nan32(ab)) {
                return ab;
            }
        }
        return nan_result32(core, ab, bb);
    }
    if (a == b) {
        return ab | bb;
    }
    return if (a < b) ab else bb;
}

pub fn fmax64(core: *const Core, a: f64, b: f64, ab: u64, bb: u64, number: bool) u64 {
    if (is_nan64(ab) or is_nan64(bb)) {
        if (number) {
            if (is_nan64(ab) and !is_signaling64(ab) and !is_nan64(bb)) {
                return bb;
            }
            if (is_nan64(bb) and !is_signaling64(bb) and !is_nan64(ab)) {
                return ab;
            }
        }
        return nan_result64(core, ab, bb);
    }
    if (a == b) {
        return ab & bb;
    }
    return if (a > b) ab else bb;
}

pub fn fmin64(core: *const Core, a: f64, b: f64, ab: u64, bb: u64, number: bool) u64 {
    if (is_nan64(ab) or is_nan64(bb)) {
        if (number) {
            if (is_nan64(ab) and !is_signaling64(ab) and !is_nan64(bb)) {
                return bb;
            }
            if (is_nan64(bb) and !is_signaling64(bb) and !is_nan64(ab)) {
                return ab;
            }
        }
        return nan_result64(core, ab, bb);
    }
    if (a == b) {
        return ab | bb;
    }
    return if (a < b) ab else bb;
}

pub fn fused32(core: *const Core, a: f32, b: f32, c: f32, ab: u32, bb: u32, cb: u32) u32 {
    const r = @mulAdd(f32, a, b, c);
    if (is_nan32(ab) or is_nan32(bb) or is_nan32(cb)) {
        if (is_nan32(cb) and !is_nan32(ab) and !is_nan32(bb)) {
            return nan_result32(core, cb, cb);
        }
        return nan_result32(core, if (is_nan32(ab)) ab else bb, if (is_nan32(cb)) cb else if (is_nan32(ab)) ab else bb);
    }
    if (is_nan32(bits32(r))) {
        return DEFAULT_NAN32;
    }
    return bits32(r);
}

pub fn fused64(core: *const Core, a: f64, b: f64, c: f64, ab: u64, bb: u64, cb: u64) u64 {
    const r = @mulAdd(f64, a, b, c);
    if (is_nan64(ab) or is_nan64(bb) or is_nan64(cb)) {
        if (is_nan64(cb) and !is_nan64(ab) and !is_nan64(bb)) {
            return nan_result64(core, cb, cb);
        }
        return nan_result64(core, if (is_nan64(ab)) ab else bb, if (is_nan64(cb)) cb else if (is_nan64(ab)) ab else bb);
    }
    if (is_nan64(bits64(r))) {
        return DEFAULT_NAN64;
    }
    return bits64(r);
}

fn data_processing_3(core: *Core, inst: u32) bool {
    const ftype = (inst >> 22) & 3;
    if (ftype == 2) {
        return false;
    }
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const ra = (inst >> 10) & 0x1F;
    const rm = (inst >> 16) & 0x1F;
    const o1 = (inst >> 21) & 1;
    const o0 = (inst >> 15) & 1;
    const nb = read_scalar(core, rn, ftype);
    const mb = read_scalar(core, rm, ftype);
    const ab = read_scalar(core, ra, ftype);
    if (ftype == 3) {
        const x: f64 = to_f64(3, nb);
        const y: f64 = to_f64(3, mb);
        const z: f64 = to_f64(3, ab);
        var p = x * y;
        var r: f64 = 0;
        if (o1 == 0 and o0 == 0) {
            r = @mulAdd(f64, x, y, z);
        } else if (o1 == 0) {
            r = @mulAdd(f64, -x, y, z);
        } else if (o0 == 0) {
            r = @mulAdd(f64, -x, y, -z);
        } else {
            r = @mulAdd(f64, x, y, -z);
        }
        p = r;
        write_scalar(core, rd, from_f64(3, p));
        return true;
    }
    if (ftype == 0) {
        const x = from32(@truncate(nb));
        const y = from32(@truncate(mb));
        const z = from32(@truncate(ab));
        const nbits: u32 = @truncate(nb);
        const mbits: u32 = @truncate(mb);
        const abits: u32 = @truncate(ab);
        var result: u32 = 0;
        if (o1 == 0 and o0 == 0) {
            result = fused32(core, x, y, z, nbits, mbits, abits);
        } else if (o1 == 0) {
            result = fused32(core, -x, y, z, nbits ^ 0x80000000, mbits, abits);
        } else if (o0 == 0) {
            result = fused32(core, -x, y, -z, nbits ^ 0x80000000, mbits, abits ^ 0x80000000);
        } else {
            result = fused32(core, x, y, -z, nbits, mbits, abits ^ 0x80000000);
        }
        write_scalar(core, rd, result);
        return true;
    }
    const x = from64(nb);
    const y = from64(mb);
    const z = from64(ab);
    var result: u64 = 0;
    if (o1 == 0 and o0 == 0) {
        result = fused64(core, x, y, z, nb, mb, ab);
    } else if (o1 == 0) {
        result = fused64(core, -x, y, z, nb ^ 0x8000000000000000, mb, ab);
    } else if (o0 == 0) {
        result = fused64(core, -x, y, -z, nb ^ 0x8000000000000000, mb, ab ^ 0x8000000000000000);
    } else {
        result = fused64(core, x, y, -z, nb, mb, ab ^ 0x8000000000000000);
    }
    write_scalar(core, rd, result);
    return true;
}

fn compare(core: *Core, ftype: u32, a: u64, b: u64) void {
    const x = to_f64(ftype, a);
    const y = to_f64(ftype, b);
    var nan = x != x or y != y;
    if (ftype == 0) {
        nan = is_nan32(@truncate(a)) or is_nan32(@truncate(b));
    }
    if (nan) {
        core.set_nzcv(0x30000000);
    } else if (x == y) {
        core.set_nzcv(0x60000000);
    } else if (x < y) {
        core.set_nzcv(0x80000000);
    } else {
        core.set_nzcv(0x20000000);
    }
}

fn one_source(core: *Core, inst: u32) bool {
    const ftype = (inst >> 22) & 3;
    const opcode = (inst >> 15) & 0x3F;
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    if (ftype == 2) {
        return false;
    }
    const v = read_scalar(core, rn, ftype);
    switch (opcode) {
        0 => write_scalar(core, rd, v),
        1 => {
            const sign: u64 = switch (ftype) {
                0 => 0x7FFFFFFF,
                1 => 0x7FFFFFFFFFFFFFFF,
                else => 0x7FFF,
            };
            write_scalar(core, rd, v & sign);
        },
        2 => {
            const sign: u64 = switch (ftype) {
                0 => 0x80000000,
                1 => 0x8000000000000000,
                else => 0x8000,
            };
            write_scalar(core, rd, v ^ sign);
        },
        3 => {
            if (ftype == 0) {
                const x = from32(@truncate(v));
                const r = @sqrt(x);
                write_scalar(core, rd, fix32(core, r, @truncate(v), @truncate(v)));
            } else if (ftype == 1) {
                const r = @sqrt(from64(v));
                write_scalar(core, rd, fix64(core, r, v, v));
            } else {
                write_scalar(core, rd, from_f64(3, @sqrt(to_f64(3, v))));
            }
        },
        4, 5, 7 => {
            const target: u32 = switch (opcode) {
                4 => 0,
                5 => 1,
                else => 3,
            };
            if (target == ftype) {
                return false;
            }
            if (ftype == 1 and target == 0) {
                const bitsv = from_f64(0, to_f64(1, v));
                if (is_nan64(v)) {
                    const m: u32 = @truncate((v >> 29) & 0x7FFFFF);
                    const qnan: u32 = 0x7FC00000 | (m & 0x3FFFFF) | (@as(u32, @truncate(v >> 63)) << 31);
                    write_scalar(core, rd, if ((core.fpcr & 0x02000000) != 0) DEFAULT_NAN32 else qnan);
                } else {
                    write_scalar(core, rd, bitsv);
                }
            } else if (ftype == 0 and target == 1) {
                if (is_nan32(@truncate(v))) {
                    const m: u64 = (v & 0x7FFFFF) << 29;
                    const qnan: u64 = 0x7FF8000000000000 | (m & 0x0007FFFFFFFFFFFF) | ((v >> 31) << 63);
                    write_scalar(core, rd, if ((core.fpcr & 0x02000000) != 0) DEFAULT_NAN64 else qnan);
                } else {
                    write_scalar(core, rd, from_f64(1, to_f64(0, v)));
                }
            } else {
                write_scalar(core, rd, from_f64(target, to_f64(ftype, v)));
            }
        },
        8, 9, 10, 11, 12, 14, 15 => {
            const mode: u32 = switch (opcode) {
                8 => 0,
                9 => 1,
                10 => 2,
                11 => 3,
                12 => 4,
                else => 0,
            };
            const x = to_f64(ftype, v);
            if (x != x or x == 0 or x == @as(f64, 1.0) / 0.0 or x == @as(f64, -1.0) / 0.0) {
                write_scalar(core, rd, v);
                return true;
            }
            if (ftype == 0 and is_nan32(@truncate(v))) {
                write_scalar(core, rd, nan_result32(core, @truncate(v), @truncate(v)));
                return true;
            }
            if (ftype == 1 and is_nan64(v)) {
                write_scalar(core, rd, nan_result64(core, v, v));
                return true;
            }
            var r = round_mode(x, mode);
            if (r == 0 and x < 0) {
                r = -0.0;
            }
            if (@abs(x) >= 4503599627370496.0) {
                r = x;
            }
            write_scalar(core, rd, from_f64(ftype, r));
        },
        else => return false,
    }
    return true;
}

fn two_source(core: *Core, inst: u32) bool {
    const ftype = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0xF;
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rm = (inst >> 16) & 0x1F;
    if (ftype == 2 or opcode > 8) {
        return false;
    }
    const a = read_scalar(core, rn, ftype);
    const b = read_scalar(core, rm, ftype);
    if (ftype == 3) {
        const x = to_f64(3, a);
        const y = to_f64(3, b);
        var r: f64 = 0;
        switch (opcode) {
            0 => r = x * y,
            1 => r = x / y,
            2 => r = x + y,
            3 => r = x - y,
            4, 6 => r = if (x > y) x else y,
            5, 7 => r = if (x < y) x else y,
            else => r = -(x * y),
        }
        write_scalar(core, rd, from_f64(3, r));
        return true;
    }
    write_scalar(core, rd, binary_op(core, ftype, opcode, a, b));
    return true;
}

fn convert_int(core: *Core, inst: u32) bool {
    const sf = (inst >> 31) != 0;
    const ftype = (inst >> 22) & 3;
    const rmode = (inst >> 19) & 3;
    const opcode = (inst >> 16) & 7;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const bits: u32 = if (sf) 64 else 32;
    if (opcode == 6 or opcode == 7) {
        if (rmode == 0) {
            if (opcode == 6) {
                if (ftype == 2) {
                    return false;
                }
                const v = read_scalar(core, rn, ftype);
                switch (ftype) {
                    0 => if (sf) return false else core.set_reg(rd, v & 0xFFFFFFFF),
                    1 => if (sf) core.set_reg(rd, v) else return false,
                    else => core.set_reg(rd, v & 0xFFFF),
                }
            } else {
                const v = core.reg(rn);
                switch (ftype) {
                    0 => if (sf) return false else write_scalar(core, rd, v & 0xFFFFFFFF),
                    1 => if (sf) write_scalar(core, rd, v) else return false,
                    else => write_scalar(core, rd, v & 0xFFFF),
                }
            }
            return true;
        }
        if (rmode == 1 and ftype == 2 and sf) {
            if (opcode == 6) {
                core.set_reg(rd, @truncate(core.q[rn] >> 64));
            } else {
                core.q[rd] = (core.q[rd] & 0xFFFFFFFFFFFFFFFF) | (@as(u128, core.reg(rn)) << 64);
            }
            return true;
        }
        return false;
    }
    if (ftype == 2) {
        return false;
    }
    if (opcode == 2 or opcode == 3) {
        if (rmode != 0) {
            return false;
        }
        const raw = core.reg(rn);
        var x: f64 = 0;
        var result: u64 = 0;
        if (ftype == 0) {
            var f: f32 = 0;
            if (opcode == 2) {
                f = if (sf) @floatFromInt(@as(i64, @bitCast(raw))) else @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(raw)))));
            } else {
                f = if (sf) @floatFromInt(raw) else @floatFromInt(@as(u32, @truncate(raw)));
            }
            result = bits32(f);
        } else if (ftype == 1) {
            if (opcode == 2) {
                x = if (sf) @floatFromInt(@as(i64, @bitCast(raw))) else @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(raw)))));
            } else {
                x = if (sf) @floatFromInt(raw) else @floatFromInt(@as(u32, @truncate(raw)));
            }
            result = bits64(x);
        } else {
            var h: f16 = 0;
            if (opcode == 2) {
                h = if (sf) @floatFromInt(@as(i64, @bitCast(raw))) else @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(raw)))));
            } else {
                h = if (sf) @floatFromInt(raw) else @floatFromInt(@as(u32, @truncate(raw)));
            }
            result = @as(u16, @bitCast(h));
        }
        write_scalar(core, rd, result);
        return true;
    }
    const mode: u32 = switch (rmode) {
        0 => if (opcode >= 4) @as(u32, 4) else 0,
        1 => 1,
        2 => 2,
        else => 3,
    };
    const unsigned = (opcode & 1) != 0;
    if (rmode == 0 and opcode > 5) {
        return false;
    }
    const x = to_f64(ftype, read_scalar(core, rn, ftype));
    if (unsigned) {
        core.set_reg(rd, to_unsigned(x, bits, mode) & (if (sf) @as(u64, 0xFFFFFFFFFFFFFFFF) else 0xFFFFFFFF));
    } else {
        const value: u64 = @bitCast(to_signed(x, bits, mode));
        core.set_reg(rd, value & (if (sf) @as(u64, 0xFFFFFFFFFFFFFFFF) else 0xFFFFFFFF));
    }
    return true;
}

fn convert_fixed(core: *Core, inst: u32) bool {
    const sf = (inst >> 31) != 0;
    const ftype = (inst >> 22) & 3;
    const opcode = (inst >> 16) & 7;
    const scale = (inst >> 10) & 0x3F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (ftype == 2 or (!sf and scale < 32)) {
        return false;
    }
    const fbits: u32 = 64 - scale;
    var factor: f64 = 1.0;
    for (0..fbits) |_| {
        factor = factor * 2.0;
    }
    const bits: u32 = if (sf) 64 else 32;
    if (opcode == 2 or opcode == 3) {
        const raw = core.reg(rn);
        var x: f64 = 0;
        if (opcode == 2) {
            x = if (sf) @floatFromInt(@as(i64, @bitCast(raw))) else @floatFromInt(@as(i32, @bitCast(@as(u32, @truncate(raw)))));
        } else {
            x = if (sf) @floatFromInt(raw) else @floatFromInt(@as(u32, @truncate(raw)));
        }
        x = x / factor;
        write_scalar(core, rd, from_f64(ftype, x));
        return true;
    }
    if (opcode == 0 or opcode == 1) {
        const x = to_f64(ftype, read_scalar(core, rn, ftype)) * factor;
        if (opcode == 1) {
            core.set_reg(rd, to_unsigned(x, bits, 3) & (if (sf) @as(u64, 0xFFFFFFFFFFFFFFFF) else 0xFFFFFFFF));
        } else {
            core.set_reg(rd, @as(u64, @bitCast(to_signed(x, bits, 3))) & (if (sf) @as(u64, 0xFFFFFFFFFFFFFFFF) else 0xFFFFFFFF));
        }
        return true;
    }
    return false;
}

pub fn execute(core: *Core, inst: u32) bool {
    const kind = (inst >> 24) & 0x1F;
    if ((kind == 0x1E or kind == 0x1F) and ((inst >> 29) & 3) == 0) {
        return scalar(core, inst);
    }
    return simd.execute(core, inst);
}

fn scalar(core: *Core, inst: u32) bool {
    const ftype = (inst >> 22) & 3;
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    if (((inst >> 24) & 1) != 0) {
        if ((inst >> 31) != 0 or ((inst >> 29) & 1) != 0) {
            return false;
        }
        return data_processing_3(core, inst);
    }
    if (((inst >> 21) & 1) == 0) {
        if (((inst >> 29) & 1) != 0) {
            return false;
        }
        return convert_fixed(core, inst);
    }
    if ((inst >> 31) != 0 and ((inst >> 10) & 0x3F) != 0) {
        return false;
    }
    if (((inst >> 10) & 0x3F) == 0) {
        return convert_int(core, inst);
    }
    if (((inst >> 10) & 0x1F) == 0x10) {
        if (((inst >> 29) & 7) != 0) {
            return false;
        }
        return one_source(core, inst);
    }
    if (((inst >> 10) & 0xF) == 0x8) {
        if (ftype == 2) {
            return false;
        }
        const rm = (inst >> 16) & 0x1F;
        const a = read_scalar(core, rn, ftype);
        const b = if (((inst >> 3) & 1) != 0) @as(u64, 0) else read_scalar(core, rm, ftype);
        compare(core, ftype, a, b);
        return true;
    }
    if (((inst >> 10) & 7) == 4) {
        if (((inst >> 5) & 0x1F) != 0 or ftype == 2) {
            return false;
        }
        write_scalar(core, rd, vfp_expand_imm(ftype, (inst >> 13) & 0xFF));
        return true;
    }
    switch ((inst >> 10) & 3) {
        1 => {
            if (ftype == 2) {
                return false;
            }
            const rm = (inst >> 16) & 0x1F;
            const cond = (inst >> 12) & 0xF;
            if (core.condition(cond)) {
                compare(core, ftype, read_scalar(core, rn, ftype), read_scalar(core, rm, ftype));
            } else {
                core.set_nzcv((inst & 0xF) << 28);
            }
            return true;
        },
        2 => return two_source(core, inst),
        3 => {
            if (ftype == 2) {
                return false;
            }
            const rm = (inst >> 16) & 0x1F;
            const cond = (inst >> 12) & 0xF;
            const picked = if (core.condition(cond)) read_scalar(core, rn, ftype) else read_scalar(core, rm, ftype);
            write_scalar(core, rd, picked);
            return true;
        },
        else => return false,
    }
}
