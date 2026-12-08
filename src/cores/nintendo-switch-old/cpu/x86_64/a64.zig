const core_module = @import("a64core.zig");
const fp = @import("a64fp.zig");
const simd = @import("a64simd.zig");
const jit = @import("a64jit.zig");

pub const jit_module = jit;

pub const Core = core_module.Core;
pub const Bus = core_module.Bus;

pub fn sext(value: u64, bits: u32) u64 {
    const shift: u6 = @intCast(64 - bits);
    const shifted: u64 = value << shift;
    const signed: i64 = @bitCast(shifted);
    return @bitCast(signed >> shift);
}

fn mask_of(is64: bool) u64 {
    return if (is64) 0xFFFFFFFFFFFFFFFF else 0xFFFFFFFF;
}

fn ror(value: u64, amount: u32, size: u32) u64 {
    const a: u32 = amount % size;
    if (a == 0) {
        return value;
    }
    const m: u64 = if (size == 64) 0xFFFFFFFFFFFFFFFF else (@as(u64, 1) << @as(u6, @intCast(size))) - 1;
    const v = value & m;
    return ((v >> @as(u6, @intCast(a))) | (v << @as(u6, @intCast(size - a)))) & m;
}

fn ones(count: u32) u64 {
    if (count >= 64) {
        return 0xFFFFFFFFFFFFFFFF;
    }
    return (@as(u64, 1) << @as(u6, @intCast(count))) - 1;
}

fn highest_bit(value: u32) i32 {
    var result: i32 = -1;
    for (0..32) |i| {
        if (((value >> @as(u5, @intCast(i))) & 1) != 0) {
            result = @intCast(i);
        }
    }
    return result;
}

pub const Masks = struct { wmask: u64, tmask: u64 };

pub fn decode_bitmasks(n: u32, imms: u32, immr: u32, datasize: u32, immediate: bool) ?Masks {
    const combined: u32 = (n << 6) | ((~imms) & 0x3F);
    const len = highest_bit(combined);
    if (len < 1) {
        return null;
    }
    const length: u32 = @intCast(len);
    if (datasize < (@as(u32, 1) << @as(u5, @intCast(length)))) {
        return null;
    }
    const levels: u32 = (@as(u32, 1) << @as(u5, @intCast(length))) - 1;
    if (immediate and (imms & levels) == levels) {
        return null;
    }
    const s = imms & levels;
    const r = immr & levels;
    const diff = (s -% r) & levels;
    const esize: u32 = @as(u32, 1) << @as(u5, @intCast(length));
    const welem = ones(s + 1);
    const telem = ones(diff + 1);
    var wmask: u64 = ror(welem, r, esize);
    var tmask: u64 = telem;
    var position: u32 = esize;
    for (0..7) |_| {
        if (position >= datasize) {
            break;
        }
        wmask = wmask | (wmask << @as(u6, @intCast(position)));
        tmask = tmask | (tmask << @as(u6, @intCast(position)));
        position = position * 2;
    }
    return .{ .wmask = wmask, .tmask = tmask };
}

const AddResult = struct { value: u64, n: bool, z: bool, c: bool, v: bool };

fn add_with_carry(a: u64, b: u64, carry: bool, is64: bool) AddResult {
    const cin: u64 = @intFromBool(carry);
    if (is64) {
        const sum: u64 = a +% b +% cin;
        const wide: u128 = @as(u128, a) + @as(u128, b) + cin;
        const sa: i64 = @bitCast(a);
        const sb: i64 = @bitCast(b);
        const signed_sum: i128 = @as(i128, sa) + @as(i128, sb) + @as(i128, @intCast(cin));
        const signed_result: i64 = @bitCast(sum);
        return .{ .value = sum, .n = signed_result < 0, .z = sum == 0, .c = (wide >> 64) != 0, .v = @as(i128, signed_result) != signed_sum };
    }
    const a32: u32 = @truncate(a);
    const b32: u32 = @truncate(b);
    const sum: u32 = a32 +% b32 +% @as(u32, @intCast(cin));
    const wide: u64 = @as(u64, a32) + @as(u64, b32) + cin;
    const sa: i32 = @bitCast(a32);
    const sb: i32 = @bitCast(b32);
    const signed_sum: i64 = @as(i64, sa) + @as(i64, sb) + @as(i64, @intCast(cin));
    const signed_result: i32 = @bitCast(sum);
    return .{ .value = sum, .n = signed_result < 0, .z = sum == 0, .c = (wide >> 32) != 0, .v = @as(i64, signed_result) != signed_sum };
}

fn apply_shift(value: u64, kind: u32, amount: u32, is64: bool) u64 {
    const size: u32 = if (is64) 64 else 32;
    const m = mask_of(is64);
    const v = value & m;
    const a: u6 = @intCast(amount & 63);
    switch (kind) {
        0 => return (v << a) & m,
        1 => return v >> a,
        2 => {
            if (is64) {
                const signed: i64 = @bitCast(v);
                return @bitCast(signed >> a);
            }
            const signed: i32 = @bitCast(@as(u32, @truncate(v)));
            const shifted: i32 = signed >> @as(u5, @intCast(amount & 31));
            return @as(u32, @bitCast(shifted));
        },
        else => return ror(v, amount, size),
    }
}

fn extend_value(value: u64, kind: u32, amount: u32) u64 {
    var v: u64 = 0;
    switch (kind) {
        0 => v = value & 0xFF,
        1 => v = value & 0xFFFF,
        2 => v = value & 0xFFFFFFFF,
        3 => v = value,
        4 => v = sext(value & 0xFF, 8),
        5 => v = sext(value & 0xFFFF, 16),
        6 => v = sext(value & 0xFFFFFFFF, 32),
        else => v = value,
    }
    return v << @as(u6, @intCast(amount));
}

fn write_result(core: *Core, rd: u32, value: u64, is64: bool) void {
    core.set_reg(rd, value & mask_of(is64));
}

fn set_flags(core: *Core, r: AddResult) void {
    core.n = r.n;
    core.z = r.z;
    core.c = r.c;
    core.v = r.v;
}

fn data_processing_immediate(core: *Core, inst: u32) bool {
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const is64 = (inst >> 31) != 0;
    const group = (inst >> 23) & 0x7;
    switch (group) {
        0, 1 => {
            const immlo = (inst >> 29) & 3;
            const immhi = (inst >> 5) & 0x7FFFF;
            const imm = sext((immhi << 2) | immlo, 21);
            if (is64) {
                const base = core.pc & ~@as(u64, 0xFFF);
                core.set_reg(rd, base +% (imm << 12));
            } else {
                core.set_reg(rd, core.pc +% imm);
            }
        },
        2 => {
            const subtract = ((inst >> 30) & 1) != 0;
            const set = ((inst >> 29) & 1) != 0;
            var imm: u64 = (inst >> 10) & 0xFFF;
            if (((inst >> 22) & 1) != 0) {
                imm = imm << 12;
            }
            const a = if (is64) core.reg_sp(rn) else core.reg_sp(rn) & 0xFFFFFFFF;
            var b = imm;
            if (subtract) {
                b = ~b & mask_of(is64);
            }
            const result = add_with_carry(a, b, subtract, is64);
            if (set) {
                set_flags(core, result);
                core.set_reg(rd, result.value);
            } else {
                core.set_reg_sp(rd, result.value & mask_of(is64));
            }
        },
        4 => {
            const opc = (inst >> 29) & 3;
            const n = (inst >> 22) & 1;
            if (!is64 and n != 0) {
                return false;
            }
            const immr = (inst >> 16) & 0x3F;
            const imms = (inst >> 10) & 0x3F;
            const masks = if (decode_bitmasks(n, imms, immr, if (is64) 64 else 32, true)) |value| value else return false;
            const a = core.reg(rn) & mask_of(is64);
            var result: u64 = 0;
            switch (opc) {
                0 => result = a & masks.wmask,
                1 => result = a | masks.wmask,
                2 => result = a ^ masks.wmask,
                else => result = a & masks.wmask,
            }
            if (opc == 3) {
                core.n = if (is64) (result >> 63) != 0 else ((result >> 31) & 1) != 0;
                core.z = (result & mask_of(is64)) == 0;
                core.c = false;
                core.v = false;
                core.set_reg(rd, result & mask_of(is64));
            } else {
                core.set_reg_sp(rd, result & mask_of(is64));
            }
        },
        5 => {
            const opc = (inst >> 29) & 3;
            const hw = (inst >> 21) & 3;
            if (!is64 and hw >= 2) {
                return false;
            }
            const imm: u64 = @as(u64, (inst >> 5) & 0xFFFF) << @as(u6, @intCast(hw * 16));
            switch (opc) {
                0 => core.set_reg(rd, ~imm & mask_of(is64)),
                2 => core.set_reg(rd, imm),
                3 => {
                    const keep = ~(@as(u64, 0xFFFF) << @as(u6, @intCast(hw * 16)));
                    core.set_reg(rd, ((core.reg(rd) & keep) | imm) & mask_of(is64));
                },
                else => return false,
            }
        },
        6 => {
            const opc = (inst >> 29) & 3;
            const n = (inst >> 22) & 1;
            if (is64 != (n != 0)) {
                return false;
            }
            const immr = (inst >> 16) & 0x3F;
            const imms = (inst >> 10) & 0x3F;
            const datasize: u32 = if (is64) 64 else 32;
            if (!is64 and ((immr & 0x20) != 0 or (imms & 0x20) != 0)) {
                return false;
            }
            const masks = if (decode_bitmasks(n, imms, immr, datasize, false)) |value| value else return false;
            const src = core.reg(rn) & mask_of(is64);
            const rotated = ror(src, immr, datasize);
            switch (opc) {
                0 => {
                    const bit = (src >> @as(u6, @intCast(imms))) & 1;
                    const top: u64 = if (bit != 0) mask_of(is64) else 0;
                    core.set_reg(rd, ((top & ~masks.tmask) | (rotated & masks.wmask & masks.tmask)) & mask_of(is64));
                },
                1 => {
                    const dst = core.reg(rd);
                    const bot = (dst & ~masks.wmask) | (rotated & masks.wmask);
                    core.set_reg(rd, ((dst & ~masks.tmask) | (bot & masks.tmask)) & mask_of(is64));
                },
                2 => core.set_reg(rd, rotated & masks.wmask & masks.tmask),
                else => return false,
            }
        },
        7 => {
            const rm = (inst >> 16) & 0x1F;
            const lsb = (inst >> 10) & 0x3F;
            const n = (inst >> 22) & 1;
            if (is64 != (n != 0) or (!is64 and lsb >= 32)) {
                return false;
            }
            const hi = core.reg(rn) & mask_of(is64);
            const lo = core.reg(rm) & mask_of(is64);
            if (lsb == 0) {
                core.set_reg(rd, lo);
            } else if (is64) {
                core.set_reg(rd, (lo >> @as(u6, @intCast(lsb))) | (hi << @as(u6, @intCast(64 - lsb))));
            } else {
                const combined: u64 = (hi << 32) | lo;
                core.set_reg(rd, (combined >> @as(u6, @intCast(lsb))) & 0xFFFFFFFF);
            }
        },
        else => return false,
    }
    return true;
}

fn rev_bytes(value: u64, size_bytes: u32) u64 {
    var result: u64 = 0;
    for (0..size_bytes) |i| {
        const byte = (value >> @as(u6, @intCast(i * 8))) & 0xFF;
        result = result | (byte << @as(u6, @intCast((size_bytes - 1 - i) * 8)));
    }
    return result;
}

fn rbit(value: u64, bits: u32) u64 {
    var result: u64 = 0;
    for (0..bits) |i| {
        if (((value >> @as(u6, @intCast(i))) & 1) != 0) {
            result = result | (@as(u64, 1) << @as(u6, @intCast(bits - 1 - i)));
        }
    }
    return result;
}

fn count_leading_zeros(value: u64, bits: u32) u64 {
    var count: u64 = 0;
    for (0..bits) |i| {
        if (((value >> @as(u6, @intCast(bits - 1 - i))) & 1) != 0) {
            break;
        }
        count = count + 1;
    }
    return count;
}

fn count_leading_sign_bits(value: u64, bits: u32) u64 {
    const sign = (value >> @as(u6, @intCast(bits - 1))) & 1;
    var count: u64 = 0;
    for (1..bits) |i| {
        if (((value >> @as(u6, @intCast(bits - 1 - i))) & 1) != sign) {
            break;
        }
        count = count + 1;
    }
    return count;
}

fn crc32_update(crc_in: u32, data: u64, bytes: u32, polynomial: u32) u32 {
    var crc = crc_in;
    for (0..bytes) |i| {
        crc = crc ^ @as(u32, @truncate((data >> @as(u6, @intCast(i * 8))) & 0xFF));
        for (0..8) |_| {
            if ((crc & 1) != 0) {
                crc = (crc >> 1) ^ polynomial;
            } else {
                crc = crc >> 1;
            }
        }
    }
    return crc;
}

fn data_processing_register(core: *Core, inst: u32) bool {
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rm = (inst >> 16) & 0x1F;
    const is64 = (inst >> 31) != 0;
    const m = mask_of(is64);
    const bits28_24 = (inst >> 24) & 0x1F;
    if (bits28_24 == 0x0A) {
        const opc = (inst >> 29) & 3;
        const invert = ((inst >> 21) & 1) != 0;
        const kind = (inst >> 22) & 3;
        const amount = (inst >> 10) & 0x3F;
        if (!is64 and amount >= 32) {
            return false;
        }
        var b = apply_shift(core.reg(rm), kind, amount, is64);
        if (invert) {
            b = ~b & m;
        }
        const a = core.reg(rn) & m;
        var result: u64 = 0;
        switch (opc) {
            0, 3 => result = a & b,
            1 => result = a | b,
            else => result = a ^ b,
        }
        if (opc == 3) {
            core.n = if (is64) (result >> 63) != 0 else ((result >> 31) & 1) != 0;
            core.z = (result & m) == 0;
            core.c = false;
            core.v = false;
        }
        core.set_reg(rd, result & m);
        return true;
    }
    if (bits28_24 == 0x0B) {
        const subtract = ((inst >> 30) & 1) != 0;
        const set = ((inst >> 29) & 1) != 0;
        var b: u64 = 0;
        var a: u64 = 0;
        if (((inst >> 21) & 1) == 0) {
            const kind = (inst >> 22) & 3;
            const amount = (inst >> 10) & 0x3F;
            if (kind == 3 or (!is64 and amount >= 32)) {
                return false;
            }
            b = apply_shift(core.reg(rm), kind, amount, is64);
            a = core.reg(rn) & m;
        } else {
            const option = (inst >> 13) & 7;
            const amount = (inst >> 10) & 7;
            if (amount > 4) {
                return false;
            }
            b = extend_value(core.reg(rm), option, amount) & m;
            a = core.reg_sp(rn) & m;
        }
        if (subtract) {
            b = ~b & m;
        }
        const result = add_with_carry(a, b, subtract, is64);
        if (set) {
            set_flags(core, result);
            core.set_reg(rd, result.value);
        } else if (((inst >> 21) & 1) != 0) {
            core.set_reg_sp(rd, result.value & m);
        } else {
            core.set_reg(rd, result.value & m);
        }
        return true;
    }
    if (bits28_24 == 0x1A and ((inst >> 29) & 1) == 0 and ((inst >> 21) & 0x7) == 0x6) {
        const opcode = (inst >> 10) & 0x3F;
        const a = core.reg(rn) & m;
        if (((inst >> 30) & 1) != 0) {
            if (rm != 0) {
                return false;
            }
            switch (opcode) {
                0 => core.set_reg(rd, rbit(a, if (is64) 64 else 32)),
                1 => core.set_reg(rd, rev16(a, is64)),
                2 => {
                    if (is64) {
                        core.set_reg(rd, rev32_of64(a));
                    } else {
                        core.set_reg(rd, rev_bytes(a, 4));
                    }
                },
                3 => {
                    if (!is64) {
                        return false;
                    }
                    core.set_reg(rd, rev_bytes(a, 8));
                },
                4 => core.set_reg(rd, count_leading_zeros(a, if (is64) 64 else 32)),
                5 => core.set_reg(rd, count_leading_sign_bits(a, if (is64) 64 else 32)),
                else => return false,
            }
            return true;
        }
        const b = core.reg(rm) & m;
        switch (opcode) {
            2 => {
                if (b == 0) {
                    core.set_reg(rd, 0);
                } else {
                    core.set_reg(rd, a / b);
                }
            },
            3 => {
                if (b == 0) {
                    core.set_reg(rd, 0);
                } else if (is64) {
                    const sa: i64 = @bitCast(a);
                    const sb: i64 = @bitCast(b);
                    if (sa == -0x8000000000000000 and sb == -1) {
                        core.set_reg(rd, a);
                    } else {
                        core.set_reg(rd, @bitCast(@divTrunc(sa, sb)));
                    }
                } else {
                    const sa: i32 = @bitCast(@as(u32, @truncate(a)));
                    const sb: i32 = @bitCast(@as(u32, @truncate(b)));
                    if (sa == -0x80000000 and sb == -1) {
                        core.set_reg(rd, a);
                    } else {
                        core.set_reg(rd, @as(u32, @bitCast(@divTrunc(sa, sb))));
                    }
                }
            },
            8, 9, 10, 11 => {
                const amount: u32 = @intCast(b & (if (is64) @as(u64, 63) else 31));
                core.set_reg(rd, apply_shift(a, opcode - 8, amount, is64));
            },
            16, 17, 18, 19, 20, 21, 22, 23 => {
                const castagnoli = (opcode & 4) != 0;
                const poly: u32 = if (castagnoli) 0x82F63B78 else 0xEDB88320;
                const bytes: u32 = @as(u32, 1) << @as(u5, @intCast(opcode & 3));
                if ((bytes == 8) != is64) {
                    return false;
                }
                const crc = crc32_update(@truncate(a), b, bytes, poly);
                core.set_reg(rd, crc);
            },
            else => return false,
        }
        return true;
    }
    if (bits28_24 == 0x1A) {
        const sub_group = (inst >> 21) & 7;
        const subtract = ((inst >> 30) & 1) != 0;
        const set = ((inst >> 29) & 1) != 0;
        switch (sub_group) {
            0 => {
                if (((inst >> 10) & 0x3F) != 0) {
                    return false;
                }
                var b = core.reg(rm) & m;
                if (subtract) {
                    b = ~b & m;
                }
                const result = add_with_carry(core.reg(rn) & m, b, core.c, is64);
                if (set) {
                    set_flags(core, result);
                }
                core.set_reg(rd, result.value & m);
            },
            2 => {
                if (!set) {
                    return false;
                }
                const nzcv_value = inst & 0xF;
                const cond = (inst >> 12) & 0xF;
                var b: u64 = 0;
                if (((inst >> 11) & 1) != 0) {
                    b = rm;
                } else {
                    b = core.reg(rm) & m;
                }
                if (core.condition(cond)) {
                    if (subtract) {
                        b = ~b & m;
                    }
                    set_flags(core, add_with_carry(core.reg(rn) & m, b, subtract, is64));
                } else {
                    core.set_nzcv(nzcv_value << 28);
                }
            },
            4 => {
                if (set) {
                    return false;
                }
                const cond = (inst >> 12) & 0xF;
                const op2 = (inst >> 10) & 3;
                var result: u64 = 0;
                if (core.condition(cond)) {
                    result = core.reg(rn) & m;
                } else {
                    const b = core.reg(rm) & m;
                    switch (op2) {
                        0 => result = if (subtract) ~b & m else b,
                        1 => result = if (subtract) (0 -% b) & m else (b +% 1) & m,
                        else => return false,
                    }
                }
                core.set_reg(rd, result & m);
            },
            else => return false,
        }
        return true;
    }
    if (bits28_24 == 0x1B) {
        const ra = (inst >> 10) & 0x1F;
        const op31 = (inst >> 21) & 7;
        const o0 = (inst >> 15) & 1;
        const a = core.reg(rn);
        const b = core.reg(rm);
        const c = core.reg(ra);
        switch (op31) {
            0 => {
                const product = (a *% b) & m;
                core.set_reg(rd, (if (o0 == 0) c +% product else c -% product) & m);
            },
            1 => {
                const sa: i64 = @bitCast(sext(a & 0xFFFFFFFF, 32));
                const sb: i64 = @bitCast(sext(b & 0xFFFFFFFF, 32));
                const product: u64 = @bitCast(sa *% sb);
                core.set_reg(rd, if (o0 == 0) c +% product else c -% product);
            },
            2 => {
                const sa: i128 = @as(i64, @bitCast(a));
                const sb: i128 = @as(i64, @bitCast(b));
                const product: i128 = sa * sb;
                core.set_reg(rd, @truncate(@as(u128, @bitCast(product)) >> 64));
            },
            5 => {
                const product: u64 = (a & 0xFFFFFFFF) *% (b & 0xFFFFFFFF);
                core.set_reg(rd, if (o0 == 0) c +% product else c -% product);
            },
            6 => {
                const product: u128 = @as(u128, a) * @as(u128, b);
                core.set_reg(rd, @truncate(product >> 64));
            },
            else => return false,
        }
        return true;
    }
    return false;
}

fn rev16(value: u64, is64: bool) u64 {
    const count: u32 = if (is64) 4 else 2;
    var result: u64 = 0;
    for (0..count) |i| {
        const half = (value >> @as(u6, @intCast(i * 16))) & 0xFFFF;
        const swapped = ((half & 0xFF) << 8) | (half >> 8);
        result = result | (swapped << @as(u6, @intCast(i * 16)));
    }
    return result;
}

fn rev32_of64(value: u64) u64 {
    const low = rev_bytes(value & 0xFFFFFFFF, 4);
    const high = rev_bytes(value >> 32, 4);
    return low | (high << 32);
}

fn read_mem(core: *Core, address: u64, size: u32) u64 {
    return core.bus.read(address, size);
}

fn write_mem(core: *Core, address: u64, size: u32, value: u64) void {
    core.bus.write(address, size, value);
}

fn load_simd(core: *Core, address: u64, scale: u32, rt: u32) void {
    if (scale == 4) {
        core.q[rt] = core.bus.read128(address);
    } else {
        core.q[rt] = read_mem(core, address, @as(u32, 1) << @as(u5, @intCast(scale)));
    }
}

fn store_simd(core: *Core, address: u64, scale: u32, rt: u32) void {
    if (scale == 4) {
        core.bus.write128(address, core.q[rt]);
    } else {
        const size = @as(u32, 1) << @as(u5, @intCast(scale));
        write_mem(core, address, size, @truncate(core.q[rt]));
    }
}

fn access_single(core: *Core, address: u64, scale: u32, opc: u32, v: bool, rt: u32) bool {
    if (v) {
        var vscale = scale;
        if ((opc & 2) != 0) {
            if (scale != 0) {
                return false;
            }
            vscale = 4;
        }
        if ((opc & 1) != 0) {
            load_simd(core, address, vscale, rt);
        } else {
            store_simd(core, address, vscale, rt);
        }
        return true;
    }
    const size = @as(u32, 1) << @as(u5, @intCast(scale));
    switch (opc) {
        0 => write_mem(core, address, size, core.reg(rt)),
        1 => core.set_reg(rt, read_mem(core, address, size)),
        2 => {
            if (scale == 3) {
                return true;
            }
            core.set_reg(rt, sext(read_mem(core, address, size), size * 8));
        },
        else => {
            if (scale > 1) {
                return false;
            }
            core.set_reg(rt, sext(read_mem(core, address, size), size * 8) & 0xFFFFFFFF);
        },
    }
    return true;
}

fn atomic_operation(core: *Core, inst: u32) bool {
    const size: u32 = @as(u32, 1) << @as(u5, @intCast(inst >> 30));
    const rs = (inst >> 16) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    const opc = (inst >> 12) & 7;
    const swap = ((inst >> 15) & 1) != 0;
    const address = core.reg_sp(rn);
    const bits: u32 = size * 8;
    const m: u64 = ones(bits);
    const operand = core.reg(rs) & m;
    var old: u64 = 0;
    var result: u64 = 0;
    for (0..1 << 20) |_| {
        old = read_mem(core, address, size);
        if (swap) {
            if (opc != 0) {
                return false;
            }
            result = operand;
        } else {
            switch (opc) {
                0 => result = (old +% operand) & m,
                1 => result = old & ~operand,
                2 => result = old ^ operand,
                3 => result = old | operand,
                4 => {
                    const so: i64 = @bitCast(sext(old, bits));
                    const sv: i64 = @bitCast(sext(operand, bits));
                    result = (if (so > sv) old else operand);
                },
                5 => {
                    const so: i64 = @bitCast(sext(old, bits));
                    const sv: i64 = @bitCast(sext(operand, bits));
                    result = (if (so < sv) old else operand);
                },
                6 => result = if (old > operand) old else operand,
                else => result = if (old < operand) old else operand,
            }
        }
        if (core.bus.cas(address, size, old, result) == old) {
            break;
        }
    }
    core.set_reg(rt, old);
    return true;
}

fn compare_and_swap(core: *Core, inst: u32) bool {
    const size: u32 = @as(u32, 1) << @as(u5, @intCast(inst >> 30));
    const rs = (inst >> 16) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    const address = core.reg_sp(rn);
    const m: u64 = ones(size * 8);
    const old = core.bus.cas(address, size, core.reg(rs) & m, core.reg(rt) & m);
    core.set_reg(rs, old);
    return true;
}

fn load_store_register(core: *Core, inst: u32) bool {
    const size = inst >> 30;
    const v = ((inst >> 26) & 1) != 0;
    const opc = (inst >> 22) & 3;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    var scale = size;
    if (v and (opc & 2) != 0 and size == 0) {
        scale = 4;
    }
    if (((inst >> 24) & 1) != 0) {
        const imm: u64 = @as(u64, (inst >> 10) & 0xFFF) << @as(u6, @intCast(scale));
        const address = core.reg_sp(rn) +% imm;
        return access_single(core, address, size, opc, v, rt);
    }
    if (((inst >> 21) & 1) == 0) {
        const imm = sext((inst >> 12) & 0x1FF, 9);
        const mode = (inst >> 10) & 3;
        const base = core.reg_sp(rn);
        var address = base;
        if (mode == 3) {
            address = base +% imm;
        } else if (mode == 0 or mode == 2) {
            address = base +% imm;
        }
        if (!access_single(core, address, size, opc, v, rt)) {
            return false;
        }
        if (mode == 1) {
            core.set_reg_sp(rn, base +% imm);
        } else if (mode == 3) {
            core.set_reg_sp(rn, address);
        }
        return true;
    }
    const mode = (inst >> 10) & 3;
    if (mode == 2) {
        const rm = (inst >> 16) & 0x1F;
        const option = (inst >> 13) & 7;
        const shifted = ((inst >> 12) & 1) != 0;
        if ((option & 2) == 0) {
            return false;
        }
        const amount: u32 = if (shifted) scale else 0;
        const offset = extend_value(core.reg(rm), option, amount);
        return access_single(core, core.reg_sp(rn) +% offset, size, opc, v, rt);
    }
    if (mode == 0 and !v) {
        return atomic_operation(core, inst);
    }
    return false;
}

fn load_store_pair(core: *Core, inst: u32) bool {
    const opc = inst >> 30;
    const v = ((inst >> 26) & 1) != 0;
    const load = ((inst >> 22) & 1) != 0;
    const mode = (inst >> 23) & 3;
    const imm = sext((inst >> 15) & 0x7F, 7);
    const rt2 = (inst >> 10) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    var scale: u32 = 0;
    if (v) {
        if (opc == 3) {
            return false;
        }
        scale = 2 + opc;
    } else {
        switch (opc) {
            0 => scale = 2,
            1 => {
                if (!load) {
                    return false;
                }
                scale = 2;
            },
            2 => scale = 3,
            else => return false,
        }
    }
    const offset = imm << @as(u6, @intCast(scale));
    const base = core.reg_sp(rn);
    var address = base;
    if (mode != 1) {
        address = base +% offset;
    }
    const stride: u64 = @as(u64, 1) << @as(u6, @intCast(scale));
    if (v) {
        if (load) {
            load_simd(core, address, scale, rt);
            load_simd(core, address +% stride, scale, rt2);
        } else {
            store_simd(core, address, scale, rt);
            store_simd(core, address +% stride, scale, rt2);
        }
    } else {
        const bytes: u32 = @intCast(stride);
        if (load) {
            const first = read_mem(core, address, bytes);
            const second = read_mem(core, address +% stride, bytes);
            if (opc == 1) {
                core.set_reg(rt, sext(first, 32));
                core.set_reg(rt2, sext(second, 32));
            } else {
                core.set_reg(rt, first);
                core.set_reg(rt2, second);
            }
        } else {
            write_mem(core, address, bytes, core.reg(rt));
            write_mem(core, address +% stride, bytes, core.reg(rt2));
        }
    }
    if (mode == 1) {
        core.set_reg_sp(rn, base +% offset);
    } else if (mode == 3) {
        core.set_reg_sp(rn, address);
    }
    return true;
}

fn load_store_exclusive(core: *Core, inst: u32) bool {
    const size: u32 = @as(u32, 1) << @as(u5, @intCast(inst >> 30));
    const o2 = (inst >> 23) & 1;
    const load = ((inst >> 22) & 1) != 0;
    const o1 = (inst >> 21) & 1;
    const rs = (inst >> 16) & 0x1F;
    const rt2 = (inst >> 10) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    const address = core.reg_sp(rn);
    if (o2 == 1 and o1 == 1) {
        return compare_and_swap(core, inst);
    }
    if (o2 == 1) {
        if (load) {
            core.set_reg(rt, read_mem(core, address, size));
        } else {
            write_mem(core, address, size, core.reg(rt));
            asm volatile ("mfence" ::: .{ .memory = true });
        }
        return true;
    }
    if (o1 == 1) {
        if (size < 4) {
            return false;
        }
        const bytes: u32 = if (size == 4) 4 else 8;
        if (load) {
            if (bytes == 4) {
                const first = read_mem(core, address, 4);
                const second = read_mem(core, address +% 4, 4);
                core.set_reg(rt, first);
                core.set_reg(rt2, second);
                core.exclusive_value = first | (second << 32);
            } else {
                const zero: [2]u64 = .{ 0, 0 };
                var old: [2]u64 = undefined;
                core.bus.cas_pair(address, &zero, &zero, &old);
                core.set_reg(rt, old[0]);
                core.set_reg(rt2, old[1]);
                core.exclusive_value = old[0];
                core.exclusive_value2 = old[1];
            }
            core.exclusive_address = address;
            core.exclusive_valid = true;
        } else {
            if (core.exclusive_valid and core.exclusive_address == address) {
                if (bytes == 4) {
                    const wanted = (core.reg(rt) & 0xFFFFFFFF) | (core.reg(rt2) << 32);
                    if (core.bus.cas(address, 8, core.exclusive_value, wanted) == core.exclusive_value) {
                        core.set_reg(rs, 0);
                    } else {
                        core.set_reg(rs, 1);
                    }
                } else {
                    const expected: [2]u64 = .{ core.exclusive_value, core.exclusive_value2 };
                    const wanted: [2]u64 = .{ core.reg(rt), core.reg(rt2) };
                    var old: [2]u64 = undefined;
                    core.bus.cas_pair(address, &expected, &wanted, &old);
                    if (old[0] == expected[0] and old[1] == expected[1]) {
                        core.set_reg(rs, 0);
                    } else {
                        core.set_reg(rs, 1);
                    }
                }
            } else {
                core.set_reg(rs, 1);
            }
            core.exclusive_valid = false;
        }
        return true;
    }
    if (load) {
        const value = read_mem(core, address, size);
        core.set_reg(rt, value);
        core.exclusive_address = address;
        core.exclusive_value = value;
        core.exclusive_valid = true;
    } else {
        if (core.exclusive_valid and core.exclusive_address == address) {
            const m: u64 = ones(size * 8);
            if (core.bus.cas(address, size, core.exclusive_value, core.reg(rt) & m) == core.exclusive_value) {
                core.set_reg(rs, 0);
            } else {
                core.set_reg(rs, 1);
            }
        } else {
            core.set_reg(rs, 1);
        }
        core.exclusive_valid = false;
    }
    return true;
}

fn load_literal(core: *Core, inst: u32) bool {
    const opc = inst >> 30;
    const v = ((inst >> 26) & 1) != 0;
    const rt = inst & 0x1F;
    const address = core.pc +% (sext((inst >> 5) & 0x7FFFF, 19) << 2);
    if (v) {
        if (opc == 3) {
            return false;
        }
        load_simd(core, address, 2 + opc, rt);
        return true;
    }
    switch (opc) {
        0 => core.set_reg(rt, read_mem(core, address, 4)),
        1 => core.set_reg(rt, read_mem(core, address, 8)),
        2 => core.set_reg(rt, sext(read_mem(core, address, 4), 32)),
        else => {},
    }
    return true;
}

fn load_store(core: *Core, inst: u32) bool {
    const kind = (inst >> 27) & 7;
    if (((inst >> 31) & 1) == 0 and ((inst >> 26) & 1) == 1 and (((inst >> 24) & 0x3F) == 0x0C or ((inst >> 24) & 0x3F) == 0x0D)) {
        return simd.load_store_structure(core, inst);
    }
    switch (kind) {
        7 => return load_store_register(core, inst),
        5 => return load_store_pair(core, inst),
        3 => {
            if (((inst >> 24) & 1) != 0) {
                return false;
            }
            return load_literal(core, inst);
        },
        1 => {
            if (((inst >> 26) & 1) != 0) {
                return false;
            }
            if (((inst >> 24) & 1) != 0) {
                return false;
            }
            return load_store_exclusive(core, inst);
        },
        else => return false,
    }
}

fn branch_group(core: *Core, inst: u32) bool {
    const top = (inst >> 26) & 0x3F;
    if (top == 0x05 or top == 0x25) {
        const target = core.pc +% (sext(inst & 0x3FFFFFF, 26) << 2);
        if (top == 0x25) {
            core.x[30] = core.pc +% 4;
        }
        core.next_pc = target;
        return true;
    }
    if (((inst >> 25) & 0x7F) == 0x2A and ((inst >> 4) & 1) == 0) {
        if (core.condition(inst & 0xF)) {
            core.next_pc = core.pc +% (sext((inst >> 5) & 0x7FFFF, 19) << 2);
        }
        return true;
    }
    if (((inst >> 25) & 0x3F) == 0x1A) {
        const is64 = (inst >> 31) != 0;
        const nonzero = ((inst >> 24) & 1) != 0;
        const value = core.reg(inst & 0x1F) & mask_of(is64);
        if ((value == 0) != nonzero) {
            core.next_pc = core.pc +% (sext((inst >> 5) & 0x7FFFF, 19) << 2);
        }
        return true;
    }
    if (((inst >> 25) & 0x3F) == 0x1B) {
        const bit = ((inst >> 31) << 5) | ((inst >> 19) & 0x1F);
        const nonzero = ((inst >> 24) & 1) != 0;
        const set = ((core.reg(inst & 0x1F) >> @as(u6, @intCast(bit))) & 1) != 0;
        if (set == nonzero) {
            core.next_pc = core.pc +% (sext((inst >> 5) & 0x3FFF, 14) << 2);
        }
        return true;
    }
    if (((inst >> 25) & 0x7F) == 0x6B) {
        const opc = (inst >> 21) & 0xF;
        const rn = (inst >> 5) & 0x1F;
        if (((inst >> 16) & 0x1F) != 0x1F or (inst & 0x1F) != 0) {
            return false;
        }
        const target = core.reg(rn);
        switch (opc) {
            0 => core.next_pc = target,
            1 => {
                core.x[30] = core.pc +% 4;
                core.next_pc = target;
            },
            2 => core.next_pc = target,
            else => return false,
        }
        return true;
    }
    if (((inst >> 24) & 0xFF) == 0xD4) {
        const opc = (inst >> 21) & 7;
        const imm = (inst >> 5) & 0xFFFF;
        const ll = inst & 3;
        if (opc == 0 and ll == 1) {
            core.bus.svc(core, imm);
            return true;
        }
        if (opc == 1 or opc == 2) {
            core.next_pc = core.pc;
            core.halted = true;
            return true;
        }
        return false;
    }
    if (((inst >> 22) & 0x3FF) == 0x354) {
        return system_instruction(core, inst);
    }
    return false;
}

fn system_instruction(core: *Core, inst: u32) bool {
    const load = ((inst >> 21) & 1) != 0;
    const op0 = (inst >> 19) & 3;
    const op1 = (inst >> 16) & 7;
    const crn = (inst >> 12) & 0xF;
    const crm = (inst >> 8) & 0xF;
    const op2 = (inst >> 5) & 7;
    const rt = inst & 0x1F;
    if (op0 == 0) {
        if (op1 == 3 and crn == 3) {
            if (op2 == 4 or op2 == 5) {
                asm volatile ("mfence" ::: .{ .memory = true });
            } else if (op2 == 2) {
                core.exclusive_valid = false;
            }
        }
        return true;
    }
    if (op0 == 1) {
        if (!load and op1 == 3 and crn == 7 and crm == 4 and op2 == 1) {
            const address = core.reg(rt) & ~@as(u64, 63);
            for (0..8) |i| {
                write_mem(core, address + i * 8, 8, 0);
            }
        }
        return true;
    }
    const key = (op0 << 14) | (op1 << 11) | (crn << 7) | (crm << 3) | op2;
    if (load) {
        var value: u64 = 0;
        switch (key) {
            (3 << 14) | (3 << 11) | (4 << 7) | (2 << 3) | 0 => value = core.nzcv(),
            (3 << 14) | (3 << 11) | (4 << 7) | (4 << 3) | 0 => value = core.fpcr,
            (3 << 14) | (3 << 11) | (4 << 7) | (4 << 3) | 1 => value = core.fpsr,
            (3 << 14) | (3 << 11) | (13 << 7) | (0 << 3) | 2 => value = core.tpidr_el0,
            (3 << 14) | (3 << 11) | (13 << 7) | (0 << 3) | 3 => value = core.tpidrro_el0,
            (3 << 14) | (3 << 11) | (14 << 7) | (0 << 3) | 2, (3 << 14) | (3 << 11) | (14 << 7) | (0 << 3) | 1 => value = core.counter >> 6,
            (3 << 14) | (3 << 11) | (14 << 7) | (0 << 3) | 0 => value = 19200000,
            (3 << 14) | (3 << 11) | (0 << 7) | (0 << 3) | 7 => value = 4,
            (3 << 14) | (3 << 11) | (0 << 7) | (0 << 3) | 1 => value = 0x8444C004,
            else => value = 0,
        }
        core.set_reg(rt, value);
    } else {
        const value = core.reg(rt);
        switch (key) {
            (3 << 14) | (3 << 11) | (4 << 7) | (2 << 3) | 0 => core.set_nzcv(@truncate(value)),
            (3 << 14) | (3 << 11) | (4 << 7) | (4 << 3) | 0 => core.fpcr = @truncate(value),
            (3 << 14) | (3 << 11) | (4 << 7) | (4 << 3) | 1 => core.fpsr = @truncate(value),
            (3 << 14) | (3 << 11) | (13 << 7) | (0 << 3) | 2 => core.tpidr_el0 = value,
            else => {},
        }
    }
    return true;
}

pub fn execute(core: *Core, inst: u32) bool {
    core.next_pc = core.pc +% 4;
    const group = (inst >> 25) & 0xF;
    var ok = false;
    if ((group & 0xE) == 0x8) {
        ok = data_processing_immediate(core, inst);
    } else if ((group & 0xE) == 0xA) {
        ok = branch_group(core, inst);
    } else if ((group & 5) == 4) {
        ok = load_store(core, inst);
    } else if ((group & 7) == 5) {
        ok = data_processing_register(core, inst);
    } else if ((group & 7) == 7) {
        ok = fp.execute(core, inst);
    }
    if (!ok) {
        core.undefined_instruction = true;
        core.halted = true;
        return false;
    }
    core.pc = core.next_pc;
    return true;
}

pub fn step(core: *Core) void {
    const inst: u32 = @truncate(core.bus.read(core.pc, 4));
    core.counter = core.counter +% 1;
    _ = execute(core, inst);
}

pub var ring: [8192]u64 = @splat(0);
pub var ring_n: usize = 0;
pub var ring_on: bool = false;
pub var bp_pc: u64 = 0;
pub var bp_hits: u32 = 0;
pub var bp_regs: [8]u64 = @splat(0);
pub var bp_lr: u64 = 0;
pub var bp_all: [16][6]u64 = @splat(@splat(0));

pub fn run(core: *Core, count: u64) u64 {
    if (jit.enabled) {
        return jit.run(core, count);
    }
    var executed: u64 = 0;
    for (0..count) |_| {
        if (core.halted) {
            break;
        }
        if (core.pc == bp_pc) {
            if (bp_hits < 16) {
                for (0..6) |i| {
                    bp_all[bp_hits][i] = core.x[i];
                }
            }
            bp_hits = bp_hits + 1;
            for (0..8) |i| {
                bp_regs[i] = core.x[i];
            }
            bp_lr = core.x[30];
        }
        if (ring_on) {
            ring[ring_n & 8191] = core.pc;
            ring_n = ring_n + 1;
        }
        step(core);
        executed = executed + 1;
    }
    return executed;
}
