const d = @import("decode.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const x = @import("assem.zig");
const state = @import("state.zig");

const HOST_REGS = a.HOST_REGS;
const CALLER_SAVED_REGS: u32 = 0xFC7;
const EAX = x.EAX;
const ECX = x.ECX;
const EDX = x.EDX;
const ESP = x.ESP;
const HIREG: i32 = d.HIREG;
const LOREG: i32 = d.LOREG;

fn find(regs: *const a.RegStat, register: i32) i64 {
    if (a.get_reg(&regs.regmap, register)) |hr| {
        return @intCast(hr);
    }
    return -1;
}

fn upper(register: u8) i32 {
    return @as(i32, register) | 64;
}

fn load(register: i32, hr: i64) void {
    x.emit_loadreg(register, hr);
}

fn flag(mask: u64, hr: i64) bool {
    const shift: u6 = @truncate(@as(u64, @bitCast(hr)));
    return ((mask >> shift) & 1) != 0;
}

fn entry_holds(regs: *const a.RegStat, hr: i64, register: u8) bool {
    return regs.regmap_entry[@intCast(hr)] == register;
}

fn ensure_loaded(regs: *const a.RegStat, hr: i64, register: u8) void {
    if (!entry_holds(regs, hr, register)) {
        load(register, hr);
    }
}

fn constant(i: usize, hr: i64) i32 {
    return @bitCast(@as(u32, @truncate(r.constmap[i][@intCast(hr)])));
}

fn move_or_load(from: i64, register: i32, to: i64) void {
    if (from >= 0) {
        x.emit_mov(from, to);
    } else {
        load(register, to);
    }
}

fn register_bits(regs: *const a.RegStat) u32 {
    var list: u32 = 0;
    for (0..HOST_REGS) |hr| {
        if (regs.regmap[hr] >= 0) {
            list = list | (@as(u32, 1) << @as(u5, @intCast(hr)));
        }
    }
    return list;
}

fn without(list: u32, hr: i64) u32 {
    if (hr < 0) {
        return list;
    }
    return list & ~(@as(u32, 1) << @as(u5, @intCast(hr)));
}

fn pushed(list: u32) u32 {
    return without(list & CALLER_SAVED_REGS, ESP);
}

pub fn save_regs(reglist: u32) void {
    const list = pushed(reglist);
    const count: i64 = @popCount(list);
    if (count != 0) {
        for (0..16) |hr| {
            if (hr != a.EXCLUDED and ((list >> @as(u5, @intCast(hr))) & 1) != 0) {
                x.emit_pushreg(@intCast(hr));
            }
        }
    }
    x.emit_addimm64(ESP, -(16 - count) * 8, ESP);
}

pub fn restore_regs(reglist: u32) void {
    const list = pushed(reglist);
    const count: i64 = @popCount(list);
    x.emit_addimm64(ESP, (16 - count) * 8, ESP);
    if (count == 0) {
        return;
    }
    for (0..16) |step| {
        const hr = 15 - step;
        if (hr != a.EXCLUDED and ((list >> @as(u5, @intCast(hr))) & 1) != 0) {
            x.emit_popreg(@intCast(hr));
        }
    }
}

fn add_word(i: usize, regs: *const a.RegStat) void {
    const rs1 = d.rs1[i];
    const rs2 = d.rs2[i];
    const subtract = (d.opcode2[i] & 2) != 0;
    const t = find(regs, d.rt1[i]);
    if (t < 0) {
        return;
    }
    const s1 = find(regs, rs1);
    const s2 = find(regs, rs2);
    if (rs1 != 0 and rs2 != 0) {
        if (subtract) {
            x.emit_sub(s1, s2, t);
        } else {
            x.emit_add(s1, s2, t);
        }
    } else if (rs1 != 0) {
        move_or_load(s1, rs1, t);
    } else if (rs2 != 0) {
        if (s2 >= 0) {
            if (subtract) {
                x.emit_neg(s2, t);
            } else {
                x.emit_mov(s2, t);
            }
        } else {
            load(rs2, t);
            if (subtract) {
                x.emit_neg(t, t);
            }
        }
    } else {
        x.emit_zeroreg(t);
    }
}

fn add_double(i: usize, regs: *const a.RegStat) void {
    const rs1 = d.rs1[i];
    const rs2 = d.rs2[i];
    const subtract = (d.opcode2[i] & 2) != 0;
    const tl = find(regs, d.rt1[i]);
    const th = find(regs, upper(d.rt1[i]));
    if (tl < 0) {
        return;
    }
    const s1l = find(regs, rs1);
    const s2l = find(regs, rs2);
    const s1h = find(regs, upper(rs1));
    const s2h = find(regs, upper(rs2));
    if (rs1 != 0 and rs2 != 0) {
        if (th < 0) {
            if (subtract) {
                x.emit_subs(s1l, s2l, tl);
            } else {
                x.emit_adds(s1l, s2l, tl);
            }
        } else if (subtract) {
            x.emit_sub64_32(s1l, s1h, s2l, s2h, tl, th);
        } else {
            x.emit_adds(s1l, s2l, tl);
            x.emit_adc(s1h, s2h, th);
        }
    } else if (rs1 != 0) {
        move_or_load(s1l, rs1, tl);
        if (th >= 0) {
            move_or_load(s1h, upper(rs1), th);
        }
    } else if (rs2 != 0) {
        if (s2l >= 0) {
            if (subtract) {
                x.emit_negs(s2l, tl);
            } else {
                x.emit_mov(s2l, tl);
            }
        } else {
            load(rs2, tl);
            if (subtract) {
                x.emit_negs(tl, tl);
            }
        }
        if (th >= 0) {
            negated_upper(s2h, rs2, th, subtract);
        }
    } else {
        x.emit_zeroreg(tl);
        if (th >= 0) {
            x.emit_zeroreg(th);
        }
    }
}

fn negated_upper(s2h: i64, rs2: u8, th: i64, subtract: bool) void {
    move_or_load(s2h, upper(rs2), th);
    if (subtract) {
        x.emit_adcimm(-1, th);
        x.emit_not(th, th);
    }
}

fn set_less_wide(i: usize, regs: *const a.RegStat, t: i64) void {
    const rs1 = d.rs1[i];
    const rs2 = d.rs2[i];
    const signed_compare = d.opcode2[i] == 0x2a;
    const s1l = find(regs, rs1);
    const s1h = find(regs, upper(rs1));
    const s2l = find(regs, rs2);
    const s2h = find(regs, upper(rs2));
    if (rs2 == 0) {
        if (signed_compare) {
            x.emit_shrimm(s1h, 31, t);
        } else {
            x.emit_zeroreg(t);
        }
    } else if (rs1 == 0) {
        if (signed_compare) {
            x.emit_set_gz64_32(s2h, s2l, t);
        } else {
            x.emit_set_nz64_32(s2h, s2l, t);
        }
    } else if (signed_compare) {
        x.emit_set_if_less64_32(s1h, s1l, s2h, s2l, t);
    } else {
        x.emit_set_if_carry64_32(s1h, s1l, s2h, s2l, t);
    }
}

fn set_less_narrow(i: usize, regs: *const a.RegStat, t: i64) void {
    const rs1 = d.rs1[i];
    const rs2 = d.rs2[i];
    const signed_compare = d.opcode2[i] == 0x2a;
    const s1l = find(regs, rs1);
    const s2l = find(regs, rs2);
    if (rs2 == 0) {
        if (signed_compare) {
            x.emit_shrimm(s1l, 31, t);
        } else {
            x.emit_zeroreg(t);
        }
    } else if (rs1 == 0) {
        if (signed_compare) {
            x.emit_set_gz32(s2l, t);
        } else {
            x.emit_set_nz32(s2l, t);
        }
    } else if (signed_compare) {
        x.emit_set_if_less32(s1l, s2l, t);
    } else {
        x.emit_set_if_carry32(s1l, s2l, t);
    }
}

fn narrow_sources(i: usize, regs: *const a.RegStat) bool {
    return a.test_bit(regs.was32, d.rs1[i]) and a.test_bit(regs.was32, d.rs2[i]);
}

fn bitwise(op2: u8, from: i64, other: i64, to: i64) void {
    if (op2 == 0x24) {
        x.emit_and(from, other, to);
    } else if (op2 == 0x26) {
        x.emit_xor(from, other, to);
    } else {
        x.emit_or(from, other, to);
    }
}

fn inverted(from: i64, register: i32, to: i64) void {
    if (from >= 0) {
        x.emit_not(from, to);
    } else {
        load(register, to);
        x.emit_not(to, to);
    }
}

fn logic_wide(i: usize, regs: *const a.RegStat, tl: i64, th: i64) void {
    const rs1 = d.rs1[i];
    const rs2 = d.rs2[i];
    const op2 = d.opcode2[i];
    const s1l = find(regs, rs1);
    const s1h = find(regs, upper(rs1));
    const s2l = find(regs, rs2);
    const s2h = find(regs, upper(rs2));
    if (rs1 != 0 and rs2 != 0) {
        bitwise(op2, s1l, s2l, tl);
        bitwise(op2, s1h, s2h, th);
        if (op2 == 0x27) {
            x.emit_not(tl, tl);
            x.emit_not(th, th);
        }
    } else if (op2 == 0x24) {
        x.emit_zeroreg(tl);
        x.emit_zeroreg(th);
    } else if (op2 == 0x25 or op2 == 0x26) {
        if (rs1 != 0) {
            move_or_load(s1l, rs1, tl);
            move_or_load(s1h, upper(rs1), th);
        } else if (rs2 != 0) {
            move_or_load(s2l, rs2, tl);
            move_or_load(s2h, upper(rs2), th);
        } else {
            x.emit_zeroreg(tl);
            x.emit_zeroreg(th);
        }
    } else if (rs1 != 0) {
        inverted(s1l, rs1, tl);
        inverted(s1h, upper(rs1), th);
    } else if (rs2 != 0) {
        inverted(s2l, rs2, tl);
        inverted(s2h, upper(rs2), th);
    } else {
        x.emit_movimm(-1, tl);
        x.emit_movimm(-1, th);
    }
}

fn logic_narrow(i: usize, regs: *const a.RegStat, tl: i64) void {
    const rs1 = d.rs1[i];
    const rs2 = d.rs2[i];
    const op2 = d.opcode2[i];
    const s1l = find(regs, rs1);
    const s2l = find(regs, rs2);
    if (rs1 != 0 and rs2 != 0) {
        bitwise(op2, s1l, s2l, tl);
        if (op2 == 0x27) {
            x.emit_not(tl, tl);
        }
    } else if (op2 == 0x24) {
        x.emit_zeroreg(tl);
    } else if (op2 == 0x25 or op2 == 0x26) {
        if (rs1 != 0) {
            move_or_load(s1l, rs1, tl);
        } else if (rs2 != 0) {
            move_or_load(s2l, rs2, tl);
        } else {
            x.emit_zeroreg(tl);
        }
    } else if (rs1 != 0) {
        inverted(s1l, rs1, tl);
    } else if (rs2 != 0) {
        inverted(s2l, rs2, tl);
    } else {
        x.emit_movimm(-1, tl);
    }
}

pub fn alu_assemble(i: usize, regs: *const a.RegStat) void {
    const op2 = d.opcode2[i];
    const rt = d.rt1[i];
    if (rt == 0) {
        return;
    }
    if (op2 >= 0x20 and op2 <= 0x23) {
        add_word(i, regs);
    }
    if (op2 >= 0x2c and op2 <= 0x2f) {
        add_double(i, regs);
    }
    if (op2 == 0x2a or op2 == 0x2b) {
        const t = find(regs, rt);
        if (t >= 0) {
            if (!narrow_sources(i, regs)) {
                set_less_wide(i, regs, t);
            } else {
                set_less_narrow(i, regs, t);
            }
        }
    }
    if (op2 >= 0x24 and op2 <= 0x27) {
        const tl = find(regs, rt);
        const th = find(regs, upper(rt));
        if (!narrow_sources(i, regs) and th >= 0) {
            logic_wide(i, regs, tl, th);
        } else if (tl >= 0) {
            logic_narrow(i, regs, tl);
        }
    }
}

fn add_immediate(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const t = find(regs, d.rt1[i]);
    const s = find(regs, rs);
    if (t < 0 or flag(regs.isconst, t)) {
        return;
    }
    if (rs == 0) {
        x.emit_movimm(d.imm[i], t);
    } else if (s < 0) {
        ensure_loaded(regs, t, rs);
        x.emit_addimm(t, d.imm[i], t);
    } else if (!flag(regs.wasconst, s)) {
        x.emit_addimm(s, d.imm[i], t);
    } else {
        x.emit_movimm(constant(i, s) +% d.imm[i], t);
    }
}

fn add_immediate_double(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const th = find(regs, upper(d.rt1[i]));
    const tl = find(regs, d.rt1[i]);
    const sh = find(regs, upper(rs));
    const sl = find(regs, rs);
    if (tl < 0) {
        return;
    }
    if (rs != 0) {
        if (th >= 0) {
            x.emit_addimm64_32(sh, sl, d.imm[i], th, tl);
        } else {
            x.emit_addimm(sl, d.imm[i], tl);
        }
    } else {
        x.emit_movimm(d.imm[i], tl);
        if (th >= 0) {
            x.emit_movimm(d.imm[i] >> 31, th);
        }
    }
}

fn set_less_immediate(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const signed_compare = d.opcode[i] == 0x0a;
    const t = find(regs, d.rt1[i]);
    const sh = find(regs, upper(rs));
    var sl = find(regs, rs);
    if (t < 0) {
        return;
    }
    if (rs == 0) {
        const one = if (signed_compare) 0 < d.imm[i] else d.imm[i] != 0;
        if (one) {
            x.emit_movimm(1, t);
        } else {
            x.emit_zeroreg(t);
        }
        return;
    }
    if (sh < 0 or a.test_bit(regs.was32, rs)) {
        if (sl < 0) {
            ensure_loaded(regs, t, rs);
            sl = t;
        }
        if (signed_compare) {
            x.emit_slti32(sl, d.imm[i], t);
        } else {
            x.emit_sltiu32(sl, d.imm[i], t);
        }
    } else if (signed_compare) {
        x.emit_slti64_32(sh, sl, d.imm[i], t);
    } else {
        x.emit_sltiu64_32(sh, sl, d.imm[i], t);
    }
}

fn and_immediate(i: usize, regs: *const a.RegStat, tl: i64, th: i64) void {
    const rs = d.rs1[i];
    const sl = find(regs, rs);
    if (rs == 0) {
        x.emit_zeroreg(tl);
    } else if (sl < 0) {
        ensure_loaded(regs, tl, rs);
        x.emit_andimm(tl, d.imm[i], tl);
    } else if (!flag(regs.wasconst, sl)) {
        x.emit_andimm(sl, d.imm[i], tl);
    } else {
        x.emit_movimm(constant(i, sl) & d.imm[i], tl);
    }
    if (th >= 0) {
        x.emit_zeroreg(th);
    }
}

fn or_xor_immediate(i: usize, regs: *const a.RegStat, tl: i64, th: i64) void {
    const rs = d.rs1[i];
    const sh = find(regs, upper(rs));
    const sl = find(regs, rs);
    if (rs == 0) {
        x.emit_movimm(d.imm[i], tl);
        if (th >= 0) {
            x.emit_zeroreg(th);
        }
        return;
    }
    if (sl < 0) {
        ensure_loaded(regs, tl, rs);
    }
    if (th >= 0) {
        if (sh < 0) {
            load(upper(rs), th);
        } else {
            x.emit_mov(sh, th);
        }
    }
    const from = if (sl < 0) tl else sl;
    const known = sl >= 0 and flag(regs.wasconst, sl);
    if (d.opcode[i] == 0x0d) {
        if (known) {
            x.emit_movimm(constant(i, sl) | d.imm[i], tl);
        } else {
            x.emit_orimm(from, d.imm[i], tl);
        }
    }
    if (d.opcode[i] == 0x0e) {
        if (known) {
            x.emit_movimm(constant(i, sl) ^ d.imm[i], tl);
        } else {
            x.emit_xorimm(from, d.imm[i], tl);
        }
    }
}

pub fn imm16_assemble(i: usize, regs: *const a.RegStat) void {
    const op = d.opcode[i];
    if (d.rt1[i] == 0) {
        return;
    }
    if (op == 0x0f) {
        const t = find(regs, d.rt1[i]);
        if (t >= 0 and !flag(regs.isconst, t)) {
            x.emit_movimm(d.imm[i] << 16, t);
        }
    }
    if (op == 0x08 or op == 0x09) {
        add_immediate(i, regs);
    }
    if (op == 0x18 or op == 0x19) {
        add_immediate_double(i, regs);
    } else if (op == 0x0a or op == 0x0b) {
        set_less_immediate(i, regs);
    } else if (op >= 0x0c and op <= 0x0e) {
        const th = find(regs, upper(d.rt1[i]));
        const tl = find(regs, d.rt1[i]);
        if (tl >= 0 and !flag(regs.isconst, tl)) {
            if (op == 0x0c) {
                and_immediate(i, regs, tl, th);
            } else {
                or_xor_immediate(i, regs, tl, th);
            }
        }
    }
}

fn shift_word_immediate(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const op2 = d.opcode2[i];
    const amount = d.imm[i];
    const t = find(regs, d.rt1[i]);
    const s = find(regs, rs);
    if (t < 0) {
        return;
    }
    if (rs == 0) {
        x.emit_zeroreg(t);
        return;
    }
    if (s < 0 and !entry_holds(regs, t, rs)) {
        load(rs, t);
    }
    if (amount == 0) {
        if (s >= 0 and s != t) {
            x.emit_mov(s, t);
        }
        return;
    }
    const from = if (s < 0) t else s;
    if (op2 == 0) {
        x.emit_shlimm(from, amount, t);
    }
    if (op2 == 2) {
        x.emit_shrimm(from, amount, t);
    }
    if (op2 == 3) {
        x.emit_sarimm(from, amount, t);
    }
}

fn shift_double_immediate(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const op2 = d.opcode2[i];
    const amount = d.imm[i];
    const th = find(regs, upper(d.rt1[i]));
    const tl = find(regs, d.rt1[i]);
    const sh = find(regs, upper(rs));
    const sl = find(regs, rs);
    if (tl < 0) {
        return;
    }
    if (rs == 0) {
        x.emit_zeroreg(tl);
        if (th >= 0) {
            x.emit_zeroreg(th);
        }
        return;
    }
    if (amount == 0) {
        if (sl != tl) {
            x.emit_mov(sl, tl);
        }
        if (th >= 0 and sh != th) {
            x.emit_mov(sh, th);
        }
        return;
    }
    if (op2 == 0x38) {
        if (th >= 0) {
            x.emit_shldimm(sh, sl, amount, th);
        }
        x.emit_shlimm(sl, amount, tl);
    }
    if (op2 == 0x3a) {
        x.emit_shrdimm(sl, sh, amount, tl);
        if (th >= 0) {
            x.emit_shrimm(sh, amount, th);
        }
    }
    if (op2 == 0x3b) {
        x.emit_shrdimm(sl, sh, amount, tl);
        if (th >= 0) {
            x.emit_sarimm(sh, amount, th);
        }
    }
}

pub fn shiftimm_assemble(i: usize, regs: *const a.RegStat) void {
    const op2 = d.opcode2[i];
    const rs = d.rs1[i];
    const rt = d.rt1[i];
    const amount = d.imm[i];
    if (rt == 0) {
        return;
    }
    if (op2 <= 0x3) {
        shift_word_immediate(i, regs);
    }
    if (op2 >= 0x38 and op2 <= 0x3b) {
        shift_double_immediate(i, regs);
    }
    if (op2 == 0x3c) {
        const tl = find(regs, rt);
        const th = find(regs, upper(rt));
        const sl = find(regs, rs);
        if (th >= 0 or tl >= 0) {
            x.emit_mov(sl, th);
            x.emit_zeroreg(tl);
            if (amount > 32) {
                x.emit_shlimm(th, amount & 31, th);
            }
        }
    }
    if (op2 == 0x3e) {
        const tl = find(regs, rt);
        const th = find(regs, upper(rt));
        const sh = find(regs, upper(rs));
        if (tl >= 0) {
            x.emit_mov(sh, tl);
            if (th >= 0) {
                x.emit_zeroreg(th);
            }
            if (amount > 32) {
                x.emit_shrimm(tl, amount & 31, tl);
            }
        }
    }
    if (op2 == 0x3f) {
        const tl = find(regs, rt);
        const sh = find(regs, upper(rs));
        if (tl >= 0) {
            x.emit_mov(sh, tl);
            if (amount > 32) {
                x.emit_sarimm(tl, amount & 31, tl);
            }
        }
    }
}

fn swap_with_ecx(regs: *const a.RegStat, other: i64) void {
    if (regs.regmap[@intCast(ECX)] >= a.INVCP) {
        x.emit_xchg64(other, ECX);
    } else {
        x.emit_xchg(other, ECX);
    }
}

fn through_ecx(value: i64, holder: i64) i64 {
    return if (value == ECX) holder else value;
}

fn shift_word(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const rs2 = d.rs2[i];
    const rt = d.rt1[i];
    const t = find(regs, rt);
    const s = find(regs, rs);
    var shift = find(regs, rs2);
    if (t < 0) {
        return;
    }
    if (rs == 0) {
        x.emit_zeroreg(t);
        return;
    }
    if (rs2 == 0) {
        if (s != t) {
            x.emit_mov(s, t);
        }
        return;
    }
    const temp = find(regs, -1);
    if (t == ECX and s != ECX) {
        if (shift != ECX) {
            x.emit_mov(shift, ECX);
        }
        if (rt == rs2) {
            shift = temp;
        }
        if (s != shift) {
            x.emit_mov(s, shift);
        }
    } else {
        if (rt == rs2) {
            x.emit_mov(shift, temp);
            shift = temp;
        }
        if (s != t) {
            x.emit_mov(s, t);
        }
        if (shift != ECX) {
            if (regs.regmap[@intCast(ECX)] < 0) {
                x.emit_mov(shift, ECX);
            } else {
                swap_with_ecx(regs, shift);
            }
        }
    }
    const target = if (t == ECX) shift else t;
    if (d.opcode2[i] == 4) {
        x.emit_shlcl(target);
    }
    if (d.opcode2[i] == 6) {
        x.emit_shrcl(target);
    }
    if (d.opcode2[i] == 7) {
        x.emit_sarcl(target);
    }
    if (shift != ECX and regs.regmap[@intCast(ECX)] >= 0) {
        swap_with_ecx(regs, shift);
    }
}

const Shifter = struct {
    tl: i64,
    th: i64,
    sl: i64,
    sh: i64,
    shift: i64,
    temp: i64,
    real_tl: i64,
    real_th: i64,
};

fn place_operands(regs: *const a.RegStat, s: *Shifter) void {
    if (s.tl == ECX and s.sl != ECX) {
        if (s.shift != ECX) {
            x.emit_mov(s.shift, ECX);
        }
        if (s.sl != s.shift and s.shift != s.tl) {
            x.emit_mov(s.sl, s.shift);
        }
        if (s.th >= 0 and s.sh != s.th) {
            x.emit_mov(s.sh, s.th);
        }
        if (s.shift == s.tl) {
            x.emit_pushreg(s.sl);
            s.tl = s.sl;
        }
    } else if (s.th == ECX and s.sh != ECX) {
        if (s.shift != ECX) {
            x.emit_mov(s.shift, ECX);
        }
        if (s.sh != s.shift) {
            x.emit_mov(s.sh, s.shift);
        }
        if (s.sl != s.tl and s.shift != s.tl) {
            x.emit_mov(s.sl, s.tl);
        }
        if (s.shift == s.tl) {
            x.emit_pushreg(s.sl);
            s.tl = s.sl;
        }
    } else {
        if (s.sl != s.tl and s.shift != s.tl) {
            x.emit_mov(s.sl, s.tl);
        }
        if (s.th >= 0 and s.sh != s.th) {
            x.emit_mov(s.sh, s.th);
        }
        if (s.shift != ECX) {
            if (s.shift == s.tl) {
                x.emit_pushreg(s.sl);
                s.tl = s.sl;
            }
            swap_with_ecx(regs, s.shift);
        }
    }
}

fn double_shift_left(s: *const Shifter) void {
    const low = through_ecx(s.tl, s.shift);
    if (s.th >= 0) {
        x.emit_shldcl(through_ecx(s.th, s.shift), low);
    }
    x.emit_shlcl(low);
    x.emit_testimm(ECX, 32);
    if (s.th >= 0) {
        x.emit_cmovne_reg(low, through_ecx(s.th, s.shift));
    }
    x.emit_cmovne(x.zero_address(), low);
}

fn double_shift_right(s: *const Shifter) void {
    const low = through_ecx(s.tl, s.shift);
    const high = through_ecx(s.th, s.shift);
    x.emit_shrdcl(low, high);
    x.emit_shrcl(high);
    x.emit_testimm(ECX, 32);
    x.emit_cmovne_reg(high, low);
    if (s.real_th >= 0) {
        x.emit_cmovne(x.zero_address(), high);
    }
}

fn double_shift_arithmetic(s: *const Shifter) void {
    const low = through_ecx(s.tl, s.shift);
    const high = through_ecx(s.th, s.shift);
    const extension = through_ecx(s.temp, s.shift);
    x.emit_shrdcl(low, high);
    if (s.real_th >= 0) {
        x.emit_mov(high, extension);
    }
    x.emit_sarcl(high);
    if (s.real_th >= 0) {
        x.emit_sarimm(extension, 31, extension);
    }
    x.emit_testimm(ECX, 32);
    x.emit_cmovne_reg(high, low);
    if (s.real_th >= 0) {
        x.emit_cmovne_reg(extension, high);
    }
}

fn restore_operands(regs: *const a.RegStat, s: *const Shifter) void {
    const first = s.real_tl == ECX and s.sl != ECX and s.shift == s.real_tl;
    const second = s.th == ECX and s.sh != ECX and s.shift == s.real_tl;
    if (first or second) {
        x.emit_mov(s.sl, s.real_tl);
        x.emit_popreg(s.sl);
    } else if (s.shift != ECX) {
        swap_with_ecx(regs, s.shift);
        if (s.real_tl == s.shift) {
            x.emit_mov(s.sl, s.real_tl);
            x.emit_popreg(s.sl);
        }
    }
}

fn shift_double(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    const op2 = d.opcode2[i];
    const th = find(regs, upper(d.rt1[i]));
    const tl = find(regs, d.rt1[i]);
    const sh = find(regs, upper(rs));
    const sl = find(regs, rs);
    const shift = find(regs, d.rs2[i]);
    if (tl < 0) {
        return;
    }
    if (rs == 0) {
        x.emit_zeroreg(tl);
        if (th >= 0) {
            x.emit_zeroreg(th);
        }
        return;
    }
    if (d.rs2[i] == 0) {
        if (sl != tl) {
            x.emit_mov(sl, tl);
        }
        if (th >= 0 and sh != th) {
            x.emit_mov(sh, th);
        }
        return;
    }
    const temp = find(regs, -1);
    var s: Shifter = .{ .tl = tl, .th = th, .sl = sl, .sh = sh, .shift = shift, .temp = temp, .real_tl = tl, .real_th = th };
    if (th < 0 and op2 != 0x14) {
        s.th = temp;
    }
    place_operands(regs, &s);
    if (op2 == 0x14) {
        double_shift_left(&s);
    }
    if (op2 == 0x16) {
        double_shift_right(&s);
    }
    if (op2 == 0x17) {
        double_shift_arithmetic(&s);
    }
    restore_operands(regs, &s);
}

pub fn shift_assemble(i: usize, regs: *const a.RegStat) void {
    if (d.rt1[i] == 0) {
        return;
    }
    if (d.opcode2[i] <= 0x07) {
        shift_word(i, regs);
    } else {
        shift_double(i, regs);
    }
}

pub fn mov_assemble(i: usize, regs: *const a.RegStat) void {
    const rs = d.rs1[i];
    if (d.rt1[i] == 0) {
        return;
    }
    const th = find(regs, upper(d.rt1[i]));
    const tl = find(regs, d.rt1[i]);
    if (tl < 0) {
        return;
    }
    const sh = find(regs, upper(rs));
    const sl = find(regs, rs);
    move_or_load(sl, rs, tl);
    if (th >= 0) {
        move_or_load(sh, upper(rs), th);
    }
}

fn multiply_word(i: usize, regs: *const a.RegStat) void {
    const op2 = d.opcode2[i];
    const first = find(regs, d.rs1[i]);
    const second = find(regs, d.rs2[i]);
    x.emit_mov(first, EAX);
    if (op2 == 0x18) {
        x.emit_imul(second);
    } else if (op2 == 0x19) {
        x.emit_mul(second);
    } else {
        if (op2 == 0x1A) {
            x.emit_cdq();
        } else {
            x.emit_zeroreg(EDX);
        }
        x.emit_test(second, second);
        x.emit_jeq(x.out + 8);
        if (op2 == 0x1A) {
            x.emit_idiv(second);
        } else {
            x.emit_div(second);
        }
    }
}

fn store_operand(register: u8, regs: *const a.RegStat, slot: *const i64) void {
    const target: i64 = @intCast(@intFromPtr(slot));
    x.emit_writeword(find(regs, register), target);
}

fn store_operand_upper(register: u8, regs: *const a.RegStat, slot: *const i64) void {
    const target: i64 = @intCast(@intFromPtr(slot));
    x.emit_writeword(find(regs, upper(register)), target + 4);
}

fn multiply_double(i: usize, regs: *const a.RegStat) void {
    const op2 = d.opcode2[i];
    const hih = find(regs, HIREG | 64);
    const hil = find(regs, HIREG);
    const loh = find(regs, LOREG | 64);
    const lol = find(regs, LOREG);
    var list = register_bits(regs);
    list = without(list, hih);
    list = without(list, hil);
    list = without(list, loh);
    list = without(list, lol);
    store_operand(d.rs1[i], regs, &state.hot.rs);
    store_operand_upper(d.rs1[i], regs, &state.hot.rs);
    store_operand(d.rs2[i], regs, &state.hot.rt);
    store_operand_upper(d.rs2[i], regs, &state.hot.rt);
    save_regs(list);
    if (op2 == 0x1C) {
        x.emit_call(state.links.dmult);
    } else if (op2 == 0x1D) {
        x.emit_call(state.links.dmultu);
    } else if (op2 == 0x1E) {
        x.emit_call(state.links.ddiv);
    } else if (op2 == 0x1F) {
        x.emit_call(state.links.ddivu);
    }
    restore_regs(list);
    if (hih >= 0) {
        load(HIREG | 64, hih);
    }
    if (hil >= 0) {
        load(HIREG, hil);
    }
    if (loh >= 0) {
        load(LOREG | 64, loh);
    }
    if (lol >= 0) {
        load(LOREG, lol);
    }
}

pub fn multdiv_assemble(i: usize, regs: *const a.RegStat) void {
    if (d.rs1[i] != 0 and d.rs2[i] != 0) {
        if ((d.opcode2[i] & 4) == 0) {
            multiply_word(i, regs);
        } else {
            multiply_double(i, regs);
        }
    } else {
        const hr = find(regs, HIREG);
        const lr = find(regs, LOREG);
        if (hr >= 0) {
            x.emit_zeroreg(hr);
        }
        if (lr >= 0) {
            x.emit_zeroreg(lr);
        }
    }
}
