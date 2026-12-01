const x = @import("x86emit.zig");
const native = @import("a64native.zig");
const simd = @import("a64simd.zig");

const Ctx = native.Ctx;
const qm = native.qm;
const ld = native.ld;
const st = native.st;

fn vec_load(c: *Ctx, xmm: u4, register: u32) void {
    c.e.movups_load(xmm, qm(register, 0));
}

fn vec_store(c: *Ctx, register: u32, xmm: u4, q: bool) void {
    if (!q) {
        c.e.sse_reg(0xF3, false, 0x7E, xmm, xmm);
    }
    c.e.movups_store(qm(register, 0), xmm);
}

fn simd_three_same(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const rm = (inst >> 16) & 0x1F;
    const opcode = (inst >> 11) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (opcode == 3) {
        vec_load(c, 0, rn);
        vec_load(c, 1, rm);
        var result: u4 = 0;
        if (!u) {
            switch (size) {
                0 => c.e.sse_reg(0x66, false, 0xDB, 0, 1),
                1 => {
                    c.e.sse_reg(0x66, false, 0xDF, 1, 0);
                    result = 1;
                },
                2 => c.e.sse_reg(0x66, false, 0xEB, 0, 1),
                else => {
                    c.e.sse_reg(0x66, false, 0x76, 2, 2);
                    c.e.sse_reg(0x66, false, 0xEF, 1, 2);
                    c.e.sse_reg(0x66, false, 0xEB, 0, 1);
                },
            }
        } else {
            switch (size) {
                0 => c.e.sse_reg(0x66, false, 0xEF, 0, 1),
                1 => {
                    vec_load(c, 2, rd);
                    c.e.sse_reg(0x66, false, 0xDB, 0, 2);
                    c.e.sse_reg(0x66, false, 0xDF, 2, 1);
                    c.e.sse_reg(0x66, false, 0xEB, 0, 2);
                },
                2 => {
                    vec_load(c, 2, rd);
                    c.e.sse_reg(0x66, false, 0xDB, 0, 1);
                    c.e.sse_reg(0x66, false, 0xDF, 1, 2);
                    c.e.sse_reg(0x66, false, 0xEB, 0, 1);
                },
                else => {
                    vec_load(c, 2, rd);
                    c.e.movups_load(3, qm(rm, 0));
                    c.e.sse_reg(0x66, false, 0xDF, 3, 0);
                    c.e.sse_reg(0x66, false, 0xDB, 1, 2);
                    c.e.sse_reg(0x66, false, 0xEB, 3, 1);
                    result = 3;
                },
            }
        }
        vec_store(c, rd, result, q);
        return true;
    }
    if (opcode >= 0x18) {
        const double = (size & 1) != 0;
        if (double and !q) {
            return false;
        }
        const high = (size >> 1) != 0;
        const prefix: u8 = if (double) 0x66 else 0;
        var sse: u8 = 0;
        if (opcode == 0x1A and !u) {
            sse = if (high) 0x5C else 0x58;
        } else if (opcode == 0x1B and u) {
            sse = 0x59;
        } else if (opcode == 0x1F and u and !high) {
            sse = 0x5E;
        } else if (opcode == 0x19 and !u) {
            vec_load(c, 0, rn);
            vec_load(c, 1, rm);
            vec_load(c, 2, rd);
            c.e.vfma231(double, high, 2, 0, 1);
            vec_store(c, rd, 2, q);
            return true;
        } else {
            return three_extra(c);
        }
        vec_load(c, 0, rn);
        vec_load(c, 1, rm);
        c.e.sse_reg(prefix, false, sse, 0, 1);
        vec_store(c, rd, 0, q);
        return true;
    }
    if (opcode == 0x10) {
        const sse_add = [4]u8{ 0xFC, 0xFD, 0xFE, 0xD4 };
        const sse_sub = [4]u8{ 0xF8, 0xF9, 0xFA, 0xFB };
        if (size == 3 and !q) {
            return false;
        }
        vec_load(c, 0, rn);
        vec_load(c, 1, rm);
        c.e.sse_reg(0x66, false, if (u) sse_sub[size] else sse_add[size], 0, 1);
        vec_store(c, rd, 0, q);
        return true;
    }
    return three_extra(c);
}

fn simd_copy(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const op = (inst >> 29) & 1;
    const imm5 = (inst >> 16) & 0x1F;
    const imm4 = (inst >> 11) & 0xF;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (imm5 == 0) {
        return false;
    }
    const size: u32 = @ctz(imm5);
    if (size > 3) {
        return false;
    }
    const bytes: u32 = @as(u32, 1) << @intCast(size);
    const index = imm5 >> @intCast(size + 1);
    const lane_offset: i32 = @intCast(index * bytes);
    if (op == 1) {
        const source_offset: i32 = @intCast((imm4 >> @intCast(size)) * bytes);
        c.e.load(bytes, x.RAX, qm(rn, source_offset));
        c.e.store(bytes, qm(rd, lane_offset), x.RAX);
        return true;
    }
    switch (imm4) {
        3 => {
            ld(c, x.RAX, rn, true);
            c.e.store(bytes, qm(rd, lane_offset), x.RAX);
            return true;
        },
        7 => {
            c.e.load(bytes, x.RAX, qm(rn, lane_offset));
            st(c, rd, x.RAX);
            return true;
        },
        5 => {
            c.e.load_signed(bytes, true, x.RAX, qm(rn, lane_offset));
            if (!q) {
                c.e.mov_rr(false, x.RAX, x.RAX);
            }
            st(c, rd, x.RAX);
            return true;
        },
        0, 1 => {
            if (imm4 == 0) {
                c.e.load(bytes, x.RAX, qm(rn, lane_offset));
            } else {
                ld(c, x.RAX, rn, true);
            }
            switch (size) {
                0 => {
                    c.e.movq_to_xmm(false, 0, x.RAX);
                    c.e.sse_reg(0x66, false, 0x60, 0, 0);
                    c.e.sse_reg_imm(0xF2, 0x70, 0, 0, 0);
                    c.e.sse_reg_imm(0x66, 0x70, 0, 0, 0);
                },
                1 => {
                    c.e.movq_to_xmm(false, 0, x.RAX);
                    c.e.sse_reg_imm(0xF2, 0x70, 0, 0, 0);
                    c.e.sse_reg_imm(0x66, 0x70, 0, 0, 0);
                },
                2 => {
                    c.e.movq_to_xmm(false, 0, x.RAX);
                    c.e.sse_reg_imm(0x66, 0x70, 0, 0, 0);
                },
                else => {
                    if (!q) {
                        return false;
                    }
                    c.e.movq_to_xmm(true, 0, x.RAX);
                    c.e.sse_reg(0x66, false, 0x6C, 0, 0);
                },
            }
            vec_store(c, rd, 0, q);
            return true;
        },
        else => return false,
    }
}

fn simd_table(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const rm = (inst >> 16) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (((inst >> 13) & 3) != 0 or ((inst >> 12) & 1) != 0) {
        return false;
    }
    vec_load(c, 0, rn);
    vec_load(c, 1, rm);
    c.e.mov_ri(x.RAX, 0x7070707070707070);
    c.e.movq_to_xmm(true, 2, x.RAX);
    c.e.sse_reg(0x66, false, 0x6C, 2, 2);
    c.e.sse_reg(0x66, false, 0xDC, 1, 2);
    c.e.sse38_reg(0x66, 0x00, 0, 1);
    vec_store(c, rd, 0, q);
    return true;
}

fn splat(c: *Ctx, xmm: u4, value: u64) void {
    c.e.mov_ri(x.RAX, value);
    c.e.movq_to_xmm(true, xmm, x.RAX);
    c.e.sse_reg(0x66, false, 0x6C, xmm, xmm);
}

fn sse66(c: *Ctx, code: u16, dst: u4, src: u4) void {
    if ((code >> 8) == 0x38) {
        c.e.sse38_reg(0x66, @truncate(code), dst, src);
    } else {
        c.e.sse_reg(0x66, false, @truncate(code), dst, src);
    }
}

fn pairwise(c: *Ctx, code: u16, q: bool, rn: u32, rm: u32, rd: u32) void {
    vec_load(c, 0, rn);
    vec_load(c, 1, rm);
    if (q) {
        c.e.sse_reg(0, false, 0x28, 2, 0);
        c.e.sse_reg_imm(0, 0xC6, 2, 1, 0x88);
        c.e.sse_reg_imm(0, 0xC6, 0, 1, 0xDD);
    } else {
        c.e.sse_reg(0x66, false, 0x6C, 0, 1);
        c.e.sse_reg(0, false, 0x28, 2, 0);
        c.e.sse_reg_imm(0, 0xC6, 2, 2, 0x88);
        c.e.sse_reg_imm(0, 0xC6, 0, 0, 0xDD);
    }
    sse66(c, code, 2, 0);
    vec_store(c, rd, 2, q);
}

fn three_extra(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const rm = (inst >> 16) & 0x1F;
    const opcode = (inst >> 11) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (opcode >= 0x18) {
        const double = (size & 1) != 0;
        const high = (size >> 1) != 0;
        if (double and !q) {
            return false;
        }
        const prefix: u8 = if (double) 0x66 else 0;
        if (opcode == 0x1E and !u) {
            vec_load(c, 0, rn);
            vec_load(c, 1, rm);
            c.e.sse_reg(0, false, 0x28, 2, 0);
            c.e.sse_reg(0, false, 0x28, 3, 0);
            c.e.sse_reg(prefix, false, if (high) 0x5D else 0x5F, 0, 1);
            c.e.sse_reg_imm(prefix, 0xC2, 3, 1, 0);
            c.e.sse_reg(prefix, false, if (high) 0x56 else 0x54, 2, 1);
            c.e.sse_reg(prefix, false, 0x54, 2, 3);
            c.e.sse_reg(prefix, false, 0x55, 3, 0);
            c.e.sse_reg(prefix, false, 0x56, 3, 2);
            vec_store(c, rd, 3, q);
            return true;
        }
        if (opcode == 0x1C and !high and !u) {
            vec_load(c, 0, rn);
            vec_load(c, 1, rm);
            c.e.sse_reg_imm(prefix, 0xC2, 0, 1, 0);
            vec_store(c, rd, 0, q);
            return true;
        }
        if (opcode == 0x1C and u) {
            vec_load(c, 0, rn);
            vec_load(c, 1, rm);
            c.e.sse_reg_imm(prefix, 0xC2, 1, 0, if (high) 1 else 2);
            vec_store(c, rd, 1, q);
            return true;
        }
        return false;
    }
    if (size == 3 and opcode != 0x06 and opcode != 0x11 and !q) {
        return false;
    }
    if ((opcode == 0x14 or opcode == 0x15) and size == 2) {
        const codes = [4]u16{ 0x383D, 0x383F, 0x3839, 0x383B };
        pairwise(c, codes[(opcode - 0x14) * 2 + @intFromBool(u)], q, rn, rm, rd);
        return true;
    }
    if (opcode == 0x17 and !u and size == 2) {
        pairwise(c, 0xFE, q, rn, rm, rd);
        return true;
    }
    var code: u16 = 0;
    if (opcode == 0x06 and !u) {
        const codes = [4]u16{ 0x64, 0x65, 0x66, 0x3837 };
        code = codes[size];
    } else if (opcode == 0x11 and u) {
        const codes = [4]u16{ 0x74, 0x75, 0x76, 0x3829 };
        code = codes[size];
    } else if (opcode == 0x0C and size != 3) {
        const codes = [6]u16{ 0x383C, 0xEE, 0x383D, 0xDE, 0x383E, 0x383F };
        code = codes[size + (if (u) @as(u32, 3) else 0)];
    } else if (opcode == 0x0D and size != 3) {
        const codes = [6]u16{ 0x3838, 0xEA, 0x3839, 0xDA, 0x383A, 0x383B };
        code = codes[size + (if (u) @as(u32, 3) else 0)];
    } else if ((opcode == 0x13 and !u) or opcode == 0x12) {
        if (size == 1 or size == 2) {
            const multiply: u16 = if (size == 1) 0xD5 else 0x3840;
            vec_load(c, 0, rn);
            vec_load(c, 1, rm);
            sse66(c, multiply, 0, 1);
            if (opcode == 0x12) {
                vec_load(c, 2, rd);
                if (u) {
                    sse66(c, if (size == 1) 0xF9 else 0xFA, 2, 0);
                    vec_store(c, rd, 2, q);
                    return true;
                }
                sse66(c, if (size == 1) 0xFD else 0xFE, 0, 2);
            }
            vec_store(c, rd, 0, q);
            return true;
        }
        return false;
    } else {
        return false;
    }
    vec_load(c, 0, rn);
    vec_load(c, 1, rm);
    sse66(c, code, 0, 1);
    vec_store(c, rd, 0, q);
    return true;
}

fn simd_misc(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const size = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const double = (size & 1) != 0;
    const high = (size >> 1) != 0;
    const prefix: u8 = if (double) 0x66 else 0;
    if (opcode == 0x00 and !u and size == 2) {
        vec_load(c, 0, rn);
        c.e.sse_reg_imm(0x66, 0x70, 0, 0, 0xB1);
        vec_store(c, rd, 0, q);
        return true;
    }
    if (opcode == 0x05 and u and size == 0) {
        vec_load(c, 0, rn);
        c.e.sse_reg(0x66, false, 0x76, 1, 1);
        c.e.sse_reg(0x66, false, 0xEF, 0, 1);
        vec_store(c, rd, 0, q);
        return true;
    }
    if (opcode == 0x12 and !u and size < 3) {
        const masks = [3]u64{ 0x0E0C0A0806040200, 0x0D0C090805040100, 0x0B0A090803020100 };
        vec_load(c, 0, rn);
        c.e.mov_ri(x.RAX, masks[size]);
        c.e.movq_to_xmm(true, 1, x.RAX);
        c.e.sse38_reg(0x66, 0x00, 0, 1);
        if (q) {
            c.e.sse_mem(0xF3, 0x7E, 1, qm(rd, 0));
            c.e.sse_reg(0x66, false, 0x6C, 1, 0);
            vec_store(c, rd, 1, true);
        } else {
            vec_store(c, rd, 0, false);
        }
        return true;
    }
    if (!high and !double and !u and opcode == 0x1D) {
        vec_load(c, 0, rn);
        c.e.sse_reg(0, false, 0x5B, 0, 0);
        vec_store(c, rd, 0, q);
        return true;
    }
    if (high and !double and !u and opcode == 0x1B) {
        vec_load(c, 0, rn);
        c.e.sse_reg(0xF3, false, 0x5B, 1, 0);
        splat(c, 2, 0x8000000080000000);
        c.e.sse_reg(0x66, false, 0x76, 2, 1);
        c.e.sse_reg_imm(0x66, 0x72, 4, 0, 31);
        c.e.sse_reg(0x66, false, 0xDF, 0, 2);
        c.e.sse_reg(0x66, false, 0xEF, 1, 0);
        vec_store(c, rd, 1, q);
        return true;
    }
    if (!high or (double and !q)) {
        return false;
    }
    if (opcode == 0x0F) {
        vec_load(c, 0, rn);
        const pattern: u64 = if (double) (if (u) 0x8000000000000000 else 0x7FFFFFFFFFFFFFFF) else (if (u) 0x8000000080000000 else 0x7FFFFFFF7FFFFFFF);
        splat(c, 1, pattern);
        c.e.sse_reg(prefix, false, if (u) 0x57 else 0x54, 0, 1);
        vec_store(c, rd, 0, q);
        return true;
    }
    if (opcode == 0x1F and u) {
        vec_load(c, 0, rn);
        c.e.sse_reg(prefix, false, 0x51, 0, 0);
        vec_store(c, rd, 0, q);
        return true;
    }
    if (opcode >= 0x0C and opcode <= 0x0E and !(opcode == 0x0E and u)) {
        vec_load(c, 0, rn);
        c.e.sse_reg(0x66, false, 0xEF, 1, 1);
        if (opcode == 0x0C) {
            c.e.sse_reg_imm(prefix, 0xC2, 1, 0, if (u) 2 else 1);
            vec_store(c, rd, 1, q);
            return true;
        }
        const predicate: u8 = if (opcode == 0x0D and !u) 0 else if (opcode == 0x0D) 2 else 1;
        c.e.sse_reg_imm(prefix, 0xC2, 0, 1, predicate);
        vec_store(c, rd, 0, q);
        return true;
    }
    return false;
}

fn simd_extract(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const rm = (inst >> 16) & 0x1F;
    const imm: u8 = @intCast((inst >> 11) & 0xF);
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (!q and imm >= 8) {
        return false;
    }
    if (q) {
        vec_load(c, 0, rm);
        vec_load(c, 1, rn);
        c.e.sse3a_reg_imm(0x66, 0x0F, 0, 1, imm);
        vec_store(c, rd, 0, true);
        return true;
    }
    vec_load(c, 0, rn);
    vec_load(c, 1, rm);
    c.e.sse_reg(0x66, false, 0x6C, 0, 1);
    c.e.sse_reg_imm(0x66, 0x73, 3, 0, imm);
    vec_store(c, rd, 0, false);
    return true;
}

fn simd_permute(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const size = (inst >> 22) & 3;
    const rm = (inst >> 16) & 0x1F;
    const opcode = (inst >> 12) & 7;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (!q or opcode == 0 or opcode == 4) {
        return false;
    }
    const zip = opcode == 3 or opcode == 7;
    const second = opcode >= 4;
    if (!zip and size < 2) {
        return false;
    }
    vec_load(c, 0, rn);
    vec_load(c, 1, rm);
    if (zip or size == 3) {
        const base: u8 = if (second) 0x68 else 0x60;
        c.e.sse_reg(0x66, false, if (size == 3) (if (second) 0x6D else 0x6C) else base + @as(u8, @intCast(size)), 0, 1);
    } else {
        c.e.sse_reg_imm(0, 0xC6, 0, 1, if (second) 0xDD else 0x88);
        if (opcode == 2 or opcode == 6) {
            c.e.sse_reg_imm(0x66, 0x70, 0, 0, 0xD8);
        }
    }
    vec_store(c, rd, 0, true);
    return true;
}

fn simd_immediate(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const op = (inst >> 29) & 1;
    const cmode = (inst >> 12) & 0xF;
    const rd = inst & 0x1F;
    const imm = if (simd.expand_immediate(inst)) |value| value else return false;
    const logical = (cmode < 12) and ((cmode & 1) == 1);
    if (logical) {
        vec_load(c, 0, rd);
        splat(c, 1, imm);
        if (op == 0) {
            c.e.sse_reg(0x66, false, 0xEB, 0, 1);
        } else {
            c.e.sse_reg(0x66, false, 0xDF, 1, 0);
            c.e.sse_reg(0, false, 0x28, 0, 1);
        }
        vec_store(c, rd, 0, q);
        return true;
    }
    const value: u64 = if (op == 1 and cmode < 14) ~imm else imm;
    c.e.mov_ri(x.RAX, value);
    c.e.store(8, qm(rd, 0), x.RAX);
    if (q) {
        c.e.store(8, qm(rd, 8), x.RAX);
    } else {
        c.e.store_imm32(qm(rd, 8), 0);
    }
    return true;
}

fn simd_shift(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const u = ((inst >> 29) & 1) != 0;
    const immh = (inst >> 19) & 0xF;
    const immhb = (inst >> 16) & 0x7F;
    const opcode = (inst >> 11) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    const log: u32 = if (immh >= 8) 6 else if (immh >= 4) 5 else if (immh >= 2) 4 else 3;
    if (log == 3 or (log == 6 and !q)) {
        return false;
    }
    const esize = @as(u32, 1) << @intCast(log);
    const group: u8 = if (log == 4) 0x71 else if (log == 5) 0x72 else 0x73;
    if (opcode == 0x0A and !u) {
        vec_load(c, 0, rn);
        c.e.sse_reg_imm(0x66, group, 6, 0, @intCast(immhb - esize));
        vec_store(c, rd, 0, q);
        return true;
    }
    if ((opcode != 0x00 and opcode != 0x02) or (!u and log == 6)) {
        return false;
    }
    vec_load(c, 0, rn);
    c.e.sse_reg_imm(0x66, group, if (u) 2 else 4, 0, @intCast(2 * esize - immhb));
    if (opcode == 0x02) {
        vec_load(c, 1, rd);
        c.e.sse_reg(0x66, false, if (log == 4) 0xFD else if (log == 5) 0xFE else 0xD4, 0, 1);
    }
    vec_store(c, rd, 0, q);
    return true;
}

fn simd_indexed(c: *Ctx) bool {
    const inst = c.inst;
    const q = ((inst >> 30) & 1) != 0;
    const size = (inst >> 22) & 3;
    const opcode = (inst >> 12) & 0xF;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (((inst >> 29) & 1) != 0 or size < 2 or (opcode != 1 and opcode != 5 and opcode != 9)) {
        return false;
    }
    const double = size == 3;
    if (double and (!q or ((inst >> 21) & 1) != 0)) {
        return false;
    }
    const rm = (((inst >> 20) & 1) << 4) | ((inst >> 16) & 0xF);
    const lane = if (double) (inst >> 11) & 1 else (((inst >> 11) & 1) << 1) | ((inst >> 21) & 1);
    const prefix: u8 = if (double) 0x66 else 0;
    vec_load(c, 0, rn);
    vec_load(c, 1, rm);
    c.e.sse_reg_imm(0x66, 0x70, 1, 1, if (double) (if (lane == 0) 0x44 else 0xEE) else @intCast(lane * 0x55));
    if (opcode == 9) {
        c.e.sse_reg(prefix, false, 0x59, 0, 1);
        vec_store(c, rd, 0, q);
        return true;
    }
    vec_load(c, 2, rd);
    c.e.vfma231(double, opcode == 5, 2, 0, 1);
    vec_store(c, rd, 2, q);
    return true;
}

pub fn load_store_structure(c: *Ctx) bool {
    const inst = c.inst;
    if (c.stub_count + 2 > native.STUB_LIMIT) {
        return false;
    }
    const q = ((inst >> 30) & 1) != 0;
    const post = ((inst >> 23) & 1) != 0;
    const load = ((inst >> 22) & 1) != 0;
    const rm = (inst >> 16) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    const multiple = ((inst >> 24) & 0x3F) == 0x0C;
    var count: u32 = 1;
    var each: u32 = if (q) 16 else 8;
    if (multiple) {
        if (((inst >> 21) & 1) != 0) {
            return false;
        }
        switch ((inst >> 12) & 0xF) {
            7 => count = 1,
            10 => count = 2,
            6 => count = 3,
            2 => count = 4,
            else => return false,
        }
    } else {
        if (!load or ((inst >> 21) & 1) != 0 or ((inst >> 13) & 7) != 6 or ((inst >> 12) & 1) != 0) {
            return false;
        }
        each = @as(u32, 1) << @intCast((inst >> 10) & 3);
    }
    native.ld_sp(c, x.RAX, rn, true);
    native.emit_fast(c);
    if (!multiple) {
        c.e.load(each, x.RCX, native.host_at(0));
        const size = (inst >> 10) & 3;
        c.e.movq_to_xmm(size == 3, 0, x.RCX);
        if (size == 0) {
            c.e.sse_reg(0x66, false, 0x60, 0, 0);
        }
        if (size <= 1) {
            c.e.sse_reg(0x66, false, 0x61, 0, 0);
        }
        if (size == 3) {
            c.e.sse_reg(0x66, false, 0x6C, 0, 0);
        } else {
            c.e.sse_reg_imm(0x66, 0x70, 0, 0, 0);
        }
        vec_store(c, rt, 0, q);
    } else {
        for (0..count) |i| {
            const register = (rt + @as(u32, @intCast(i))) & 0x1F;
            const offset: i32 = @intCast(i * each);
            if (load and q) {
                c.e.movups_load(0, native.host_at(offset));
                c.e.movups_store(qm(register, 0), 0);
            } else if (load) {
                c.e.load(8, x.RCX, native.host_at(offset));
                c.e.store(8, qm(register, 0), x.RCX);
                c.e.store_imm32(qm(register, 8), 0);
            } else if (q) {
                c.e.movups_load(0, qm(register, 0));
                c.e.movups_store(native.host_at(offset), 0);
            } else {
                c.e.load(8, x.RCX, qm(register, 0));
                c.e.store(8, native.host_at(offset), x.RCX);
            }
        }
    }
    if (post) {
        if (rm == 31) {
            c.e.alu_ri(x.ADD, true, x.RAX, @intCast(count * each));
        } else {
            ld(c, x.RCX, rm, true);
            c.e.alu_rr(x.ADD, true, x.RAX, x.RCX);
        }
        native.st_sp(c, rn, x.RAX);
    }
    return true;
}

pub fn emit(c: *Ctx) bool {
    const inst = c.inst;
    if (((inst >> 31) & 1) != 0) {
        return false;
    }
    const top = (inst >> 24) & 0x1F;
    if (top == 0x0F) {
        if (((inst >> 10) & 1) == 0) {
            return simd_indexed(c);
        }
        if (((inst >> 23) & 1) != 0) {
            return false;
        }
        if (((inst >> 19) & 0xF) != 0) {
            return simd_shift(c);
        }
        if (((inst >> 11) & 1) == 0) {
            return simd_immediate(c);
        }
        return false;
    }
    if (top != 0x0E) {
        return false;
    }
    if (((inst >> 21) & 0xFF) == 0x70 and ((inst >> 15) & 1) == 0 and ((inst >> 10) & 1) == 1) {
        return simd_copy(c);
    }
    if (((inst >> 21) & 1) == 1 and ((inst >> 10) & 1) == 1) {
        return simd_three_same(c);
    }
    if (((inst >> 21) & 1) == 1 and ((inst >> 17) & 0xF) == 0 and ((inst >> 10) & 3) == 2) {
        return simd_misc(c);
    }
    const u = ((inst >> 29) & 1) != 0;
    if (((inst >> 21) & 1) == 0 and ((inst >> 15) & 1) == 0) {
        if (!u and ((inst >> 10) & 3) == 0) {
            return simd_table(c);
        }
        if (!u and ((inst >> 10) & 3) == 2) {
            return simd_permute(c);
        }
        if (u and ((inst >> 22) & 3) == 0 and ((inst >> 10) & 1) == 0) {
            return simd_extract(c);
        }
    }
    return false;
}
