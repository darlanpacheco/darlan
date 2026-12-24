const d = @import("decode.zig");
const a = @import("alloc.zig");
const x = @import("assem.zig");
const state = @import("state.zig");
const s_ = @import("stubs.zig");

const HOST_TEMPREG = x.HOST_TEMPREG;
const FSREG: i32 = d.FSREG;

const find = s_.find;

fn simple(n: u32) i64 {
    return s_.hot_address(@ptrCast(&state.hot.cp1_regs_simple[n]));
}

fn double(n: u32) i64 {
    return s_.hot_address(@ptrCast(&state.hot.cp1_regs_double[n]));
}

fn set_rounding_mode(s: i64, temp: i64) void {
    x.emit_movimm(3, temp);
    x.emit_and(s, temp, temp);
    x.emit_lea_rip(s_.hot_address(&state.hot.rounding_modes), HOST_TEMPREG);
    x.emit_fldcw_indexedx4(HOST_TEMPREG, temp);
}

pub fn cop1_assemble(i: usize, i_regs: *const a.RegStat) void {
    s_.cop1_check(i, i_regs);
    const op2 = d.opcode2[i];
    const fs_field = (a.source[i] >> 11) & 0x1f;
    if (op2 == 0) {
        const tl = find(i_regs, d.rt1[i]);
        if (tl >= 0) {
            x.emit_readptr(simple(fs_field), tl);
            x.emit_readword_indexed(0, tl, tl);
        }
    } else if (op2 == 1) {
        const tl = find(i_regs, d.rt1[i]);
        const th = find(i_regs, @as(i32, d.rt1[i]) | 64);
        if (tl >= 0) {
            x.emit_readptr(double(fs_field), tl);
            if (th >= 0) {
                x.emit_readword_indexed(4, tl, th);
            }
            x.emit_readword_indexed(0, tl, tl);
        }
    } else if (op2 == 4) {
        const sl = find(i_regs, d.rs1[i]);
        const temp = find(i_regs, -1);
        x.emit_readptr(simple(fs_field), temp);
        x.emit_writeword_indexed(sl, 0, temp);
    } else if (op2 == 5) {
        const sl = find(i_regs, d.rs1[i]);
        const sh = if (d.rs1[i] > 0) find(i_regs, @as(i32, d.rs1[i]) | 64) else sl;
        const temp = find(i_regs, -1);
        x.emit_readptr(double(fs_field), temp);
        x.emit_writeword_indexed(sh, 4, temp);
        x.emit_writeword_indexed(sl, 0, temp);
    } else if (op2 == 2) {
        const tl = find(i_regs, d.rt1[i]);
        const fs = find(i_regs, FSREG);
        if (tl >= 0) {
            if (fs_field == 0) {
                x.emit_readword(s_.hot_address(&state.hot.cp1_fcr0), tl);
            }
            if (fs_field == 31) {
                if (fs >= 0) {
                    x.emit_mov(fs, tl);
                } else {
                    x.emit_loadreg(FSREG, tl);
                }
            }
        }
    } else if (op2 == 6) {
        const sl = find(i_regs, d.rs1[i]);
        const fs = find(i_regs, FSREG);
        const temp = find(i_regs, -1);
        if (fs_field == 31) {
            if (fs >= 0) {
                x.emit_mov(sl, fs);
            } else {
                x.emit_storereg(FSREG, sl);
            }
            set_rounding_mode(sl, temp);
        }
    }
}

const Fields = struct {
    op2: u8,
    funct: u32,
    fs: u32,
    ft: u32,
    fd: u32,
};

fn fields(i: usize) Fields {
    const word = a.source[i];
    return .{ .op2 = d.opcode2[i], .funct = word & 0x3f, .fs = (word >> 11) & 0x1f, .ft = (word >> 16) & 0x1f, .fd = (word >> 6) & 0x1f };
}

fn convert_from_integer(f: Fields, temp: i64) bool {
    if (f.op2 == 0x14 and f.funct == 0x20) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_fildl(temp);
        if (f.fs != f.fd) {
            x.emit_readptr(simple(f.fd), temp);
        }
        x.emit_fstps(temp);
    } else if (f.op2 == 0x14 and f.funct == 0x21) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_fildl(temp);
        x.emit_readptr(double(f.fd), temp);
        x.emit_fstpl(temp);
    } else if (f.op2 == 0x15 and f.funct == 0x20) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fildll(temp);
        x.emit_readptr(simple(f.fd), temp);
        x.emit_fstps(temp);
    } else if (f.op2 == 0x15 and f.funct == 0x21) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fildll(temp);
        if (f.fs != f.fd) {
            x.emit_readptr(double(f.fd), temp);
        }
        x.emit_fstpl(temp);
    } else if (f.op2 == 0x10 and f.funct == 0x21) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_flds(temp);
        x.emit_readptr(double(f.fd), temp);
        x.emit_fstpl(temp);
    } else if (f.op2 == 0x11 and f.funct == 0x20) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fldl(temp);
        x.emit_readptr(simple(f.fd), temp);
        x.emit_fstps(temp);
    } else {
        return false;
    }
    return true;
}

fn truncate(f: Fields, temp: i64) bool {
    if (f.op2 == 0x10 and f.funct == 0x0d) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_movss_load(temp, 0);
        x.emit_cvttps2dq(0, 0);
        if (f.fs != f.fd) {
            x.emit_readptr(simple(f.fd), temp);
        }
        x.emit_movd_store(0, temp);
        return true;
    }
    if (f.op2 == 0x11 and f.funct == 0x0d) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_movsd_load(temp, 0);
        x.emit_cvttpd2dq(0, 0);
        x.emit_readptr(simple(f.fd), temp);
        x.emit_movd_store(0, temp);
        return true;
    }
    return false;
}

pub fn fconv_assemble(i: usize, i_regs: *const a.RegStat) void {
    const temp = find(i_regs, -1);
    s_.cop1_check(i, i_regs);
    const f = fields(i);
    if (truncate(f, temp) or convert_from_integer(f, temp)) {
        return;
    }
    if (f.op2 == 0x10) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_flds(temp);
    }
    if (f.op2 == 0x11) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fldl(temp);
    }
    if (f.funct < 0x10) {
        x.emit_fnstcw_stack();
        x.emit_fldcw(s_.hot_address(&state.hot.rounding_modes[f.funct & 3]));
    }
    if (f.funct == 0x24 or (f.funct & 0x3c) == 0x0c) {
        if (f.op2 != 0x10 or f.fs != f.fd) {
            x.emit_readptr(simple(f.fd), temp);
        }
        x.emit_fistpl(temp);
    }
    if (f.funct == 0x25 or (f.funct & 0x3c) == 0x08) {
        if (f.op2 != 0x11 or f.fs != f.fd) {
            x.emit_readptr(double(f.fd), temp);
        }
        x.emit_fistpll(temp);
    }
    if (f.funct < 0x10) {
        x.emit_fldcw_stack();
    }
}

fn condition(funct: u32, temp: i64, fs: i64) void {
    if (funct == 0x31) {
        x.emit_cmovnp_reg(temp, fs);
    }
    if (funct == 0x32) {
        x.emit_cmovne_reg(temp, fs);
        x.emit_cmovp_reg(temp, fs);
    }
    if (funct == 0x33 or funct == 0x3a or funct == 0x3b) {
        x.emit_cmovne_reg(temp, fs);
    }
    if (funct == 0x34) {
        x.emit_cmovnc_reg(temp, fs);
        x.emit_cmovp_reg(temp, fs);
    }
    if (funct == 0x35 or funct == 0x3c or funct == 0x3d) {
        x.emit_cmovnc_reg(temp, fs);
    }
    if (funct == 0x36) {
        x.emit_cmova_reg(temp, fs);
        x.emit_cmovp_reg(temp, fs);
    }
    if (funct == 0x37 or funct == 0x3e or funct == 0x3f) {
        x.emit_cmova_reg(temp, fs);
    }
}

pub fn fcomp_assemble(i: usize, i_regs: *const a.RegStat) void {
    const fs = find(i_regs, FSREG);
    const temp = find(i_regs, -1);
    s_.cop1_check(i, i_regs);
    const f = fields(i);
    if (f.funct == 0x30 or (f.funct & 0x3e) == 0x38) {
        x.emit_andimm(fs, -0x800001, fs);
        return;
    }
    if (f.op2 != 0x10 and f.op2 != 0x11) {
        return;
    }
    if (f.op2 == 0x10) {
        x.emit_readptr(simple(f.ft), temp);
        x.emit_flds(temp);
        x.emit_readptr(simple(f.fs), temp);
        x.emit_flds(temp);
    } else {
        x.emit_readptr(double(f.ft), temp);
        x.emit_fldl(temp);
        x.emit_readptr(double(f.fs), temp);
        x.emit_fldl(temp);
    }
    x.emit_movimm(0x800000, temp);
    x.emit_or(fs, temp, fs);
    x.emit_xor(temp, fs, temp);
    x.emit_fucomip(1);
    x.emit_fpop();
    condition(f.funct, temp, fs);
}

fn move_value(f: Fields, temp: i64) void {
    if (f.fs == f.fd) {
        return;
    }
    if (f.op2 == 0x10) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_flds(temp);
        x.emit_readptr(simple(f.fd), temp);
        x.emit_fstps(temp);
    }
    if (f.op2 == 0x11) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fldl(temp);
        x.emit_readptr(double(f.fd), temp);
        x.emit_fstpl(temp);
    }
}

fn unary(f: Fields, temp: i64) void {
    if (f.op2 == 0x10) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_flds(temp);
        if (f.fs != f.fd) {
            x.emit_readptr(simple(f.fd), temp);
        }
    }
    if (f.op2 == 0x11) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fldl(temp);
        if (f.fs != f.fd) {
            x.emit_readptr(double(f.fd), temp);
        }
    }
    if (f.funct == 4) {
        x.emit_fsqrt();
    }
    if (f.funct == 5) {
        x.emit_fabs();
    }
    if (f.funct == 7) {
        x.emit_fchs();
    }
    if (f.op2 == 0x10) {
        x.emit_fstps(temp);
    }
    if (f.op2 == 0x11) {
        x.emit_fstpl(temp);
    }
}

fn binary_single(funct: u32, temp: i64) void {
    if (funct == 0) {
        x.emit_fadds(temp);
    }
    if (funct == 1) {
        x.emit_fsubs(temp);
    }
    if (funct == 2) {
        x.emit_fmuls(temp);
    }
    if (funct == 3) {
        x.emit_fdivs(temp);
    }
}

fn binary_double(funct: u32, temp: i64) void {
    if (funct == 0) {
        x.emit_faddl(temp);
    }
    if (funct == 1) {
        x.emit_fsubl(temp);
    }
    if (funct == 2) {
        x.emit_fmull(temp);
    }
    if (funct == 3) {
        x.emit_fdivl(temp);
    }
}

fn binary_self(funct: u32) void {
    if (funct == 0) {
        x.emit_fadd(0);
    }
    if (funct == 1) {
        x.emit_fsub(0);
    }
    if (funct == 2) {
        x.emit_fmul(0);
    }
    if (funct == 3) {
        x.emit_fdiv(0);
    }
}

fn binary(f: Fields, temp: i64) void {
    if (f.op2 == 0x10) {
        x.emit_readptr(simple(f.fs), temp);
        x.emit_flds(temp);
    }
    if (f.op2 == 0x11) {
        x.emit_readptr(double(f.fs), temp);
        x.emit_fldl(temp);
    }
    if (f.fs != f.ft) {
        if (f.op2 == 0x10) {
            x.emit_readptr(simple(f.ft), temp);
            binary_single(f.funct, temp);
        } else if (f.op2 == 0x11) {
            x.emit_readptr(double(f.ft), temp);
            binary_double(f.funct, temp);
        }
    } else {
        binary_self(f.funct);
    }
    if (f.op2 == 0x10) {
        if (f.ft != f.fd) {
            x.emit_readptr(simple(f.fd), temp);
        }
        x.emit_fstps(temp);
    }
    if (f.op2 == 0x11) {
        if (f.ft != f.fd) {
            x.emit_readptr(double(f.fd), temp);
        }
        x.emit_fstpl(temp);
    }
}

pub fn float_assemble(i: usize, i_regs: *const a.RegStat) void {
    const temp = find(i_regs, -1);
    s_.cop1_check(i, i_regs);
    const f = fields(i);
    if (f.funct == 6) {
        move_value(f, temp);
    } else if (f.funct > 3) {
        unary(f, temp);
    } else {
        binary(f, temp);
    }
}
