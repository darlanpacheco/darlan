const x = @import("x86emit.zig");
const a64 = @import("a64.zig");
const core_module = @import("a64core.zig");

const Core = core_module.Core;

pub const OFF_X: i32 = @intCast(@offsetOf(Core, "x"));
pub const OFF_Q: i32 = @intCast(@offsetOf(Core, "q"));
pub const OFF_SP: i32 = @intCast(@offsetOf(Core, "sp"));
pub const OFF_PC: i32 = @intCast(@offsetOf(Core, "pc"));
pub const OFF_COUNTER: i32 = @intCast(@offsetOf(Core, "counter"));
pub const OFF_N: i32 = @intCast(@offsetOf(Core, "n"));
pub const OFF_Z: i32 = @intCast(@offsetOf(Core, "z"));
pub const OFF_C: i32 = @intCast(@offsetOf(Core, "c"));
pub const OFF_V: i32 = @intCast(@offsetOf(Core, "v"));
pub const OFF_EXCL_ADDR: i32 = @intCast(@offsetOf(Core, "exclusive_address"));
pub const OFF_EXCL_VALID: i32 = @intCast(@offsetOf(Core, "exclusive_valid"));
pub const OFF_TPIDR: i32 = @intCast(@offsetOf(Core, "tpidr_el0"));
pub const OFF_TPIDRRO: i32 = @intCast(@offsetOf(Core, "tpidrro_el0"));

pub const TLB_ENTRIES: u32 = 1024;
pub const TLB_WRITE_OFFSET: i32 = TLB_ENTRIES * 16;

pub const Live = enum { none, add, sub, logical };

pub const Stub = struct {
    jcc_at: usize,
    return_to: usize,
    inst: u32,
    pc: u64,
    write: bool,
    fill: bool = true,
};

pub const STUB_LIMIT = 160;

pub const Ctx = struct {
    e: *x.Emitter,
    pc: u64,
    inst: u32,
    count: u32,
    flushed: u32,
    live: Live,
    next_live: Live,
    stubs: *[STUB_LIMIT]Stub,
    stub_count: usize,
    stub_start: usize,
    ended: bool,
    fill_helper: usize,
    exec_helper: usize,
    exit_stub: usize,
    ibtc: usize,
};

fn xm(register: u32) x.Mem {
    return x.mem(x.RBX, OFF_X + @as(i32, @intCast(register)) * 8);
}

fn qm(register: u32, extra: i32) x.Mem {
    return x.mem(x.RBX, OFF_Q + @as(i32, @intCast(register)) * 16 + extra);
}

fn ld(c: *Ctx, host: u4, register: u32, is64: bool) void {
    if (register == 31) {
        c.e.mov_ri(host, 0);
    } else {
        c.e.load(if (is64) 8 else 4, host, xm(register));
    }
}

fn ld_sp(c: *Ctx, host: u4, register: u32, is64: bool) void {
    if (register == 31) {
        c.e.load(if (is64) 8 else 4, host, x.mem(x.RBX, OFF_SP));
    } else {
        c.e.load(if (is64) 8 else 4, host, xm(register));
    }
}

fn st(c: *Ctx, register: u32, host: u4) void {
    if (register != 31) {
        c.e.store(8, xm(register), host);
    }
}

fn st_sp(c: *Ctx, register: u32, host: u4) void {
    if (register == 31) {
        c.e.store(8, x.mem(x.RBX, OFF_SP), host);
    } else {
        c.e.store(8, xm(register), host);
    }
}

fn mask_of(is64: bool) u64 {
    return if (is64) 0xFFFFFFFFFFFFFFFF else 0xFFFFFFFF;
}

fn fits_i32(value: u64, is64: bool) ?i32 {
    if (is64) {
        const signed: i64 = @bitCast(value);
        if (signed >= -0x80000000 and signed <= 0x7FFFFFFF) {
            return @intCast(signed);
        }
        return null;
    }
    const low: u32 = @truncate(value);
    return @bitCast(low);
}

fn alu_const(c: *Ctx, op: u8, w: bool, reg: u4, value: u64, tmp: u4) void {
    const masked = value & mask_of(w);
    if (fits_i32(masked, w)) |small| {
        c.e.alu_ri(op, w, reg, small);
    } else {
        c.e.mov_ri(tmp, masked);
        c.e.alu_rr(op, w, reg, tmp);
    }
}

fn emit_flags(c: *Ctx, kind: Live) void {
    c.e.setcc_mem(x.CC_S, x.mem(x.RBX, OFF_N));
    c.e.setcc_mem(x.CC_E, x.mem(x.RBX, OFF_Z));
    if (kind == .logical) {
        c.e.store_imm8(x.mem(x.RBX, OFF_C), 0);
        c.e.store_imm8(x.mem(x.RBX, OFF_V), 0);
    } else {
        c.e.setcc_mem(if (kind == .add) x.CC_B else x.CC_AE, x.mem(x.RBX, OFF_C));
        c.e.setcc_mem(x.CC_O, x.mem(x.RBX, OFF_V));
    }
    c.next_live = kind;
}

fn fused_cc(cond: u32, live: Live) ?u4 {
    if (live == .none or cond >= 14) {
        return null;
    }
    if (live != .sub and (cond == 8 or cond == 9)) {
        return null;
    }
    return switch (cond) {
        0 => x.CC_E,
        1 => x.CC_NE,
        2 => if (live == .sub) x.CC_AE else x.CC_B,
        3 => if (live == .sub) x.CC_B else x.CC_AE,
        4 => x.CC_S,
        5 => x.CC_NS,
        6 => x.CC_O,
        7 => x.CC_NO,
        8 => x.CC_A,
        9 => x.CC_BE,
        10 => x.CC_GE,
        11 => x.CC_L,
        12 => x.CC_G,
        else => x.CC_LE,
    };
}

fn cond_cc(c: *Ctx, cond: u32, live: Live) u4 {
    if (cond >= 14) {
        c.e.alu_rr(x.CMP, false, x.RAX, x.RAX);
        return x.CC_E;
    }
    if (fused_cc(cond, live)) |cc| {
        return cc;
    }
    const n = x.mem(x.RBX, OFF_N);
    const z = x.mem(x.RBX, OFF_Z);
    const cf = x.mem(x.RBX, OFF_C);
    const v = x.mem(x.RBX, OFF_V);
    switch (cond >> 1) {
        0 => c.e.load(1, x.RAX, z),
        1 => c.e.load(1, x.RAX, cf),
        2 => c.e.load(1, x.RAX, n),
        3 => c.e.load(1, x.RAX, v),
        4 => {
            c.e.load(1, x.RAX, cf);
            c.e.load(1, x.RCX, z);
            c.e.alu_ri(x.XOR, false, x.RCX, 1);
            c.e.alu_rr(x.AND, false, x.RAX, x.RCX);
        },
        5 => {
            c.e.load(1, x.RAX, n);
            c.e.load(1, x.RCX, v);
            c.e.alu_rr(x.XOR, false, x.RAX, x.RCX);
        },
        else => {
            c.e.load(1, x.RAX, n);
            c.e.load(1, x.RCX, v);
            c.e.alu_rr(x.XOR, false, x.RAX, x.RCX);
            c.e.load(1, x.RCX, z);
            c.e.alu_rr(x.OR, false, x.RAX, x.RCX);
        },
    }
    c.e.test_rr(false, x.RAX, x.RAX);
    const invert = if (cond < 10) (cond & 1) != 0 else (cond & 1) == 0;
    return if (invert) x.CC_E else x.CC_NE;
}

fn account(c: *Ctx) void {
    const pending = c.count - c.flushed;
    if (pending != 0) {
        c.e.alu_mi(x.ADD, true, x.mem(x.RBX, OFF_COUNTER), @intCast(pending));
    }
    c.e.alu_mi(x.SUB, true, x.mem(x.R13, 0), @intCast(c.count));
    c.e.jcc_abs(x.CC_LE, c.exit_stub);
}

pub fn exit_plain(c: *Ctx) void {
    const pending = c.count - c.flushed;
    if (pending != 0) {
        c.e.alu_mi(x.ADD, true, x.mem(x.RBX, OFF_COUNTER), @intCast(pending));
    }
    c.e.alu_mi(x.SUB, true, x.mem(x.R13, 0), @intCast(c.count));
    c.e.jmp_abs(c.exit_stub);
}

pub fn exit_imm(c: *Ctx, target: u64) void {
    if (fits_i32(target, true)) |small| {
        c.e.store_imm32(x.mem(x.RBX, OFF_PC), small);
    } else {
        c.e.mov_ri(x.RAX, target);
        c.e.store(8, x.mem(x.RBX, OFF_PC), x.RAX);
    }
    account(c);
    const site = c.e.jmp();
    c.e.mov_ri(x.RAX, c.e.address_of(site));
    c.e.store(8, x.mem(x.R13, 8), x.RAX);
    c.e.jmp_abs(c.exit_stub);
}

fn exit_reg(c: *Ctx, host: u4) void {
    c.e.store(8, x.mem(x.RBX, OFF_PC), host);
    account(c);
    c.e.mov_rr(true, x.RAX, host);
    c.e.shift_ri(x.SHR, true, x.RAX, 2);
    c.e.alu_ri(x.AND, false, x.RAX, 4095);
    c.e.shift_ri(x.SHL, false, x.RAX, 4);
    c.e.mov_ri(x.RCX, c.ibtc);
    c.e.alu_rm(x.CMP, true, host, x.mem_index(x.RCX, x.RAX, 0, 0));
    c.e.jcc_abs(x.CC_NE, c.exit_stub);
    c.e.jmp_mem(x.mem_index(x.RCX, x.RAX, 0, 8));
}

fn apply_shift(c: *Ctx, kind: u32, w: bool, reg: u4, amount: u32) void {
    if (amount == 0) {
        return;
    }
    const op: u8 = switch (kind) {
        0 => x.SHL,
        1 => x.SHR,
        2 => x.SAR,
        else => x.ROR,
    };
    c.e.shift_ri(op, w, reg, @intCast(amount));
}

fn branch(c: *Ctx) bool {
    const inst = c.inst;
    const top = (inst >> 26) & 0x3F;
    if (top == 0x05 or top == 0x25) {
        const target = c.pc +% (a64.sext(inst & 0x3FFFFFF, 26) << 2);
        if (top == 0x25) {
            c.e.mov_ri(x.RAX, c.pc +% 4);
            c.e.store(8, xm(30), x.RAX);
        }
        exit_imm(c, target);
        c.ended = true;
        return true;
    }
    if (((inst >> 25) & 0x7F) == 0x2A and ((inst >> 4) & 1) == 0) {
        const target = c.pc +% (a64.sext((inst >> 5) & 0x7FFFF, 19) << 2);
        const cc = cond_cc(c, inst & 0xF, c.live);
        const taken = c.e.jcc(cc);
        exit_imm(c, c.pc +% 4);
        c.e.patch(taken);
        exit_imm(c, target);
        c.ended = true;
        return true;
    }
    if (((inst >> 25) & 0x3F) == 0x1A) {
        const is64 = (inst >> 31) != 0;
        const nonzero = ((inst >> 24) & 1) != 0;
        const target = c.pc +% (a64.sext((inst >> 5) & 0x7FFFF, 19) << 2);
        ld(c, x.RAX, inst & 0x1F, is64);
        c.e.test_rr(is64, x.RAX, x.RAX);
        const taken = c.e.jcc(if (nonzero) x.CC_NE else x.CC_E);
        exit_imm(c, c.pc +% 4);
        c.e.patch(taken);
        exit_imm(c, target);
        c.ended = true;
        return true;
    }
    if (((inst >> 25) & 0x3F) == 0x1B) {
        const bit = ((inst >> 31) << 5) | ((inst >> 19) & 0x1F);
        const nonzero = ((inst >> 24) & 1) != 0;
        const target = c.pc +% (a64.sext((inst >> 5) & 0x3FFF, 14) << 2);
        ld(c, x.RAX, inst & 0x1F, true);
        if (bit < 32) {
            c.e.test_ri(false, x.RAX, @as(u32, 1) << @as(u5, @intCast(bit)));
        } else {
            c.e.mov_ri(x.RCX, @as(u64, 1) << @as(u6, @intCast(bit)));
            c.e.test_rr(true, x.RAX, x.RCX);
        }
        const taken = c.e.jcc(if (nonzero) x.CC_NE else x.CC_E);
        exit_imm(c, c.pc +% 4);
        c.e.patch(taken);
        exit_imm(c, target);
        c.ended = true;
        return true;
    }
    if (((inst >> 25) & 0x7F) == 0x6B) {
        const opc = (inst >> 21) & 0xF;
        const rn = (inst >> 5) & 0x1F;
        if (((inst >> 16) & 0x1F) != 0x1F or (inst & 0x1F) != 0 or opc > 2) {
            return false;
        }
        ld(c, x.RDX, rn, true);
        if (opc == 1) {
            c.e.mov_ri(x.RAX, c.pc +% 4);
            c.e.store(8, xm(30), x.RAX);
        }
        exit_reg(c, x.RDX);
        c.ended = true;
        return true;
    }
    if (((inst >> 22) & 0x3FF) == 0x354 and ((inst >> 19) & 3) == 0) {
        return true;
    }
    if (((inst >> 22) & 0x3FF) == 0x354) {
        return system_register(c);
    }
    return false;
}

fn system_register(c: *Ctx) bool {
    const inst = c.inst;
    const load = ((inst >> 21) & 1) != 0;
    const op0 = (inst >> 19) & 3;
    const op1 = (inst >> 16) & 7;
    const crn = (inst >> 12) & 0xF;
    const crm = (inst >> 8) & 0xF;
    const op2 = (inst >> 5) & 7;
    const rt = inst & 0x1F;
    if (op0 != 3 or op1 != 3 or crn != 13 or crm != 0) {
        return false;
    }
    if (load and op2 == 2) {
        c.e.load(8, x.RAX, x.mem(x.RBX, OFF_TPIDR));
        st(c, rt, x.RAX);
        return true;
    }
    if (load and op2 == 3) {
        c.e.load(8, x.RAX, x.mem(x.RBX, OFF_TPIDRRO));
        st(c, rt, x.RAX);
        return true;
    }
    return false;
}

fn data_immediate(c: *Ctx) bool {
    const inst = c.inst;
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const is64 = (inst >> 31) != 0;
    const group = (inst >> 23) & 0x7;
    switch (group) {
        0, 1 => {
            const immlo = (inst >> 29) & 3;
            const immhi = (inst >> 5) & 0x7FFFF;
            const imm = a64.sext((immhi << 2) | immlo, 21);
            var value: u64 = 0;
            if (is64) {
                value = (c.pc & ~@as(u64, 0xFFF)) +% (imm << 12);
            } else {
                value = (c.pc +% imm) & 0xFFFFFFFF;
            }
            c.e.mov_ri(x.RAX, value);
            st(c, rd, x.RAX);
            return true;
        },
        2 => {
            const subtract = ((inst >> 30) & 1) != 0;
            const set = ((inst >> 29) & 1) != 0;
            var imm: u32 = (inst >> 10) & 0xFFF;
            if (((inst >> 22) & 1) != 0) {
                imm = imm << 12;
            }
            ld_sp(c, x.RAX, rn, is64);
            if (set and rd == 31 and subtract) {
                c.e.alu_ri(x.CMP, is64, x.RAX, @intCast(imm));
                emit_flags(c, .sub);
                return true;
            }
            c.e.alu_ri(if (subtract) x.SUB else x.ADD, is64, x.RAX, @intCast(imm));
            if (set) {
                emit_flags(c, if (subtract) .sub else .add);
                st(c, rd, x.RAX);
            } else {
                st_sp(c, rd, x.RAX);
            }
            return true;
        },
        4 => {
            const opc = (inst >> 29) & 3;
            const n = (inst >> 22) & 1;
            if (!is64 and n != 0) {
                return false;
            }
            const immr = (inst >> 16) & 0x3F;
            const imms = (inst >> 10) & 0x3F;
            const masks = if (a64.decode_bitmasks(n, imms, immr, if (is64) 64 else 32, true)) |value| value else return false;
            ld(c, x.RAX, rn, is64);
            const op: u8 = switch (opc) {
                1 => x.OR,
                2 => x.XOR,
                else => x.AND,
            };
            alu_const(c, op, is64, x.RAX, masks.wmask, x.RCX);
            if (opc == 3) {
                emit_flags(c, .logical);
                st(c, rd, x.RAX);
            } else {
                st_sp(c, rd, x.RAX);
            }
            return true;
        },
        5 => {
            const opc = (inst >> 29) & 3;
            const hw = (inst >> 21) & 3;
            if ((!is64 and hw >= 2) or opc == 1) {
                return false;
            }
            const shift: u6 = @intCast(hw * 16);
            const imm: u64 = @as(u64, (inst >> 5) & 0xFFFF) << shift;
            if (opc == 0) {
                c.e.mov_ri(x.RAX, ~imm & mask_of(is64));
            } else if (opc == 2) {
                c.e.mov_ri(x.RAX, imm);
            } else {
                ld(c, x.RAX, rd, is64);
                alu_const(c, x.AND, is64, x.RAX, ~(@as(u64, 0xFFFF) << shift), x.RCX);
                alu_const(c, x.OR, is64, x.RAX, imm, x.RCX);
            }
            st(c, rd, x.RAX);
            return true;
        },
        6 => {
            const opc = (inst >> 29) & 3;
            const n = (inst >> 22) & 1;
            if (is64 != (n != 0) or opc == 3) {
                return false;
            }
            const immr = (inst >> 16) & 0x3F;
            const imms = (inst >> 10) & 0x3F;
            const datasize: u32 = if (is64) 64 else 32;
            if (!is64 and ((immr & 0x20) != 0 or (imms & 0x20) != 0)) {
                return false;
            }
            const masks = if (a64.decode_bitmasks(n, imms, immr, datasize, false)) |value| value else return false;
            const full = mask_of(is64);
            const field = masks.wmask & masks.tmask;
            ld(c, x.RAX, rn, is64);
            if (opc == 0) {
                ld(c, x.RCX, rn, is64);
                if (imms != datasize - 1) {
                    c.e.shift_ri(x.SHL, is64, x.RCX, @intCast(datasize - 1 - imms));
                }
                c.e.shift_ri(x.SAR, is64, x.RCX, @intCast(datasize - 1));
            }
            if (immr != 0) {
                c.e.shift_ri(x.ROR, is64, x.RAX, @intCast(immr));
            }
            alu_const(c, x.AND, is64, x.RAX, field, x.R9);
            if (opc == 0) {
                alu_const(c, x.AND, is64, x.RCX, ~masks.tmask & full, x.R9);
                c.e.alu_rr(x.OR, is64, x.RAX, x.RCX);
            } else if (opc == 1) {
                ld(c, x.RCX, rd, is64);
                alu_const(c, x.AND, is64, x.RCX, ~field & full, x.R9);
                c.e.alu_rr(x.OR, is64, x.RAX, x.RCX);
            }
            st(c, rd, x.RAX);
            return true;
        },
        7 => {
            const rm = (inst >> 16) & 0x1F;
            const lsb = (inst >> 10) & 0x3F;
            const n = (inst >> 22) & 1;
            if (is64 != (n != 0) or (!is64 and lsb >= 32)) {
                return false;
            }
            ld(c, x.RAX, rm, is64);
            if (lsb != 0) {
                ld(c, x.RCX, rn, is64);
                c.e.shrd_ri(is64, x.RAX, x.RCX, @intCast(lsb));
            }
            st(c, rd, x.RAX);
            return true;
        },
        else => return false,
    }
}

fn load_shifted(c: *Ctx, host: u4, rm: u32, kind: u32, amount: u32, is64: bool) void {
    ld(c, host, rm, is64);
    apply_shift(c, kind, is64, host, amount);
}

fn load_extended(c: *Ctx, host: u4, rm: u32, option: u32, amount: u32, is64: bool) void {
    ld(c, host, rm, true);
    switch (option) {
        0 => c.e.movzx_rr(1, host, host),
        1 => c.e.movzx_rr(2, host, host),
        2 => c.e.movzx_rr(4, host, host),
        4 => c.e.movsx_rr(1, true, host, host),
        5 => c.e.movsx_rr(2, true, host, host),
        6 => c.e.movsx_rr(4, true, host, host),
        else => {},
    }
    if (amount != 0) {
        c.e.shift_ri(x.SHL, true, host, @intCast(amount));
    }
    _ = is64;
}

fn data_register(c: *Ctx) bool {
    const inst = c.inst;
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rm = (inst >> 16) & 0x1F;
    const is64 = (inst >> 31) != 0;
    const bits28_24 = (inst >> 24) & 0x1F;
    if (bits28_24 == 0x0A) {
        const opc = (inst >> 29) & 3;
        const invert = ((inst >> 21) & 1) != 0;
        const kind = (inst >> 22) & 3;
        const amount = (inst >> 10) & 0x3F;
        if (!is64 and amount >= 32) {
            return false;
        }
        if (opc == 1 and rn == 31 and amount == 0 and !invert) {
            ld(c, x.RAX, rm, is64);
            st(c, rd, x.RAX);
            return true;
        }
        load_shifted(c, x.RCX, rm, kind, amount, is64);
        if (invert) {
            c.e.unary(x.NOT, is64, x.RCX);
        }
        ld(c, x.RAX, rn, is64);
        const op: u8 = switch (opc) {
            1 => x.OR,
            2 => x.XOR,
            else => x.AND,
        };
        c.e.alu_rr(op, is64, x.RAX, x.RCX);
        if (opc == 3) {
            if (rd == 31) {
                c.e.test_rr(is64, x.RAX, x.RAX);
            }
            emit_flags(c, .logical);
        }
        st(c, rd, x.RAX);
        return true;
    }
    if (bits28_24 == 0x0B) {
        const subtract = ((inst >> 30) & 1) != 0;
        const set = ((inst >> 29) & 1) != 0;
        const extended = ((inst >> 21) & 1) != 0;
        if (!extended) {
            const kind = (inst >> 22) & 3;
            const amount = (inst >> 10) & 0x3F;
            if (kind == 3 or (!is64 and amount >= 32)) {
                return false;
            }
            load_shifted(c, x.RCX, rm, kind, amount, is64);
            ld(c, x.RAX, rn, is64);
        } else {
            const option = (inst >> 13) & 7;
            const amount = (inst >> 10) & 7;
            if (amount > 4) {
                return false;
            }
            load_extended(c, x.RCX, rm, option, amount, is64);
            ld_sp(c, x.RAX, rn, is64);
        }
        if (set and rd == 31 and subtract) {
            c.e.alu_rr(x.CMP, is64, x.RAX, x.RCX);
            emit_flags(c, .sub);
            return true;
        }
        c.e.alu_rr(if (subtract) x.SUB else x.ADD, is64, x.RAX, x.RCX);
        if (set) {
            emit_flags(c, if (subtract) .sub else .add);
            st(c, rd, x.RAX);
        } else if (extended) {
            st_sp(c, rd, x.RAX);
        } else {
            st(c, rd, x.RAX);
        }
        return true;
    }
    if (bits28_24 == 0x1A and ((inst >> 29) & 1) == 0 and ((inst >> 21) & 0x7) == 0x6) {
        const opcode = (inst >> 10) & 0x3F;
        if (((inst >> 30) & 1) != 0) {
            if (rm != 0) {
                return false;
            }
            if ((opcode == 2 and !is64) or (opcode == 3 and is64)) {
                ld(c, x.RAX, rn, is64);
                c.e.bswap(is64, x.RAX);
                st(c, rd, x.RAX);
                return true;
            }
            if (opcode == 4) {
                const size: u32 = if (is64) 64 else 32;
                ld(c, x.RAX, rn, is64);
                c.e.mov_ri(x.RDX, 0xFFFFFFFFFFFFFFFF);
                c.e.bsr(is64, x.RCX, x.RAX);
                c.e.cmov(x.CC_E, true, x.RCX, x.RDX);
                c.e.mov_ri(x.RAX, size - 1);
                c.e.alu_rr(x.SUB, true, x.RAX, x.RCX);
                st(c, rd, x.RAX);
                return true;
            }
            return false;
        }
        if (opcode >= 8 and opcode <= 11) {
            ld(c, x.RAX, rn, is64);
            ld(c, x.RCX, rm, is64);
            const op: u8 = switch (opcode) {
                8 => x.SHL,
                9 => x.SHR,
                10 => x.SAR,
                else => x.ROR,
            };
            c.e.shift_cl(op, is64, x.RAX);
            st(c, rd, x.RAX);
            return true;
        }
        if (opcode == 2 or opcode == 3) {
            ld(c, x.RAX, rn, is64);
            ld(c, x.RCX, rm, is64);
            c.e.test_rr(is64, x.RCX, x.RCX);
            const zero = c.e.jcc(x.CC_E);
            if (opcode == 3) {
                c.e.alu_ri(x.CMP, is64, x.RCX, -1);
                const normal = c.e.jcc(x.CC_NE);
                c.e.unary(x.NEG, is64, x.RAX);
                const done_negate = c.e.jmp();
                c.e.patch(normal);
                c.e.sign_extend_accumulator(is64);
                c.e.unary(x.IDIV, is64, x.RCX);
                const done_divide = c.e.jmp();
                c.e.patch(zero);
                c.e.mov_ri(x.RAX, 0);
                c.e.patch(done_negate);
                c.e.patch(done_divide);
            } else {
                c.e.mov_ri(x.RDX, 0);
                c.e.unary(x.DIV, is64, x.RCX);
                const done_divide = c.e.jmp();
                c.e.patch(zero);
                c.e.mov_ri(x.RAX, 0);
                c.e.patch(done_divide);
            }
            st(c, rd, x.RAX);
            return true;
        }
        return false;
    }
    if (bits28_24 == 0x1A) {
        const sub_group = (inst >> 21) & 7;
        const subtract = ((inst >> 30) & 1) != 0;
        const set = ((inst >> 29) & 1) != 0;
        if (sub_group == 2 and set) {
            const nzcv = inst & 0xF;
            const cond = (inst >> 12) & 0xF;
            const cc = cond_cc(c, cond, c.live);
            ld(c, x.RAX, rn, is64);
            if (((inst >> 11) & 1) != 0) {
                c.e.mov_ri(x.RCX, rm);
            } else {
                ld(c, x.RCX, rm, is64);
            }
            const skip = c.e.jcc(cc ^ 1);
            if (subtract) {
                c.e.alu_rr(x.CMP, is64, x.RAX, x.RCX);
            } else {
                c.e.alu_rr(x.ADD, is64, x.RAX, x.RCX);
            }
            emit_flags(c, if (subtract) .sub else .add);
            const done = c.e.jmp();
            c.e.patch(skip);
            c.e.store_imm8(x.mem(x.RBX, OFF_N), @intCast((nzcv >> 3) & 1));
            c.e.store_imm8(x.mem(x.RBX, OFF_Z), @intCast((nzcv >> 2) & 1));
            c.e.store_imm8(x.mem(x.RBX, OFF_C), @intCast((nzcv >> 1) & 1));
            c.e.store_imm8(x.mem(x.RBX, OFF_V), @intCast(nzcv & 1));
            c.e.patch(done);
            c.next_live = .none;
            return true;
        }
        if (sub_group != 4 or set) {
            return false;
        }
        const cond = (inst >> 12) & 0xF;
        const op2 = (inst >> 10) & 3;
        if (op2 > 1) {
            return false;
        }
        const negate = subtract and op2 == 1;
        if (negate) {
            ld(c, x.R8, rn, is64);
            ld(c, x.R9, rm, is64);
            c.e.unary(x.NEG, is64, x.R9);
            const cc = cond_cc(c, cond, .none);
            c.e.cmov(cc, is64, x.R9, x.R8);
            st(c, rd, x.R9);
            return true;
        }
        const cc = cond_cc(c, cond, c.live);
        ld(c, x.R8, rn, is64);
        ld(c, x.R9, rm, is64);
        if (op2 == 0 and subtract) {
            c.e.unary(x.NOT, is64, x.R9);
        } else if (op2 == 1) {
            c.e.lea(is64, x.R9, x.mem(x.R9, 1));
        }
        c.e.cmov(cc, is64, x.R9, x.R8);
        st(c, rd, x.R9);
        return true;
    }
    if (bits28_24 == 0x1B) {
        const ra = (inst >> 10) & 0x1F;
        const op31 = (inst >> 21) & 7;
        const o0 = (inst >> 15) & 1;
        switch (op31) {
            0 => {
                ld(c, x.RAX, rn, is64);
                ld(c, x.RCX, rm, is64);
                c.e.imul_rr(is64, x.RAX, x.RCX);
                if (ra != 31 or o0 != 0) {
                    ld(c, x.RCX, ra, is64);
                    if (o0 == 0) {
                        c.e.alu_rr(x.ADD, is64, x.RAX, x.RCX);
                    } else {
                        c.e.alu_rr(x.SUB, is64, x.RCX, x.RAX);
                        c.e.mov_rr(is64, x.RAX, x.RCX);
                    }
                }
                st(c, rd, x.RAX);
                return true;
            },
            1, 5 => {
                ld(c, x.RAX, rn, false);
                ld(c, x.RCX, rm, false);
                if (op31 == 1) {
                    c.e.movsx_rr(4, true, x.RAX, x.RAX);
                    c.e.movsx_rr(4, true, x.RCX, x.RCX);
                }
                c.e.imul_rr(true, x.RAX, x.RCX);
                if (ra != 31 or o0 != 0) {
                    ld(c, x.RCX, ra, true);
                    if (o0 == 0) {
                        c.e.alu_rr(x.ADD, true, x.RAX, x.RCX);
                    } else {
                        c.e.alu_rr(x.SUB, true, x.RCX, x.RAX);
                        c.e.mov_rr(true, x.RAX, x.RCX);
                    }
                }
                st(c, rd, x.RAX);
                return true;
            },
            2, 6 => {
                ld(c, x.RAX, rn, true);
                ld(c, x.RCX, rm, true);
                c.e.unary(if (op31 == 2) x.IMUL1 else x.MUL, true, x.RCX);
                st(c, rd, x.RDX);
                return true;
            },
            else => return false,
        }
    }
    return false;
}

fn add_stub(c: *Ctx, jcc_at: usize, write: bool) void {
    c.stubs[c.stub_count] = .{ .jcc_at = jcc_at, .return_to = 0, .inst = c.inst, .pc = c.pc, .write = write };
    c.stub_count = c.stub_count + 1;
}

fn emit_tlb(c: *Ctx, write: bool, bytes: u32) void {
    const offset: i32 = if (write) TLB_WRITE_OFFSET else 0;
    c.e.mov_rr(true, x.RCX, x.RAX);
    c.e.shift_ri(x.SHR, true, x.RCX, 12);
    c.e.mov_rr(false, x.RDX, x.RCX);
    c.e.alu_ri(x.AND, false, x.RDX, TLB_ENTRIES - 1);
    c.e.shift_ri(x.SHL, false, x.RDX, 4);
    c.e.alu_rm(x.CMP, true, x.RCX, x.mem_index(x.R12, x.RDX, 0, offset));
    add_stub(c, c.e.jcc(x.CC_NE), write);
    c.e.load(8, x.RDX, x.mem_index(x.R12, x.RDX, 0, offset + 8));
    if (bytes > 1) {
        c.e.mov_rr(false, x.RCX, x.RAX);
        c.e.alu_ri(x.AND, false, x.RCX, 0xFFF);
        c.e.alu_ri(x.CMP, false, x.RCX, @intCast(0x1000 - bytes));
        add_stub(c, c.e.jcc(x.CC_A), write);
    }
}

fn host_at(extra: i32) x.Mem {
    return x.mem_index(x.RDX, x.RAX, 0, extra);
}

fn single_valid(size_field: u32, opc: u32, v: bool) bool {
    if (v) {
        if ((opc & 2) != 0 and size_field != 0) {
            return false;
        }
        return true;
    }
    if (opc >= 2 and size_field == 3) {
        return opc == 2;
    }
    if (opc == 3 and size_field > 1) {
        return false;
    }
    return true;
}

fn single_prepare(c: *Ctx, size_field: u32, opc: u32, v: bool, rt: u32) void {
    if (v) {
        if ((opc & 1) == 0 and (opc & 2) == 0) {
            c.e.load(8, x.R8, qm(rt, 0));
        }
        return;
    }
    if (opc == 0) {
        ld(c, x.R8, rt, true);
    }
    _ = size_field;
}

fn single_access(c: *Ctx, size_field: u32, opc: u32, v: bool, rt: u32) void {
    if (v) {
        const wide = (opc & 2) != 0;
        const load = (opc & 1) != 0;
        const bytes: u32 = if (wide) 16 else (@as(u32, 1) << @as(u5, @intCast(size_field)));
        if (wide) {
            if (load) {
                c.e.movups_load(0, host_at(0));
                c.e.movups_store(qm(rt, 0), 0);
            } else {
                c.e.movups_load(0, qm(rt, 0));
                c.e.movups_store(host_at(0), 0);
            }
        } else if (load) {
            c.e.load(bytes, x.RCX, host_at(0));
            c.e.store(8, qm(rt, 0), x.RCX);
            c.e.store_imm32(qm(rt, 8), 0);
        } else {
            c.e.store(bytes, host_at(0), x.R8);
        }
        return;
    }
    const bytes: u32 = @as(u32, 1) << @as(u5, @intCast(size_field));
    switch (opc) {
        0 => c.e.store(bytes, host_at(0), x.R8),
        1 => {
            c.e.load(bytes, x.RCX, host_at(0));
            st(c, rt, x.RCX);
        },
        2 => {
            c.e.load_signed(bytes, true, x.RCX, host_at(0));
            st(c, rt, x.RCX);
        },
        else => {
            c.e.load_signed(bytes, false, x.RCX, host_at(0));
            st(c, rt, x.RCX);
        },
    }
}

fn single_bytes(size_field: u32, opc: u32, v: bool) u32 {
    if (v and (opc & 2) != 0) {
        return 16;
    }
    return @as(u32, 1) << @as(u5, @intCast(size_field));
}

fn single_is_write(opc: u32, v: bool) bool {
    if (v) {
        return (opc & 1) == 0;
    }
    return opc == 0;
}

fn load_store_register(c: *Ctx) bool {
    const inst = c.inst;
    const size_field = inst >> 30;
    const v = ((inst >> 26) & 1) != 0;
    const opc = (inst >> 22) & 3;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    if (!single_valid(size_field, opc, v) or c.stub_count + 2 > STUB_LIMIT) {
        return false;
    }
    var scale = size_field;
    if (v and (opc & 2) != 0 and size_field == 0) {
        scale = 4;
    }
    const prefetch = !v and opc == 2 and size_field == 3;
    const write = single_is_write(opc, v);
    const bytes = single_bytes(size_field, opc, v);
    if (((inst >> 24) & 1) != 0) {
        const imm: u64 = @as(u64, (inst >> 10) & 0xFFF) << @as(u6, @intCast(scale));
        if (prefetch) {
            return true;
        }
        ld_sp(c, x.RAX, rn, true);
        if (imm != 0) {
            c.e.alu_ri(x.ADD, true, x.RAX, @intCast(imm));
        }
        single_prepare(c, size_field, opc, v, rt);
        emit_tlb(c, write, bytes);
        single_access(c, size_field, opc, v, rt);
        return true;
    }
    if (((inst >> 21) & 1) == 0) {
        const imm = a64.sext((inst >> 12) & 0x1FF, 9);
        const mode = (inst >> 10) & 3;
        if (prefetch) {
            return mode == 0 or mode == 2;
        }
        const signed_imm: i32 = @intCast(@as(i64, @bitCast(imm)));
        ld_sp(c, x.RSI, rn, true);
        if (mode == 1) {
            c.e.mov_rr(true, x.RAX, x.RSI);
        } else {
            c.e.lea(true, x.RAX, x.mem(x.RSI, signed_imm));
        }
        single_prepare(c, size_field, opc, v, rt);
        emit_tlb(c, write, bytes);
        single_access(c, size_field, opc, v, rt);
        if (mode == 1) {
            c.e.lea(true, x.RSI, x.mem(x.RSI, signed_imm));
            st_sp(c, rn, x.RSI);
        } else if (mode == 3) {
            st_sp(c, rn, x.RAX);
        }
        return true;
    }
    const mode = (inst >> 10) & 3;
    if (mode != 2) {
        return false;
    }
    const rm = (inst >> 16) & 0x1F;
    const option = (inst >> 13) & 7;
    const shifted = ((inst >> 12) & 1) != 0;
    if ((option & 2) == 0) {
        return false;
    }
    if (prefetch) {
        return true;
    }
    const amount: u32 = if (shifted) scale else 0;
    load_extended(c, x.RCX, rm, option, amount, true);
    ld_sp(c, x.RAX, rn, true);
    c.e.alu_rr(x.ADD, true, x.RAX, x.RCX);
    single_prepare(c, size_field, opc, v, rt);
    emit_tlb(c, write, bytes);
    single_access(c, size_field, opc, v, rt);
    return true;
}

fn load_store_pair(c: *Ctx) bool {
    const inst = c.inst;
    const opc = inst >> 30;
    const v = ((inst >> 26) & 1) != 0;
    const load = ((inst >> 22) & 1) != 0;
    const mode = (inst >> 23) & 3;
    const imm = a64.sext((inst >> 15) & 0x7F, 7);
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
    if (c.stub_count + 2 > STUB_LIMIT) {
        return false;
    }
    const offset: i32 = @intCast(@as(i64, @bitCast(imm << @as(u6, @intCast(scale)))));
    const stride: u32 = @as(u32, 1) << @as(u5, @intCast(scale));
    const stride_i: i32 = @intCast(stride);
    ld_sp(c, x.RSI, rn, true);
    if (mode == 1) {
        c.e.mov_rr(true, x.RAX, x.RSI);
    } else {
        c.e.lea(true, x.RAX, x.mem(x.RSI, offset));
    }
    if (!load) {
        if (v) {
            if (stride < 16) {
                c.e.load(8, x.R8, qm(rt, 0));
                c.e.load(8, x.R9, qm(rt2, 0));
            }
        } else {
            ld(c, x.R8, rt, true);
            ld(c, x.R9, rt2, true);
        }
    }
    emit_tlb(c, !load, stride * 2);
    if (v) {
        if (stride == 16) {
            if (load) {
                c.e.movups_load(0, host_at(0));
                c.e.movups_store(qm(rt, 0), 0);
                c.e.movups_load(0, host_at(stride_i));
                c.e.movups_store(qm(rt2, 0), 0);
            } else {
                c.e.movups_load(0, qm(rt, 0));
                c.e.movups_store(host_at(0), 0);
                c.e.movups_load(0, qm(rt2, 0));
                c.e.movups_store(host_at(stride_i), 0);
            }
        } else if (load) {
            c.e.load(stride, x.RCX, host_at(0));
            c.e.store(8, qm(rt, 0), x.RCX);
            c.e.store_imm32(qm(rt, 8), 0);
            c.e.load(stride, x.RCX, host_at(stride_i));
            c.e.store(8, qm(rt2, 0), x.RCX);
            c.e.store_imm32(qm(rt2, 8), 0);
        } else {
            c.e.store(stride, host_at(0), x.R8);
            c.e.store(stride, host_at(stride_i), x.R9);
        }
    } else if (load) {
        if (opc == 1) {
            c.e.load_signed(4, true, x.RCX, host_at(0));
            c.e.load_signed(4, true, x.RDI, host_at(stride_i));
        } else {
            c.e.load(stride, x.RCX, host_at(0));
            c.e.load(stride, x.RDI, host_at(stride_i));
        }
        st(c, rt, x.RCX);
        st(c, rt2, x.RDI);
    } else {
        c.e.store(stride, host_at(0), x.R8);
        c.e.store(stride, host_at(stride_i), x.R9);
    }
    if (mode == 1) {
        c.e.lea(true, x.RSI, x.mem(x.RSI, offset));
        st_sp(c, rn, x.RSI);
    } else if (mode == 3) {
        st_sp(c, rn, x.RAX);
    }
    return true;
}

fn load_literal(c: *Ctx) bool {
    const inst = c.inst;
    const opc = inst >> 30;
    const v = ((inst >> 26) & 1) != 0;
    const rt = inst & 0x1F;
    if ((v and opc == 3) or (!v and opc == 3) or c.stub_count + 2 > STUB_LIMIT) {
        return false;
    }
    const address = c.pc +% (a64.sext((inst >> 5) & 0x7FFFF, 19) << 2);
    c.e.mov_ri(x.RAX, address);
    if (v) {
        const bytes: u32 = @as(u32, 4) << @as(u5, @intCast(opc));
        emit_tlb(c, false, bytes);
        if (bytes == 16) {
            c.e.movups_load(0, host_at(0));
            c.e.movups_store(qm(rt, 0), 0);
        } else {
            c.e.load(bytes, x.RCX, host_at(0));
            c.e.store(8, qm(rt, 0), x.RCX);
            c.e.store_imm32(qm(rt, 8), 0);
        }
        return true;
    }
    const bytes: u32 = if (opc == 1) 8 else 4;
    emit_tlb(c, false, bytes);
    if (opc == 2) {
        c.e.load_signed(4, true, x.RCX, host_at(0));
    } else {
        c.e.load(bytes, x.RCX, host_at(0));
    }
    st(c, rt, x.RCX);
    return true;
}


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
        var fused: u32 = 0;
        if (opcode == 0x1A and !u) {
            sse = if (high) 0x5C else 0x58;
        } else if (opcode == 0x1B and u) {
            sse = 0x59;
        } else if (opcode == 0x1F and u and !high) {
            sse = 0x5E;
        } else if (opcode == 0x19 and !u) {
            sse = 0x59;
            fused = if (high) 2 else 1;
        } else {
            return false;
        }
        vec_load(c, 0, rn);
        vec_load(c, 1, rm);
        c.e.sse_reg(prefix, false, sse, 0, 1);
        if (fused == 1) {
            vec_load(c, 2, rd);
            c.e.sse_reg(prefix, false, 0x58, 0, 2);
        } else if (fused == 2) {
            vec_load(c, 2, rd);
            c.e.sse_reg(prefix, false, 0x5C, 2, 0);
            vec_store(c, rd, 2, q);
            return true;
        }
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
    return false;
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

fn simd_vector(c: *Ctx) bool {
    const inst = c.inst;
    if (((inst >> 31) & 1) != 0 or ((inst >> 24) & 0x1F) != 0x0E) {
        return false;
    }
    if (((inst >> 21) & 0xFF) == 0x70 and ((inst >> 15) & 1) == 0 and ((inst >> 10) & 1) == 1) {
        return simd_copy(c);
    }
    if (((inst >> 21) & 1) == 1 and ((inst >> 10) & 1) == 1) {
        return simd_three_same(c);
    }
    if (((inst >> 21) & 1) == 0 and ((inst >> 29) & 1) == 0 and ((inst >> 15) & 1) == 0 and ((inst >> 10) & 3) == 0) {
        return simd_table(c);
    }
    return false;
}

fn load_store_exclusive(c: *Ctx) bool {
    const inst = c.inst;
    const size_field = inst >> 30;
    const o2 = (inst >> 23) & 1;
    const load = ((inst >> 22) & 1) != 0;
    const o1 = (inst >> 21) & 1;
    const rs = (inst >> 16) & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rt = inst & 0x1F;
    if (o1 != 0 or c.stub_count + 2 > STUB_LIMIT) {
        return false;
    }
    const bytes: u32 = @as(u32, 1) << @intCast(size_field);
    if (o2 != 0) {
        ld_sp(c, x.RAX, rn, true);
        if (load) {
            emit_tlb(c, false, bytes);
            c.e.load(bytes, x.RCX, host_at(0));
            st(c, rt, x.RCX);
        } else {
            ld(c, x.R8, rt, true);
            emit_tlb(c, true, bytes);
            c.e.store(bytes, host_at(0), x.R8);
        }
        return true;
    }
    ld_sp(c, x.RAX, rn, true);
    if (load) {
        emit_tlb(c, false, bytes);
        c.e.load(bytes, x.RCX, host_at(0));
        st(c, rt, x.RCX);
        c.e.store(8, x.mem(x.RBX, OFF_EXCL_ADDR), x.RAX);
        c.e.store_imm8(x.mem(x.RBX, OFF_EXCL_VALID), 1);
        return true;
    }
    ld(c, x.R8, rt, true);
    c.e.alu_mi(x.CMP, false, x.mem(x.RBX, OFF_EXCL_VALID), 0);
    const failed_valid = c.e.jcc(x.CC_E);
    c.e.alu_rm(x.CMP, true, x.RAX, x.mem(x.RBX, OFF_EXCL_ADDR));
    const failed_address = c.e.jcc(x.CC_NE);
    emit_tlb(c, true, bytes);
    c.e.store(bytes, host_at(0), x.R8);
    c.e.store_imm32(xm(rs), 0);
    c.e.store_imm8(x.mem(x.RBX, OFF_EXCL_VALID), 0);
    const done = c.e.jmp();
    c.e.patch(failed_valid);
    c.e.patch(failed_address);
    if (rs != 31) {
        c.e.store_imm32(xm(rs), 1);
    }
    c.e.store_imm8(x.mem(x.RBX, OFF_EXCL_VALID), 0);
    c.e.patch(done);
    return true;
}

fn load_store(c: *Ctx) bool {
    const inst = c.inst;
    const kind = (inst >> 27) & 7;
    if (((inst >> 31) & 1) == 0 and ((inst >> 26) & 1) == 1 and (((inst >> 24) & 0x3F) == 0x0C or ((inst >> 24) & 0x3F) == 0x0D)) {
        return false;
    }
    switch (kind) {
        7 => return load_store_register(c),
        5 => return load_store_pair(c),
        3 => {
            if (((inst >> 24) & 1) != 0) {
                return false;
            }
            return load_literal(c);
        },
        1 => {
            if (((inst >> 26) & 1) != 0 or ((inst >> 24) & 1) != 0) {
                return false;
            }
            return load_store_exclusive(c);
        },
        else => return false,
    }
}

fn add_plain_stub(c: *Ctx, jcc_at: usize) void {
    c.stubs[c.stub_count] = .{ .jcc_at = jcc_at, .return_to = 0, .inst = c.inst, .pc = c.pc, .write = false, .fill = false };
    c.stub_count = c.stub_count + 1;
}

fn store_scalar_from_rax(c: *Ctx, rd: u32) void {
    c.e.store(8, qm(rd, 0), x.RAX);
    c.e.store_imm32(qm(rd, 8), 0);
}

fn float_prefix(ftype: u32) u8 {
    return if (ftype == 0) 0xF3 else 0xF2;
}

fn compare_prefix(ftype: u32) u8 {
    return if (ftype == 0) 0 else 0x66;
}

fn fp_scalar(c: *Ctx) bool {
    const inst = c.inst;
    const kind = (inst >> 24) & 0x1F;
    if ((kind != 0x1E and kind != 0x1F) or ((inst >> 29) & 3) != 0) {
        return false;
    }
    const ftype = (inst >> 22) & 3;
    const rd = inst & 0x1F;
    const rn = (inst >> 5) & 0x1F;
    const rm = (inst >> 16) & 0x1F;
    if (((inst >> 24) & 1) != 0 or ((inst >> 21) & 1) == 0 or c.stub_count + 2 > STUB_LIMIT) {
        return false;
    }
    if ((inst >> 31) != 0 and ((inst >> 10) & 0x3F) != 0) {
        return false;
    }
    if (((inst >> 10) & 0x3F) == 0) {
        return fp_convert_int(c);
    }
    if (ftype > 1) {
        return false;
    }
    const pfx = float_prefix(ftype);
    if (((inst >> 10) & 0x1F) == 0x10) {
        if (((inst >> 29) & 7) != 0) {
            return false;
        }
        const opcode = (inst >> 15) & 0x3F;
        switch (opcode) {
            0 => {
                c.e.load(if (ftype == 0) 4 else 8, x.RAX, qm(rn, 0));
                store_scalar_from_rax(c, rd);
                return true;
            },
            1, 2 => {
                c.e.load(if (ftype == 0) 4 else 8, x.RAX, qm(rn, 0));
                if (ftype == 0) {
                    c.e.alu_ri(if (opcode == 1) x.AND else x.XOR, false, x.RAX, if (opcode == 1) 0x7FFFFFFF else @bitCast(@as(u32, 0x80000000)));
                } else {
                    if (opcode == 1) {
                        c.e.mov_ri(x.RCX, 0x7FFFFFFFFFFFFFFF);
                        c.e.alu_rr(x.AND, true, x.RAX, x.RCX);
                    } else {
                        c.e.mov_ri(x.RCX, 0x8000000000000000);
                        c.e.alu_rr(x.XOR, true, x.RAX, x.RCX);
                    }
                }
                store_scalar_from_rax(c, rd);
                return true;
            },
            3 => {
                c.e.sse_mem(pfx, 0x10, 0, qm(rn, 0));
                c.e.sse_reg(pfx, false, 0x51, 0, 0);
                c.e.sse_reg(compare_prefix(ftype), false, 0x2E, 0, 0);
                add_plain_stub(c, c.e.jcc(x.CC_P));
                c.e.movq_from_xmm(ftype == 1, x.RAX, 0);
                store_scalar_from_rax(c, rd);
                return true;
            },
            4, 5 => {
                const target: u32 = if (opcode == 4) 0 else 1;
                if (target == ftype) {
                    return false;
                }
                c.e.sse_mem(pfx, 0x10, 0, qm(rn, 0));
                c.e.sse_reg(pfx, false, 0x5A, 0, 0);
                c.e.sse_reg(compare_prefix(target), false, 0x2E, 0, 0);
                add_plain_stub(c, c.e.jcc(x.CC_P));
                c.e.movq_from_xmm(target == 1, x.RAX, 0);
                store_scalar_from_rax(c, rd);
                return true;
            },
            else => return false,
        }
    }
    if (((inst >> 10) & 0xF) == 0x8) {
        c.e.mov_ri(x.RAX, 0);
        c.e.mov_ri(x.RCX, 0);
        c.e.mov_ri(x.RDX, 0);
        c.e.mov_ri(x.RSI, 0);
        c.e.mov_ri(x.RDI, 0);
        c.e.sse_mem(pfx, 0x10, 0, qm(rn, 0));
        if (((inst >> 3) & 1) != 0) {
            c.e.sse_reg(0, false, 0x57, 1, 1);
            c.e.sse_reg(compare_prefix(ftype), false, 0x2E, 0, 1);
        } else {
            c.e.sse_mem(compare_prefix(ftype), 0x2E, 0, qm(rm, 0));
        }
        c.e.setcc(x.CC_B, x.RAX);
        c.e.setcc(x.CC_NP, x.RCX);
        c.e.setcc(x.CC_E, x.RDX);
        c.e.setcc(x.CC_AE, x.RSI);
        c.e.setcc(x.CC_P, x.RDI);
        c.e.store(1, x.mem(x.RBX, OFF_V), x.RDI);
        c.e.alu_rr(x.AND, false, x.RAX, x.RCX);
        c.e.store(1, x.mem(x.RBX, OFF_N), x.RAX);
        c.e.alu_rr(x.AND, false, x.RDX, x.RCX);
        c.e.store(1, x.mem(x.RBX, OFF_Z), x.RDX);
        c.e.alu_rr(x.OR, false, x.RSI, x.RDI);
        c.e.store(1, x.mem(x.RBX, OFF_C), x.RSI);
        c.next_live = .none;
        return true;
    }
    if (((inst >> 10) & 7) == 4) {
        if (((inst >> 5) & 0x1F) != 0) {
            return false;
        }
        const imm8 = (inst >> 13) & 0xFF;
        const sign: u64 = (imm8 >> 7) & 1;
        const b6: u64 = (imm8 >> 6) & 1;
        const low: u64 = imm8 & 0x3F;
        var value: u64 = 0;
        if (ftype == 0) {
            const rep: u64 = if (b6 != 0) 0x1F else 0;
            value = (sign << 31) | ((b6 ^ 1) << 30) | (rep << 25) | (low << 19);
        } else {
            const rep: u64 = if (b6 != 0) 0xFF else 0;
            value = (sign << 63) | ((b6 ^ 1) << 62) | (rep << 54) | (low << 48);
        }
        c.e.mov_ri(x.RAX, value);
        store_scalar_from_rax(c, rd);
        return true;
    }
    switch ((inst >> 10) & 3) {
        2 => {
            const opcode = (inst >> 12) & 0xF;
            const sse: u8 = switch (opcode) {
                0 => 0x59,
                1 => 0x5E,
                2 => 0x58,
                3 => 0x5C,
                4, 6 => 0x5F,
                5, 7 => 0x5D,
                else => return false,
            };
            c.e.sse_mem(pfx, 0x10, 0, qm(rn, 0));
            c.e.sse_mem(pfx, sse, 0, qm(rm, 0));
            c.e.sse_reg(compare_prefix(ftype), false, 0x2E, 0, 0);
            add_plain_stub(c, c.e.jcc(x.CC_P));
            c.e.movq_from_xmm(ftype == 1, x.RAX, 0);
            store_scalar_from_rax(c, rd);
            return true;
        },
        3 => {
            const cond = (inst >> 12) & 0xF;
            const cc = cond_cc(c, cond, c.live);
            c.e.load(if (ftype == 0) 4 else 8, x.R8, qm(rn, 0));
            c.e.load(if (ftype == 0) 4 else 8, x.RAX, qm(rm, 0));
            c.e.cmov(cc, true, x.RAX, x.R8);
            store_scalar_from_rax(c, rd);
            return true;
        },
        else => return false,
    }
}

fn fp_convert_int(c: *Ctx) bool {
    const inst = c.inst;
    const sf = (inst >> 31) != 0;
    const ftype = (inst >> 22) & 3;
    const rmode = (inst >> 19) & 3;
    const opcode = (inst >> 16) & 7;
    const rn = (inst >> 5) & 0x1F;
    const rd = inst & 0x1F;
    if (ftype > 1) {
        return false;
    }
    const pfx = float_prefix(ftype);
    if (opcode == 6 or opcode == 7) {
        if (rmode != 0 or (ftype == 0) == sf) {
            return false;
        }
        if (opcode == 6) {
            c.e.load(if (ftype == 0) 4 else 8, x.RAX, qm(rn, 0));
            st(c, rd, x.RAX);
        } else {
            ld(c, x.RAX, rn, sf);
            store_scalar_from_rax(c, rd);
        }
        return true;
    }
    if (opcode == 2 or opcode == 3) {
        if (rmode != 0 or (opcode == 3 and sf)) {
            return false;
        }
        ld(c, x.RAX, rn, sf);
        c.e.sse_reg(0, false, 0x57, 0, 0);
        c.e.sse_reg(pfx, sf or opcode == 3, 0x2A, 0, x.RAX);
        c.e.movq_from_xmm(ftype == 1, x.RAX, 0);
        store_scalar_from_rax(c, rd);
        return true;
    }
    if (rmode == 3 and (opcode == 0 or opcode == 1)) {
        const unsigned = opcode == 1;
        if (unsigned and sf) {
            return false;
        }
        c.e.sse_mem(pfx, 0x10, 0, qm(rn, 0));
        c.e.sse_reg(pfx, sf or unsigned, 0x2C, x.RAX, 0);
        if (unsigned) {
            c.e.mov_rr(true, x.RCX, x.RAX);
            c.e.shift_ri(x.SHR, true, x.RCX, 32);
            add_plain_stub(c, c.e.jcc(x.CC_NE));
        } else if (sf) {
            c.e.mov_ri(x.RCX, 0x8000000000000000);
            c.e.alu_rr(x.CMP, true, x.RAX, x.RCX);
            add_plain_stub(c, c.e.jcc(x.CC_E));
        } else {
            c.e.alu_ri(x.CMP, false, x.RAX, @bitCast(@as(u32, 0x80000000)));
            add_plain_stub(c, c.e.jcc(x.CC_E));
        }
        st(c, rd, x.RAX);
        return true;
    }
    return false;
}

pub fn emit(c: *Ctx) bool {
    const group = (c.inst >> 25) & 0xF;
    if ((group & 0xE) == 0x8) {
        return data_immediate(c);
    }
    if ((group & 0xE) == 0xA) {
        return branch(c);
    }
    if ((group & 5) == 4) {
        return load_store(c);
    }
    if ((group & 7) == 5) {
        return data_register(c);
    }
    if ((group & 7) == 7) {
        if (fp_scalar(c)) {
            return true;
        }
        return simd_vector(c);
    }
    return false;
}

pub fn emit_stubs(c: *Ctx, count_of_stubs: usize) void {
    for (0..count_of_stubs) |i| {
        const stub = c.stubs[i];
        c.e.patch(stub.jcc_at);
        if (stub.fill) {
            c.e.mov_rr(true, x.RDI, x.RBX);
            c.e.mov_rr(true, x.RSI, x.RAX);
            c.e.mov_ri(x.RDX, if (stub.write) 1 else 0);
            c.e.call_abs(c.fill_helper);
        }
        c.e.mov_rr(true, x.RDI, x.RBX);
        c.e.mov_ri(x.RSI, stub.inst);
        c.e.mov_ri(x.RDX, stub.pc);
        c.e.call_abs(c.exec_helper);
        c.e.jmp_to(stub.return_to);
    }
}
