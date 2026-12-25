const std = @import("std");
const state = @import("state.zig");

pub const EAX: i64 = 0;
pub const ECX: i64 = 1;
pub const EDX: i64 = 2;
pub const EBX: i64 = 3;
pub const ESP: i64 = 4;
pub const EBP: i64 = 5;
pub const ESI: i64 = 6;
pub const EDI: i64 = 7;
pub const HOST_REGS: i64 = 8;
pub const HOST_TEMPREG: i64 = 15;
pub const ARG1_REG: i64 = 7;
pub const ARG2_REG: i64 = 6;
pub const ARG3_REG: i64 = 2;
pub const HIREG: i64 = 32;
pub const LOREG: i64 = 33;
pub const FSREG: i64 = 34;
pub const CSREG: i64 = 35;
pub const CCREG: i64 = 36;
pub const INVCP: i64 = 37;
pub const MMREG: i64 = 38;
pub const ROREG: i64 = 39;
const CP0_STATUS_REG: i64 = 12;

pub var out: i64 = 0;
pub const const_zero: u32 = 0;
pub const const_one: u32 = 1;

pub fn zero_address() i64 {
    return address(&const_zero);
}

fn address(pointer: *const anyopaque) i64 {
    return @intCast(@intFromPtr(pointer));
}

fn output_byte(byte: i64) void {
    const target: *u8 = @ptrFromInt(@as(usize, @intCast(out)));
    target.* = @truncate(@as(u64, @bitCast(byte)));
    out = out + 1;
}

fn output_modrm(mod: i64, rm: i64, ext: i64) void {
    const fields = [_]i64{ mod & 0xFF, rm & 0xFF, ext & 0xFF };
    std.debug.assert(fields[0] < 4 and fields[1] < 8 and fields[2] < 8);
    output_byte((fields[0] << 6) | (fields[2] << 3) | fields[1]);
}

fn output_sib(scale: i64, index: i64, base: i64) void {
    const fields = [_]i64{ scale & 0xFF, index & 0xFF, base & 0xFF };
    std.debug.assert(fields[0] < 4 and fields[1] < 8 and fields[2] < 8);
    output_byte((fields[0] << 6) | (fields[1] << 3) | fields[2]);
}

fn output_rex(w: i64, r: i64, x: i64, b: i64) void {
    const fields = [_]i64{ w & 0xFF, r & 0xFF, x & 0xFF, b & 0xFF };
    std.debug.assert(fields[0] < 2 and fields[1] < 2 and fields[2] < 2 and fields[3] < 2);
    output_byte(0x40 | (fields[0] << 3) | (fields[1] << 2) | (fields[2] << 1) | fields[3]);
}

fn output_w32(word: i64) void {
    const target: *align(1) u32 = @ptrFromInt(@as(usize, @intCast(out)));
    target.* = @truncate(@as(u64, @bitCast(word)));
    out = out + 4;
}

fn output_w64(dword: i64) void {
    const target: *align(1) u64 = @ptrFromInt(@as(usize, @intCast(out)));
    target.* = @bitCast(dword);
    out = out + 8;
}

pub fn emit_mov(rs: i64, rt: i64) void {
    if (rs >= 8 or rt >= 8) {
        output_rex(0, rs >> 3, 0, rt >> 3);
    }
    output_byte(0x89);
    output_modrm(3, rt & 7, rs & 7);
}

pub fn emit_mov64(rs: i64, rt: i64) void {
    output_rex(1, 0, 0, rt >> 3);
    output_byte(0x89);
    output_modrm(3, rt & 7, rs);
}

pub fn emit_add(rs1: i64, rs2: i64, rt: i64) void {
    if (rs1 == rt) {
        output_byte(0x01);
        output_modrm(3, rs1, rs2);
    } else if (rs2 == rt) {
        output_byte(0x01);
        output_modrm(3, rs2, rs1);
    } else {
        output_byte(0x89);
        output_modrm(3, rt, rs1);
        output_byte(0x01);
        output_modrm(3, rt, rs2);
    }
}

pub fn emit_adc(rs1: i64, rs2: i64, rt: i64) void {
    if (rs1 == rt) {
        output_byte(0x11);
        output_modrm(3, rs1, rs2);
    } else if (rs2 == rt) {
        output_byte(0x11);
        output_modrm(3, rs2, rs1);
    } else {
        output_byte(0x89);
        output_modrm(3, rt, rs1);
        output_byte(0x11);
        output_modrm(3, rt, rs2);
    }
}

pub fn emit_adds(rs1: i64, rs2: i64, rt: i64) void {
    emit_add(rs1, rs2, rt);
}

pub fn emit_lea8(rs1: i64, rt: i64) void {
    output_byte(0x8D);
    output_modrm(0, 4, rt);
    output_sib(3, rs1, 5);
    output_w32(0);
}

pub fn emit_lea_rip(addr: i64, hr: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    if (addr == address(&state.hot.memory_map)) {}
    if (addr == address(&state.invalid_code)) {}
    output_rex(1, hr >> 3, 0, 0);
    output_byte(0x8D);
    output_modrm(0, 5, hr & 7);
    output_w32(addr - out - 4);
}

pub fn emit_neg(rs: i64, rt: i64) void {
    if (rs != rt) {
        emit_mov(rs, rt);
    }
    output_byte(0xF7);
    output_modrm(3, rt, 3);
}

pub fn emit_negs(rs: i64, rt: i64) void {
    emit_neg(rs, rt);
}

pub fn emit_sub(rs1: i64, rs2: i64, rt: i64) void {
    if (rs1 == rt) {
        output_byte(0x29);
        output_modrm(3, rs1, rs2);
    } else if (rs2 == rt) {
        emit_neg(rs2, rs2);
        emit_add(rs2, rs1, rs2);
    } else {
        emit_mov(rs1, rt);
        emit_sub(rt, rs2, rt);
    }
}

pub fn emit_subs(rs1: i64, rs2: i64, rt: i64) void {
    emit_sub(rs1, rs2, rt);
}

pub fn emit_zeroreg(rt: i64) void {
    output_byte(0x31);
    output_modrm(3, rt, rt);
}

pub fn emit_loadreg(r: i64, hr: i64) void {
    if ((r & 63) == 0) {
        emit_zeroreg(hr);
    } else if (r == MMREG) {
        emit_lea_rip(address(&state.hot.memory_map), hr);
    } else if (r == INVCP) {
        emit_lea_rip(address(&state.invalid_code), hr);
    } else if (r == ROREG) {
        const addr: i64 = address(&state.hot.ram_offset);
        std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
        output_rex(1, hr >> 3, 0, 0);
        output_byte(0x8B);
        output_modrm(0, 5, hr & 7);
        output_w32(addr - out - 4);
    } else {
        var addr: i64 = (address(&state.hot.regs)) + ((r & 63) << 3) + ((r & 64) >> 4);
        if ((r & 63) == HIREG) {
            addr = address(&state.hot.hi) + ((r & 64) >> 4);
        }
        if ((r & 63) == LOREG) {
            addr = address(&state.hot.lo) + ((r & 64) >> 4);
        }
        if (r == CCREG) {
            addr = address(&state.hot.cycle_count);
        }
        if (r == CSREG) {
            addr = address(&state.hot.cp0_regs[@intCast(CP0_STATUS_REG)]);
        }
        if (r == FSREG) {
            addr = address(&state.hot.cp1_fcr31);
        }
        std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
        if (hr >= 8) {
            output_rex(0, hr >> 3, 0, 0);
        }
        output_byte(0x8B);
        output_modrm(0, 5, hr & 7);
        output_w32(addr - out - 4);
    }
}

pub fn emit_storereg(r: i64, hr: i64) void {
    var addr: i64 = (address(&state.hot.regs)) + ((r & 63) << 3) + ((r & 64) >> 4);
    if ((r & 63) == HIREG) {
        addr = address(&state.hot.hi) + ((r & 64) >> 4);
    }
    if ((r & 63) == LOREG) {
        addr = address(&state.hot.lo) + ((r & 64) >> 4);
    }
    if (r == CCREG) {
        addr = address(&state.hot.cycle_count);
    }
    if (r == FSREG) {
        addr = address(&state.hot.cp1_fcr31);
    }
    std.debug.assert((r & 63) != CSREG);
    std.debug.assert((r & 63) != 0);
    std.debug.assert((r & 63) <= CCREG);
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    if (hr >= 8) {
        output_rex(0, hr >> 3, 0, 0);
    }
    output_byte(0x89);
    output_modrm(0, 5, hr & 7);
    output_w32(addr - out - 4);
}

pub fn emit_test(rs: i64, rt: i64) void {
    output_byte(0x85);
    output_modrm(3, rs, rt);
}

pub fn emit_test64(rs: i64, rt: i64) void {
    std.debug.assert(rs < 8 and rt < 8);
    output_rex(1, 0, 0, 0);
    output_byte(0x85);
    output_modrm(3, rs, rt);
}

pub fn emit_testimm(rs: i64, imm: i64) void {
    if (imm < 128 and imm >= -128 and rs < 4) {
        output_byte(0xF6);
        output_modrm(3, rs, 0);
        output_byte(imm);
    } else {
        output_byte(0xF7);
        output_modrm(3, rs, 0);
        output_w32(imm);
    }
}

pub fn emit_not(rs: i64, rt: i64) void {
    if (rs != rt) {
        emit_mov(rs, rt);
    }
    output_byte(0xF7);
    output_modrm(3, rt, 2);
}

pub fn emit_and(rs1: i64, rs2: i64, rt: i64) void {
    std.debug.assert(rs1 < 8);
    std.debug.assert(rs2 < 8);
    std.debug.assert(rt < 8);
    if (rs1 == rt) {
        output_byte(0x21);
        output_modrm(3, rs1, rs2);
    } else if (rs2 == rt) {
        output_byte(0x21);
        output_modrm(3, rs2, rs1);
    } else {
        emit_mov(rs1, rt);
        emit_and(rt, rs2, rt);
    }
}

pub fn emit_or(rs1: i64, rs2: i64, rt: i64) void {
    std.debug.assert(rs1 < 8);
    std.debug.assert(rs2 < 8);
    std.debug.assert(rt < 8);
    if (rs1 == rt) {
        output_byte(0x09);
        output_modrm(3, rs1, rs2);
    } else if (rs2 == rt) {
        output_byte(0x09);
        output_modrm(3, rs2, rs1);
    } else {
        emit_mov(rs1, rt);
        emit_or(rt, rs2, rt);
    }
}

pub fn emit_or_and_set_flags(rs1: i64, rs2: i64, rt: i64) void {
    emit_or(rs1, rs2, rt);
}

pub fn emit_xor(rs1: i64, rs2: i64, rt: i64) void {
    std.debug.assert(rs1 < 8);
    std.debug.assert(rs2 < 8);
    std.debug.assert(rt < 8);
    if (rs1 == rt) {
        output_byte(0x31);
        output_modrm(3, rs1, rs2);
    } else if (rs2 == rt) {
        output_byte(0x31);
        output_modrm(3, rs2, rs1);
    } else {
        emit_mov(rs1, rt);
        emit_xor(rt, rs2, rt);
    }
}

pub fn emit_movimm(imm: i64, rt: i64) void {
    std.debug.assert(rt < 16);
    if (rt >= 8) {
        output_rex(0, 0, 0, 1);
    }
    output_byte(0xB8 + (rt & 7));
    output_w32(imm);
}

pub fn emit_movimm64(imm: i64, rt: i64) void {
    std.debug.assert(rt < 16);
    output_rex(1, 0, 0, rt >> 3);
    output_byte(0xB8 + (rt & 7));
    output_w64(imm);
}

pub fn emit_addimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        if (imm != 0) {
            if (imm < 128 and imm >= -128) {
                output_byte(0x83);
                output_modrm(3, rt, 0);
                output_byte(imm);
            } else {
                output_byte(0x81);
                output_modrm(3, rt, 0);
                output_w32(imm);
            }
        }
    } else {
        if (imm != 0) {
            output_byte(0x8D);
            if (imm < 128 and imm >= -128) {
                output_modrm(1, rs, rt);
                output_byte(imm);
            } else {
                output_modrm(2, rs, rt);
                output_w32(imm);
            }
        } else {
            emit_mov(rs, rt);
        }
    }
}

pub fn emit_addimm64(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        if (imm != 0) {
            if (imm < 128 and imm >= -128) {
                output_rex(1, 0, 0, rt >> 3);
                output_byte(0x83);
                output_modrm(3, rt & 7, 0);
                output_byte(imm);
            } else {
                output_rex(1, 0, 0, rt >> 3);
                output_byte(0x81);
                output_modrm(3, rt & 7, 0);
                output_w32(imm);
            }
        }
    } else {
        if (imm != 0) {
            output_rex(1, rt >> 3, 0, rs >> 3);
            output_byte(0x8D);
            if (imm < 128 and imm >= -128) {
                output_modrm(1, rs & 7, rt & 7);
                output_byte(imm);
            } else {
                output_modrm(2, rs & 7, rt & 7);
                output_w32(imm);
            }
        } else {
            emit_mov(rs, rt);
        }
    }
}

pub fn emit_addimm_and_set_flags(imm: i64, rt: i64) void {
    if (imm < 128 and imm >= -128) {
        output_byte(0x83);
        output_modrm(3, rt, 0);
        output_byte(imm);
    } else {
        output_byte(0x81);
        output_modrm(3, rt, 0);
        output_w32(imm);
    }
}

pub fn emit_adcimm(imm: i64, rt: i64) void {
    std.debug.assert(rt < 8);
    if (imm < 128 and imm >= -128) {
        output_byte(0x83);
        output_modrm(3, rt, 2);
        output_byte(imm);
    } else {
        output_byte(0x81);
        output_modrm(3, rt, 2);
        output_w32(imm);
    }
}

pub fn emit_sbbimm(imm: i64, rt: i64) void {
    std.debug.assert(rt < 8);
    if (imm < 128 and imm >= -128) {
        output_byte(0x83);
        output_modrm(3, rt, 3);
        output_byte(imm);
    } else {
        output_byte(0x81);
        output_modrm(3, rt, 3);
        output_w32(imm);
    }
}

pub fn emit_addimm64_32(rsh: i64, rsl: i64, imm: i64, rth: i64, rtl: i64) void {
    if (rsh == rth and rsl == rtl) {
        if (imm < 128 and imm >= -128) {
            output_byte(0x83);
            output_modrm(3, rtl, 0);
            output_byte(imm);
        } else {
            output_byte(0x81);
            output_modrm(3, rtl, 0);
            output_w32(imm);
        }
        output_byte(0x83);
        output_modrm(3, rth, 2);
        output_byte(imm >> 31);
    } else {
        emit_mov(rsh, rth);
        emit_mov(rsl, rtl);
        emit_addimm64_32(rth, rtl, imm, rth, rtl);
    }
}

pub fn emit_sub64_32(rs1l: i64, rs1h: i64, rs2l: i64, rs2h: i64, rtl: i64, rth: i64) void {
    if ((rs1l == rtl) and (rs1h == rth)) {
        output_byte(0x29);
        output_modrm(3, rs1l, rs2l);
        output_byte(0x19);
        output_modrm(3, rs1h, rs2h);
    } else if ((rs2l == rtl) and (rs2h == rth)) {
        emit_neg(rs2l, rs2l);
        emit_adcimm(-1, rs2h);
        output_byte(0x01);
        output_modrm(3, rs2l, rs1l);
        emit_not(rs2h, rs2h);
        output_byte(0x11);
        output_modrm(3, rs2h, rs1h);
    } else {
        emit_mov(rs1l, rtl);
        output_byte(0x29);
        output_modrm(3, rtl, rs2l);
        emit_mov(rs1h, rth);
        output_byte(0x19);
        output_modrm(3, rth, rs2h);
    }
}

pub fn emit_sbb(rs1: i64, rs2: i64) void {
    output_byte(0x19);
    output_modrm(3, rs2, rs1);
}

pub fn emit_andimm(rs: i64, imm: i64, rt: i64) void {
    if (imm == 0) {
        emit_zeroreg(rt);
    } else if (rs == rt) {
        if (imm < 128 and imm >= -128) {
            output_byte(0x83);
            output_modrm(3, rt, 4);
            output_byte(imm);
        } else {
            output_byte(0x81);
            output_modrm(3, rt, 4);
            output_w32(imm);
        }
    } else {
        emit_mov(rs, rt);
        emit_andimm(rt, imm, rt);
    }
}

pub fn emit_orimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        if (imm != 0) {
            if (imm < 128 and imm >= -128) {
                output_byte(0x83);
                output_modrm(3, rt, 1);
                output_byte(imm);
            } else {
                output_byte(0x81);
                output_modrm(3, rt, 1);
                output_w32(imm);
            }
        }
    } else {
        emit_mov(rs, rt);
        emit_orimm(rt, imm, rt);
    }
}

pub fn emit_xorimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        if (imm != 0) {
            if (imm < 128 and imm >= -128) {
                output_byte(0x83);
                output_modrm(3, rt, 6);
                output_byte(imm);
            } else {
                output_byte(0x81);
                output_modrm(3, rt, 6);
                output_w32(imm);
            }
        }
    } else {
        emit_mov(rs, rt);
        emit_xorimm(rt, imm, rt);
    }
}

pub fn emit_shlimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        if (imm == 1) {
            output_byte(0xD1);
        } else {
            output_byte(0xC1);
        }
        output_modrm(3, rt, 4);
        if (imm > 1) {
            output_byte(imm);
        }
    } else {
        emit_mov(rs, rt);
        emit_shlimm(rt, imm, rt);
    }
}

pub fn emit_shlimm64(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        output_rex(1, 0, 0, rt >> 3);
        if (imm == 1) {
            output_byte(0xD1);
        } else {
            output_byte(0xC1);
        }
        output_modrm(3, rt & 7, 4);
        if (imm > 1) {
            output_byte(imm);
        }
    } else {
        emit_mov64(rs, rt);
        emit_shlimm64(rt, imm, rt);
    }
}

pub fn emit_shrimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        if (imm == 1) {
            output_byte(0xD1);
        } else {
            output_byte(0xC1);
        }
        output_modrm(3, rt, 5);
        if (imm > 1) {
            output_byte(imm);
        }
    } else {
        emit_mov(rs, rt);
        emit_shrimm(rt, imm, rt);
    }
}

pub fn emit_sarimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        if (rt >= 8) {
            output_rex(0, 0, 0, rt >> 3);
        }
        if (imm == 1) {
            output_byte(0xD1);
        } else {
            output_byte(0xC1);
        }
        output_modrm(3, rt & 7, 7);
        if (imm > 1) {
            output_byte(imm);
        }
    } else {
        emit_mov(rs, rt);
        emit_sarimm(rt, imm, rt);
    }
}

pub fn emit_rorimm(rs: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        if (imm == 1) {
            output_byte(0xD1);
        } else {
            output_byte(0xC1);
        }
        output_modrm(3, rt, 1);
        if (imm > 1) {
            output_byte(imm);
        }
    } else {
        emit_mov(rs, rt);
        emit_rorimm(rt, imm, rt);
    }
}

pub fn emit_shldimm(rs: i64, rs2: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        output_byte(0x0F);
        output_byte(0xA4);
        output_modrm(3, rt, rs2);
        output_byte(imm);
    } else {
        emit_mov(rs, rt);
        emit_shldimm(rt, rs2, imm, rt);
    }
}

pub fn emit_shrdimm(rs: i64, rs2: i64, imm: i64, rt: i64) void {
    if (rs == rt) {
        std.debug.assert(imm > 0);
        output_byte(0x0F);
        output_byte(0xAC);
        output_modrm(3, rt, rs2);
        output_byte(imm);
    } else {
        emit_mov(rs, rt);
        emit_shrdimm(rt, rs2, imm, rt);
    }
}

pub fn emit_shlcl(r: i64) void {
    if (r >= 8) {
        output_rex(0, 0, 0, r >> 3);
    }
    output_byte(0xD3);
    output_modrm(3, r & 7, 4);
}

pub fn emit_shrcl(r: i64) void {
    if (r >= 8) {
        output_rex(0, 0, 0, r >> 3);
    }
    output_byte(0xD3);
    output_modrm(3, r & 7, 5);
}

pub fn emit_sarcl(r: i64) void {
    output_byte(0xD3);
    output_modrm(3, r, 7);
}

pub fn emit_shldcl(r1: i64, r2: i64) void {
    output_byte(0x0F);
    output_byte(0xA5);
    output_modrm(3, r1, r2);
}

pub fn emit_shrdcl(r1: i64, r2: i64) void {
    output_byte(0x0F);
    output_byte(0xAD);
    output_modrm(3, r1, r2);
}

pub fn emit_cmpimm(rs: i64, imm: i64) void {
    if (imm < 128 and imm >= -128) {
        output_byte(0x83);
        output_modrm(3, rs, 7);
        output_byte(imm);
    } else {
        output_byte(0x81);
        output_modrm(3, rs, 7);
        output_w32(imm);
    }
}

pub fn emit_cmovne(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    if (addr == address(&const_zero)) {} else if (addr == address(&const_one)) {} else {}
    output_byte(0x0F);
    output_byte(0x45);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_cmovl(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    if (addr == address(&const_zero)) {} else if (addr == address(&const_one)) {} else {}
    output_byte(0x0F);
    output_byte(0x4C);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_cmovs(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    if (addr == address(&const_zero)) {} else if (addr == address(&const_one)) {} else {}
    output_byte(0x0F);
    output_byte(0x48);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_cmovne_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x45);
    output_modrm(3, rs, rt);
}

pub fn emit_cmovl_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x4C);
    output_modrm(3, rs, rt);
}

pub fn emit_cmovs_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x48);
    output_modrm(3, rs, rt);
}

pub fn emit_cmovnc_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x43);
    output_modrm(3, rs, rt);
}

pub fn emit_cmova_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x47);
    output_modrm(3, rs, rt);
}

pub fn emit_cmovp_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x4A);
    output_modrm(3, rs, rt);
}

pub fn emit_cmovnp_reg(rs: i64, rt: i64) void {
    output_byte(0x0F);
    output_byte(0x4B);
    output_modrm(3, rs, rt);
}

pub fn emit_setl(rt: i64) void {
    output_byte(0x0F);
    output_byte(0x9C);
    output_modrm(3, rt, 2);
}

pub fn emit_movzbl_reg(rs: i64, rt: i64) void {
    if (rs < 4 and rt < 8) {
        output_byte(0x0F);
        output_byte(0xB6);
        output_modrm(3, rs, rt);
    } else {
        std.debug.assert(rs < 8);
        std.debug.assert(rt < 8);
        output_rex(0, rt >> 3, 0, rs >> 3);
        output_byte(0x0F);
        output_byte(0xB6);
        output_modrm(3, rs & 7, rt & 7);
    }
}

pub fn emit_slti32(rs: i64, imm: i64, rt: i64) void {
    if (rs != rt) {
        emit_zeroreg(rt);
    }
    emit_cmpimm(rs, imm);
    if (rt < 4) {
        emit_setl(rt);
        if (rs == rt) {
            emit_movzbl_reg(rt, rt);
        }
    } else {
        if (rs == rt) {
            emit_movimm(0, rt);
        }
        emit_cmovl(address(&const_one), rt);
    }
}

pub fn emit_sltiu32(rs: i64, imm: i64, rt: i64) void {
    if (rs != rt) {
        emit_zeroreg(rt);
    }
    emit_cmpimm(rs, imm);
    if (rs == rt) {
        emit_movimm(0, rt);
    }
    emit_adcimm(0, rt);
}

pub fn emit_slti64_32(rsh: i64, rsl: i64, imm: i64, rt: i64) void {
    std.debug.assert(rsh != rt);
    emit_slti32(rsl, imm, rt);
    if (imm >= 0) {
        emit_test(rsh, rsh);
        emit_cmovne(address(&const_zero), rt);
        emit_cmovs(address(&const_one), rt);
    } else {
        emit_cmpimm(rsh, -1);
        emit_cmovne(address(&const_zero), rt);
        emit_cmovl(address(&const_one), rt);
    }
}

pub fn emit_sltiu64_32(rsh: i64, rsl: i64, imm: i64, rt: i64) void {
    std.debug.assert(rsh != rt);
    emit_sltiu32(rsl, imm, rt);
    if (imm >= 0) {
        emit_test(rsh, rsh);
        emit_cmovne(address(&const_zero), rt);
    } else {
        emit_cmpimm(rsh, -1);
        emit_cmovne(address(&const_one), rt);
    }
}

pub fn emit_cmp(rs: i64, rt: i64) void {
    output_byte(0x39);
    output_modrm(3, rs, rt);
}

pub fn emit_set_gz32(rs: i64, rt: i64) void {
    emit_cmpimm(rs, 1);
    emit_movimm(1, rt);
    emit_cmovl(address(&const_zero), rt);
}

pub fn emit_set_nz32(rs: i64, rt: i64) void {
    emit_cmpimm(rs, 1);
    emit_movimm(1, rt);
    emit_sbbimm(0, rt);
}

pub fn emit_set_gz64_32(rsh: i64, rsl: i64, rt: i64) void {
    emit_set_gz32(rsl, rt);
    emit_test(rsh, rsh);
    emit_cmovne(address(&const_one), rt);
    emit_cmovs(address(&const_zero), rt);
}

pub fn emit_set_nz64_32(rsh: i64, rsl: i64, rt: i64) void {
    emit_or_and_set_flags(rsh, rsl, rt);
    emit_cmovne(address(&const_one), rt);
}

pub fn emit_set_if_less32(rs1: i64, rs2: i64, rt: i64) void {
    if (rs1 != rt and rs2 != rt) {
        emit_zeroreg(rt);
    }
    emit_cmp(rs1, rs2);
    if (rs1 == rt or rs2 == rt) {
        emit_movimm(0, rt);
    }
    emit_cmovl(address(&const_one), rt);
}

pub fn emit_set_if_carry32(rs1: i64, rs2: i64, rt: i64) void {
    if (rs1 != rt and rs2 != rt) {
        emit_zeroreg(rt);
    }
    emit_cmp(rs1, rs2);
    if (rs1 == rt or rs2 == rt) {
        emit_movimm(0, rt);
    }
    emit_adcimm(0, rt);
}

pub fn emit_set_if_less64_32(upper1: i64, l1: i64, upper2: i64, l2: i64, rt: i64) void {
    std.debug.assert(upper1 != rt);
    std.debug.assert(upper2 != rt);
    emit_cmp(l1, l2);
    emit_mov(upper1, rt);
    emit_sbb(upper2, rt);
    emit_movimm(0, rt);
    emit_cmovl(address(&const_one), rt);
}

pub fn emit_set_if_carry64_32(upper1: i64, l1: i64, upper2: i64, l2: i64, rt: i64) void {
    std.debug.assert(upper1 != rt);
    std.debug.assert(upper2 != rt);
    emit_cmp(l1, l2);
    emit_mov(upper1, rt);
    emit_sbb(upper2, rt);
    emit_movimm(0, rt);
    emit_adcimm(0, rt);
}

pub fn emit_call(a: i64) void {
    output_byte(0xe8);
    output_w32(a - out - 4);
}

pub fn emit_jmp(a: i64) void {
    output_byte(0xe9);
    output_w32(a - out - 4);
}

pub fn emit_jne(a: i64) void {
    output_byte(0x0f);
    output_byte(0x85);
    output_w32(a - out - 4);
}

pub fn emit_jeq(a: i64) void {
    output_byte(0x0f);
    output_byte(0x84);
    output_w32(a - out - 4);
}

pub fn emit_js(a: i64) void {
    output_byte(0x0f);
    output_byte(0x88);
    output_w32(a - out - 4);
}

pub fn emit_jns(a: i64) void {
    output_byte(0x0f);
    output_byte(0x89);
    output_w32(a - out - 4);
}

pub fn emit_jl(a: i64) void {
    output_byte(0x0f);
    output_byte(0x8c);
    output_w32(a - out - 4);
}

pub fn emit_jge(a: i64) void {
    output_byte(0x0f);
    output_byte(0x8d);
    output_w32(a - out - 4);
}

pub fn emit_jno(a: i64) void {
    output_byte(0x0f);
    output_byte(0x81);
    output_w32(a - out - 4);
}

pub fn emit_jc(a: i64) void {
    output_byte(0x0f);
    output_byte(0x82);
    output_w32(a - out - 4);
}

pub fn emit_jae(a: i64) void {
    output_byte(0x0f);
    output_byte(0x83);
    output_w32(a - out - 4);
}

pub fn emit_jb(a: i64) void {
    output_byte(0x0f);
    output_byte(0x82);
    output_w32(a - out - 4);
}

pub fn emit_pushreg(r: i64) void {
    if (r >= 8) {
        output_rex(0, 0, 0, r >> 3);
    }
    output_byte(0x50 + (r & 7));
}

pub fn emit_popreg(r: i64) void {
    if (r >= 8) {
        output_rex(0, 0, 0, r >> 3);
    }
    output_byte(0x58 + (r & 7));
}

pub fn emit_jmpreg(r: i64) void {
    std.debug.assert(r < 8);
    output_byte(0xFF);
    output_modrm(3, r, 4);
}

pub fn emit_readword(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0x8B);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_readword_indexed(addr: i64, rs: i64, rt: i64) void {
    output_byte(0x8B);
    if (addr < 128 and addr >= -128) {
        output_modrm(1, rs, rt);
        if (rs == ESP) {
            output_sib(0, 4, 4);
        }
        output_byte(addr);
    } else {
        std.debug.assert(addr < 4294967296);
        output_modrm(2, rs, rt);
        if (rs == ESP) {
            output_sib(0, 4, 4);
        }
        output_w32(addr);
    }
}

pub fn emit_readword_indexed_tlb(addr: i64, rs: i64, map: i64, rt: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (map >= 8) {
        std.debug.assert(map == HOST_TEMPREG);
        output_rex(0, 0, map >> 3, 0);
    }
    output_byte(0x8B);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt);
        output_sib(0, map & 7, rs);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, map & 7, rs);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt);
        output_sib(0, map & 7, rs);
        output_w32(addr);
    }
}

pub fn emit_readdword_dualindexedx8(rs1: i64, rs2: i64, rt: i64) void {
    std.debug.assert(rs1 != ESP);
    output_rex(1, rt >> 3, rs2 >> 3, rs1 >> 3);
    output_byte(0x8B);
    if (rs1 != EBP) {
        output_modrm(0, 4, rt & 7);
        output_sib(3, rs2 & 7, rs1 & 7);
    } else {
        output_modrm(1, 4, rt);
        output_sib(3, rs2 & 7, rs1 & 7);
        output_byte(0);
    }
}

pub fn emit_movmem64(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_rex(1, rt >> 3, 0, 0);
    output_byte(0x8B);
    output_modrm(0, 5, rt & 7);
    output_w32(addr - out - 4);
}

pub fn emit_readdword_indexed_tlb(addr: i64, rs: i64, map: i64, rh: i64, rl: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rh != rs);
    if (rh >= 0) {
        emit_readword_indexed_tlb(addr, rs, map, rh);
    }
    emit_readword_indexed_tlb(addr + 4, rs, map, rl);
}

pub fn emit_movsbl(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0x0F);
    output_byte(0xBE);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_movsbl_indexed_tlb(addr: i64, rs: i64, map: i64, rt: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (map >= 8) {
        std.debug.assert(map == HOST_TEMPREG);
        output_rex(0, 0, map >> 3, 0);
    }
    output_byte(0x0F);
    output_byte(0xBE);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt);
        output_sib(0, map & 7, rs);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, map & 7, rs);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt);
        output_sib(0, map & 7, rs);
        output_w32(addr);
    }
}

pub fn emit_movswl(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0x0F);
    output_byte(0xBF);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_movswl_indexed_tlb(addr: i64, rs: i64, map: i64, rt: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (map >= 8) {
        std.debug.assert(map == HOST_TEMPREG);
        output_rex(0, 0, map >> 3, 0);
    }
    output_byte(0x0F);
    output_byte(0xBF);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt);
        output_sib(0, map & 7, rs);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, map & 7, rs);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt);
        output_sib(0, map & 7, rs);
        output_w32(addr);
    }
}

pub fn emit_movzbl(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0x0F);
    output_byte(0xB6);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_movzbl_indexed_tlb(addr: i64, rs: i64, map: i64, rt: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (map >= 8) {
        std.debug.assert(map == HOST_TEMPREG);
        output_rex(0, 0, map >> 3, 0);
    }
    output_byte(0x0F);
    output_byte(0xB6);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt);
        output_sib(0, map & 7, rs);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, map & 7, rs);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt);
        output_sib(0, map & 7, rs);
        output_w32(addr);
    }
}

pub fn emit_movzwl(addr: i64, rt: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0x0F);
    output_byte(0xB7);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_movzwl_indexed_tlb(addr: i64, rs: i64, map: i64, rt: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (map >= 8) {
        std.debug.assert(map == HOST_TEMPREG);
        output_rex(0, 0, map >> 3, 0);
    }
    output_byte(0x0F);
    output_byte(0xB7);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt);
        output_sib(0, map & 7, rs);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, map & 7, rs);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt);
        output_sib(0, map & 7, rs);
        output_w32(addr);
    }
}

pub fn emit_xchg(rs: i64, rt: i64) void {
    if (rs == EAX) {
        output_byte(0x90 + rt);
    } else {
        output_byte(0x87);
        output_modrm(3, rs, rt);
    }
}

pub fn emit_xchg64(rs: i64, rt: i64) void {
    if (rs == EAX) {
        output_rex(1, 0, 0, rt >> 3);
        output_byte(0x90 + (rt & 7));
    } else {
        output_rex(1, 0, 0, rt >> 3);
        output_byte(0x87);
        output_modrm(3, rs, rt & 7);
    }
}

pub fn emit_writeword(rt: i64, addr: i64) void {
    if (rt < 0) {
        return;
    }
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0x89);
    output_modrm(0, 5, rt);
    output_w32(addr - out - 4);
}

pub fn emit_writeword_indexed(rt: i64, addr: i64, rs: i64) void {
    output_byte(0x89);
    if (addr < 128 and addr >= -128) {
        output_modrm(1, rs, rt);
        if (rs == ESP) {
            output_sib(0, 4, 4);
        }
        output_byte(addr);
    } else {
        std.debug.assert(addr < 4294967296);
        output_modrm(2, rs, rt);
        if (rs == ESP) {
            output_sib(0, 4, 4);
        }
        output_w32(addr);
    }
}

pub fn emit_writeword_indexed_tlb(rt: i64, addr: i64, rs: i64, map: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (map >= 8) {
        std.debug.assert(map == HOST_TEMPREG);
        output_rex(0, 0, map >> 3, 0);
    }
    output_byte(0x89);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt);
        output_sib(0, map & 7, rs);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, map & 7, rs);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt);
        output_sib(0, map & 7, rs);
        output_w32(addr);
    }
}

pub fn emit_writedword_indexed_tlb(rh: i64, rl: i64, addr: i64, rs: i64, map: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rh >= 0);
    emit_writeword_indexed_tlb(rh, addr, rs, map);
    emit_writeword_indexed_tlb(rl, addr + 4, rs, map);
}

pub fn emit_writehword_indexed_tlb(rt: i64, addr: i64, rs: i64, map: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    output_byte(0x66);
    if (rt >= 4 or rs >= 8 or map >= 8) {
        if (map >= 8) {
            std.debug.assert(map == HOST_TEMPREG);
        }
        std.debug.assert(rs < 8);
        output_rex(0, rt >> 3, map >> 3, rs >> 3);
    }
    output_byte(0x89);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt & 7);
        output_sib(0, map & 7, rs & 7);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt & 7);
        output_sib(0, map & 7, rs & 7);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt & 7);
        output_sib(0, map & 7, rs & 7);
        output_w32(addr);
    }
}

pub fn emit_writebyte_indexed_tlb(rt: i64, addr: i64, rs: i64, map: i64) void {
    std.debug.assert(map >= 0);
    std.debug.assert(rs != ESP);
    if (rt >= 4 or rs >= 8 or map >= 8) {
        if (map >= 8) {
            std.debug.assert(map == HOST_TEMPREG);
        }
        std.debug.assert(rs < 8);
        output_rex(0, rt >> 3, map >> 3, rs >> 3);
    }
    output_byte(0x88);
    if (addr == 0 and rs != EBP) {
        output_modrm(0, 4, rt & 7);
        output_sib(0, map & 7, rs & 7);
    } else if (addr < 128 and addr >= -128) {
        output_modrm(1, 4, rt & 7);
        output_sib(0, map & 7, rs & 7);
        output_byte(addr);
    } else {
        output_modrm(2, 4, rt & 7);
        output_sib(0, map & 7, rs & 7);
        output_w32(addr);
    }
}

pub fn emit_writeword_imm(imm: i64, addr: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0xC7);
    output_modrm(0, 5, 0);
    output_w32(addr - out - 8);
    output_w32(imm);
}

pub fn emit_writedword(rt: i64, addr: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_rex(1, rt >> 3, 0, 0);
    output_byte(0x89);
    output_modrm(0, 5, rt & 7);
    output_w32(addr - out - 4);
}

pub fn emit_mul(rs: i64) void {
    output_byte(0xF7);
    output_modrm(3, rs, 4);
}

pub fn emit_imul(rs: i64) void {
    output_byte(0xF7);
    output_modrm(3, rs, 5);
}

pub fn emit_div(rs: i64) void {
    output_byte(0xF7);
    output_modrm(3, rs, 6);
}

pub fn emit_idiv(rs: i64) void {
    output_byte(0xF7);
    output_modrm(3, rs, 7);
}

pub fn emit_cdq() void {
    output_byte(0x99);
}

pub fn emit_mov2imm_compact(imm1: i64, rt1: i64, imm2: i64, rt2: i64) void {
    const difference: i64 = @as(i32, @truncate(imm2 - imm1));
    emit_movimm(imm1, rt1);
    if (difference < 128 and difference >= -128) {
        emit_addimm(rt1, difference, rt2);
    } else {
        emit_movimm(imm2, rt2);
    }
}

pub fn emit_cmpmem_imm(addr: i64, imm: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    std.debug.assert(imm < 128 and imm >= -127);
    output_byte(0x83);
    output_modrm(0, 5, 7);
    output_w32(addr - out - 5);
    output_byte(imm);
}

pub fn emit_cmpmem_indexedsr12_reg(base: i64, r: i64, imm: i64) void {
    std.debug.assert(imm < 128 and imm >= -127);
    std.debug.assert(r >= 0 and r < 8);
    emit_shrimm(r, 12, r);
    output_byte(0x80);
    output_modrm(0, 4, 7);
    std.debug.assert(r != base);
    if (r != EBP) {
        output_sib(0, base, r);
    } else {
        output_sib(0, r, base);
    }
    output_byte(imm);
}

pub fn emit_cmpmem_dualindexed(base: i64, rs: i64, rt: i64) void {
    std.debug.assert(rs >= 0 and rs < 8);
    std.debug.assert(rt >= 0 and rt < 8);
    std.debug.assert(base == HOST_TEMPREG);
    output_rex(0, 0, 0, base >> 3);
    output_byte(0x3B);
    output_modrm(0, 4, rt);
    output_sib(0, rs, base & 7);
}

pub fn emit_readdword_dualindexed(offset: i64, base: i64, rs: i64, rt: i64) void {
    std.debug.assert(rs >= 0 and rs < 8);
    std.debug.assert(rt >= 0 and rt < 8);
    std.debug.assert(base == HOST_TEMPREG);
    std.debug.assert(offset < 128 and offset >= -128);
    output_rex(1, 0, 0, base >> 3);
    output_byte(0x8B);
    if (offset == 0) {
        output_modrm(0, 4, rt);
        output_sib(0, rs, base & 7);
    } else if (offset < 128 and offset >= -128) {
        output_modrm(1, 4, rt);
        output_sib(0, rs, base & 7);
        output_byte(offset);
    }
}

pub fn emit_readptr(addr: i64, rt: i64) void {
    emit_movmem64(addr, rt);
}

pub fn emit_flds(r: i64) void {
    output_byte(0xd9);
    if (r != EBP) {
        output_modrm(0, r, 0);
    } else {
        output_modrm(1, EBP, 0);
        output_byte(0);
    }
}

pub fn emit_fldl(r: i64) void {
    output_byte(0xdd);
    if (r != EBP) {
        output_modrm(0, r, 0);
    } else {
        output_modrm(1, EBP, 0);
        output_byte(0);
    }
}

pub fn emit_fucomip(r: i64) void {
    std.debug.assert(r < 8);
    output_byte(0xdf);
    output_byte(0xe8 + r);
}

pub fn emit_fchs() void {
    output_byte(0xd9);
    output_byte(0xe0);
}

pub fn emit_fabs() void {
    output_byte(0xd9);
    output_byte(0xe1);
}

pub fn emit_fsqrt() void {
    output_byte(0xd9);
    output_byte(0xfa);
}

pub fn emit_fadds(r: i64) void {
    output_byte(0xd8);
    if (r != EBP) {
        output_modrm(0, r, 0);
    } else {
        output_modrm(1, EBP, 0);
        output_byte(0);
    }
}

pub fn emit_faddl(r: i64) void {
    output_byte(0xdc);
    if (r != EBP) {
        output_modrm(0, r, 0);
    } else {
        output_modrm(1, EBP, 0);
        output_byte(0);
    }
}

pub fn emit_fadd(r: i64) void {
    output_byte(0xd8);
    output_byte(0xc0 + r);
}

pub fn emit_fsubs(r: i64) void {
    output_byte(0xd8);
    if (r != EBP) {
        output_modrm(0, r, 4);
    } else {
        output_modrm(1, EBP, 4);
        output_byte(0);
    }
}

pub fn emit_fsubl(r: i64) void {
    output_byte(0xdc);
    if (r != EBP) {
        output_modrm(0, r, 4);
    } else {
        output_modrm(1, EBP, 4);
        output_byte(0);
    }
}

pub fn emit_fsub(r: i64) void {
    output_byte(0xd8);
    output_byte(0xe0 + r);
}

pub fn emit_fmuls(r: i64) void {
    output_byte(0xd8);
    if (r != EBP) {
        output_modrm(0, r, 1);
    } else {
        output_modrm(1, EBP, 1);
        output_byte(0);
    }
}

pub fn emit_fmull(r: i64) void {
    output_byte(0xdc);
    if (r != EBP) {
        output_modrm(0, r, 1);
    } else {
        output_modrm(1, EBP, 1);
        output_byte(0);
    }
}

pub fn emit_fmul(r: i64) void {
    output_byte(0xd8);
    output_byte(0xc8 + r);
}

pub fn emit_fdivs(r: i64) void {
    output_byte(0xd8);
    if (r != EBP) {
        output_modrm(0, r, 6);
    } else {
        output_modrm(1, EBP, 6);
        output_byte(0);
    }
}

pub fn emit_fdivl(r: i64) void {
    output_byte(0xdc);
    if (r != EBP) {
        output_modrm(0, r, 6);
    } else {
        output_modrm(1, EBP, 6);
        output_byte(0);
    }
}

pub fn emit_fdiv(r: i64) void {
    output_byte(0xd8);
    output_byte(0xf0 + r);
}

pub fn emit_fpop() void {
    output_byte(0xdd);
    output_byte(0xd8);
}

pub fn emit_fildl(r: i64) void {
    output_byte(0xdb);
    if (r != EBP) {
        output_modrm(0, r, 0);
    } else {
        output_modrm(1, EBP, 0);
        output_byte(0);
    }
}

pub fn emit_fildll(r: i64) void {
    output_byte(0xdf);
    if (r != EBP) {
        output_modrm(0, r, 5);
    } else {
        output_modrm(1, EBP, 5);
        output_byte(0);
    }
}

pub fn emit_fistpl(r: i64) void {
    output_byte(0xdb);
    if (r != EBP) {
        output_modrm(0, r, 3);
    } else {
        output_modrm(1, EBP, 3);
        output_byte(0);
    }
}

pub fn emit_fistpll(r: i64) void {
    output_byte(0xdf);
    if (r != EBP) {
        output_modrm(0, r, 7);
    } else {
        output_modrm(1, EBP, 7);
        output_byte(0);
    }
}

pub fn emit_fstps(r: i64) void {
    output_byte(0xd9);
    if (r != EBP) {
        output_modrm(0, r, 3);
    } else {
        output_modrm(1, EBP, 3);
        output_byte(0);
    }
}

pub fn emit_fstpl(r: i64) void {
    output_byte(0xdd);
    if (r != EBP) {
        output_modrm(0, r, 3);
    } else {
        output_modrm(1, EBP, 3);
        output_byte(0);
    }
}

pub fn emit_fnstcw_stack() void {
    output_byte(0xd9);
    output_modrm(0, 4, 7);
    output_sib(0, 4, 4);
}

pub fn emit_fldcw_stack() void {
    output_byte(0xd9);
    output_modrm(0, 4, 5);
    output_sib(0, 4, 4);
}

pub fn emit_fldcw_indexedx4(addr: i64, r: i64) void {
    std.debug.assert(addr == HOST_TEMPREG);
    output_rex(0, 0, 0, addr >> 3);
    output_byte(0xd9);
    output_modrm(0, 4, 5);
    output_sib(2, r, addr & 7);
}

pub fn emit_fldcw(addr: i64) void {
    std.debug.assert(addr - out >= -2147483648 and addr - out < 2147483647);
    output_byte(0xd9);
    output_modrm(0, 5, 5);
    output_w32(addr - out - 4);
}

pub fn emit_movss_load(addr: i64, ssereg: i64) void {
    std.debug.assert(ssereg < 8);
    output_byte(0xf3);
    output_byte(0x0f);
    output_byte(0x10);
    if (addr != EBP) {
        output_modrm(0, addr, ssereg);
    } else {
        output_modrm(1, EBP, ssereg);
        output_byte(0);
    }
}

pub fn emit_movsd_load(addr: i64, ssereg: i64) void {
    std.debug.assert(ssereg < 8);
    output_byte(0xf2);
    output_byte(0x0f);
    output_byte(0x10);
    if (addr != EBP) {
        output_modrm(0, addr, ssereg);
    } else {
        output_modrm(1, EBP, ssereg);
        output_byte(0);
    }
}

pub fn emit_movd_store(ssereg: i64, addr: i64) void {
    std.debug.assert(ssereg < 8);
    output_byte(0x66);
    output_byte(0x0f);
    output_byte(0x7e);
    if (addr != EBP) {
        output_modrm(0, addr, ssereg);
    } else {
        output_modrm(1, EBP, ssereg);
        output_byte(0);
    }
}

pub fn emit_cvttps2dq(ssereg1: i64, ssereg2: i64) void {
    std.debug.assert(ssereg1 < 8);
    std.debug.assert(ssereg2 < 8);
    output_byte(0xf3);
    output_byte(0x0f);
    output_byte(0x5b);
    output_modrm(3, ssereg1, ssereg2);
}

pub fn emit_cvttpd2dq(ssereg1: i64, ssereg2: i64) void {
    std.debug.assert(ssereg1 < 8);
    std.debug.assert(ssereg2 < 8);
    output_byte(0x66);
    output_byte(0x0f);
    output_byte(0xe6);
    output_modrm(3, ssereg1, ssereg2);
}

pub fn set_jump_target(addr: i64, target: i64) void {
    if (addr == 0) {
        return;
    }
    const code: [*]u8 = @ptrFromInt(@as(usize, @intCast(addr)));
    if (code[0] == 0x0f) {
        patch_relative(code + 2, target);
    } else if (code[0] == 0xe8 or code[0] == 0xe9) {
        patch_relative(code + 1, target);
    } else {
        const slot: *align(1) u64 = @ptrCast(code + 2);
        slot.* = @bitCast(target);
    }
}

fn patch_relative(field: [*]u8, target: i64) void {
    const slot: *align(1) u32 = @ptrCast(field);
    const next: i64 = @as(i64, @intCast(@intFromPtr(field))) + 4;
    slot.* = @truncate(@as(u64, @bitCast(target - next)));
}
