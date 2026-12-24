const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const x = @import("assem.zig");
const state = @import("state.zig");
const w = @import("writeback.zig");
const e = @import("assemble.zig");
const m = @import("memory.zig");
const c = @import("system.zig");
const f = @import("floating.zig");
const s_ = @import("stubs.zig");
const linker = @import("linker.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG: i64 = a.HOST_CCREG;
const HOST_BTREG: i64 = 5;
const EXCLUDED = a.EXCLUDED;
const HOST_TEMPREG = x.HOST_TEMPREG;
const CCREG: i32 = d.CCREG;
const CSREG: i32 = d.CSREG;
const FSREG: i32 = d.FSREG;
const INVCP: i32 = a.INVCP;
const MMREG: i32 = 38;
const ROREG: i32 = 39;
const RHASH: i32 = 43;
const RHTBL: i32 = 44;
const RTEMP: i32 = 45;
const BTREG: i32 = 50;

pub const TAKEN: i64 = 1;
pub const NOTTAKEN: i64 = 2;
pub const NULLDS: i64 = 3;

const find = s_.find;
const here = s_.here;
const divided = s_.divided;

pub var instr_addr: [d.MAXBLOCK]i64 = @splat(0);

fn in_map(map: *const [HOST_REGS]i8, register: i32) i64 {
    if (a.get_reg(map, register)) |hr| {
        return @intCast(hr);
    }
    return -1;
}

fn target_index(i: usize) usize {
    return (d.ba[i] -% a.start) >> 2;
}

fn internal(i: usize) bool {
    return w.internal_branch(r.branch_regs[i].is32, d.ba[i]);
}

fn address_of(i: usize, offset: u32) u32 {
    return a.start +% @as(u32, @intCast(i * 4)) +% offset;
}

fn value_of(address: u32) i64 {
    return @as(i32, @bitCast(address));
}

fn bit(register: u8) u64 {
    return @as(u64, 1) << @as(u6, @truncate(register));
}

pub fn instruction(i: usize, i_regs: *const a.RegStat) void {
    const kind = d.itype[i];
    if (kind == d.ALU) {
        e.alu_assemble(i, i_regs);
    } else if (kind == d.IMM16) {
        e.imm16_assemble(i, i_regs);
    } else if (kind == d.SHIFT) {
        e.shift_assemble(i, i_regs);
    } else if (kind == d.SHIFTIMM) {
        e.shiftimm_assemble(i, i_regs);
    } else if (kind == d.LOAD) {
        m.load_assemble(i, i_regs);
    } else if (kind == d.LOADLR) {
        m.loadlr_assemble(i, i_regs);
    } else if (kind == d.STORE) {
        m.store_assemble(i, i_regs);
    } else if (kind == d.STORELR) {
        m.storelr_assemble(i, i_regs);
    } else if (kind == d.COP0) {
        c.cop0_assemble(i, i_regs);
    } else if (kind == d.COP1) {
        f.cop1_assemble(i, i_regs);
    } else if (kind == d.C1LS) {
        m.c1ls_assemble(i, i_regs);
    } else if (kind == d.FCONV) {
        f.fconv_assemble(i, i_regs);
    } else if (kind == d.FLOAT) {
        f.float_assemble(i, i_regs);
    } else if (kind == d.FCOMP) {
        f.fcomp_assemble(i, i_regs);
    } else if (kind == d.MULTDIV) {
        e.multdiv_assemble(i, i_regs);
    } else if (kind == d.MOV) {
        e.mov_assemble(i, i_regs);
    }
}

fn delay_slot(i: usize, i_regs: *const a.RegStat) void {
    s_.is_delayslot = true;
    instruction(i, i_regs);
    s_.is_delayslot = false;
}

fn memory_kind(kind: u8) bool {
    return kind == d.LOAD or kind == d.LOADLR or kind == d.STORE or kind == d.STORELR or kind == d.C1LS;
}

fn needs_invalid_pointer(i: usize) bool {
    return d.itype[i] == d.STORE or d.itype[i] == d.STORELR or (d.opcode[i] & 0x3b) == 0x39;
}

pub fn load_memory_registers(i: usize) void {
    const regs = &a.regs[i];
    if (memory_kind(d.itype[i])) {
        w.load_regs(&regs.regmap_entry, &regs.regmap, regs.was32, MMREG, ROREG);
    }
    if (needs_invalid_pointer(i)) {
        w.load_regs(&regs.regmap_entry, &regs.regmap, regs.was32, INVCP, INVCP);
    }
}

pub fn prepare_entry(t: usize) void {
    const regs = &a.regs[t];
    const host: usize = @intCast(HOST_CCREG);
    if (regs.regmap_entry[host] == CCREG and regs.regmap[host] != CCREG) {
        w.wb_register(CCREG, &regs.regmap_entry, regs.wasdirty, regs.was32);
    }
    w.load_regs(&regs.regmap_entry, &regs.regmap, regs.was32, d.rs1[t], d.rs2[t]);
    w.address_generation(t, regs, &regs.regmap_entry);
}

fn delay_slot_entry(i: usize) void {
    const t = target_index(i);
    const regs = &a.regs[t];
    if (instr_addr[t] == 0) {
        instr_addr[t] = here();
    }
    prepare_entry(t);
    load_memory_registers(t);
    s_.cop1_usable = false;
    s_.is_delayslot = false;
    const cc = a.ccadj[t];
    a.ccadj[t] = -1;
    instruction(t, regs);
    const after = d.ba[i] +% 4;
    w.store_regs_bt(&regs.regmap, regs.is32, regs.dirty, after);
    w.load_regs_bt(&regs.regmap, regs.is32, after);
    linker.add(here(), after, w.internal_branch(regs.is32, after));
    x.emit_jmp(0);
    a.ccadj[t] = cc;
}

fn finish_taken(i: usize) void {
    if (internal(i) and r.is_ds[target_index(i)] != 0) {
        delay_slot_entry(i);
    } else {
        linker.add(here(), d.ba[i], internal(i));
        x.emit_jmp(0);
    }
}

fn not_idle(i: usize) bool {
    return i != target_index(i) or a.source[i + 1] != 0;
}

fn count_target(i: usize, adj: i32) void {
    if (adj != 0) {
        x.emit_addimm(HOST_CCREG, divided(a.ccadj[i] + 2 - adj), HOST_CCREG);
    }
}

fn do_cc(i: usize, addr: i64, taken: i64, invert: bool) i32 {
    var count: i32 = 0;
    var adj: i32 = 0;
    var idle: i64 = 0;
    var jaddr: i64 = 0;
    if (internal(i)) {
        const t = target_index(i);
        adj = if (r.is_ds[t] != 0) -1 else a.ccadj[t];
    }
    count = a.ccadj[i];
    if (taken == TAKEN and i == target_index(i) and a.source[i + 1] == 0) {
        idle = here();
        x.emit_test(HOST_CCREG, HOST_CCREG);
        x.emit_cmovs(x.zero_address(), HOST_CCREG);
        x.emit_addimm(HOST_CCREG, divided(2), HOST_CCREG);
        jaddr = here();
        x.emit_jmp(0);
    } else if (adj == 0 or invert) {
        if (state.count_per_op_denom_pot != 0) {
            const shift: u5 = @intCast(state.count_per_op_denom_pot);
            count = count + (@as(i32, 1) << shift) - 1;
            count = count >> shift;
        }
        x.emit_addimm_and_set_flags(divided(count + 2), HOST_CCREG);
        jaddr = here();
        x.emit_jns(0);
    } else {
        x.emit_cmpimm(HOST_CCREG, -divided(count + 2));
        jaddr = here();
        x.emit_jns(0);
    }
    const extra: i32 = if (adj == 0 or invert or idle != 0) 0 else count + 2;
    add_cycle_stub(i, jaddr, if (idle != 0) idle else here(), extra, addr, taken);
    return adj;
}

fn add_cycle_stub(i: usize, jaddr: i64, retaddr: i64, extra: i32, pc: i64, taken: i64) void {
    s_.add(.{ .kind = s_.CC_STUB, .addr = jaddr, .retaddr = retaddr, .i = i, .host = taken, .regs = &a.regs[i], .adjust = extra, .reglist = 0, .pc = pc });
}

fn miniht_insert(return_address: u32, rt: i64) void {
    const slot = (return_address & 0x1FF) >> 4;
    x.emit_movimm(value_of(return_address), rt);
    x.emit_writeword(rt, s_.hot_address(@ptrCast(&state.hot.mini_ht[slot][0])));
    linker.add(here(), return_address, true);
    x.emit_movimm64(0, HOST_TEMPREG);
    x.emit_writedword(HOST_TEMPREG, s_.hot_address(@ptrCast(&state.hot.mini_ht[slot][1])));
}

fn miniht_jump(rs: i64, rh: i64) void {
    x.emit_lea_rip(s_.hot_address(@ptrCast(&state.hot.mini_ht)), HOST_TEMPREG);
    x.emit_cmpmem_dualindexed(HOST_TEMPREG, rh, rs);
    x.emit_jne(state.links.jump_vaddr[@intCast(rs)]);
    x.emit_readdword_dualindexed(8, HOST_TEMPREG, rh, rh);
    x.emit_jmpreg(rh);
}

pub fn ujump_assemble(i: usize, i_regs: *const a.RegStat) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    w.address_generation(i + 1, i_regs, &regs.regmap_entry);
    if (d.rt1[i] == 31 and (d.rt1[i + 1] == 31 or d.rs1[i + 1] == 31 or d.rs2[i + 1] == 31)) {
        x.emit_movimm(value_of(address_of(i, 8)), find(branch, 31));
    }
    delay_slot(i + 1, i_regs);
    const unneeded = branch.u | 1 | bit(d.rt1[i]);
    const unneeded_upper = branch.uu | 1 | bit(d.rt1[i]);
    w.wb_invalidate(&regs.regmap, &branch.regmap, regs.dirty, regs.is32, unneeded, unneeded_upper);
    w.load_regs(&regs.regmap, &branch.regmap, regs.was32, CCREG, CCREG);
    if (d.rt1[i] == 31 and d.rt1[i + 1] != 31) {
        const return_address = address_of(i, 8);
        const rt = find(branch, 31);
        if (rt >= 0) {
            if (w.internal_branch(branch.is32, return_address)) {
                miniht_insert(return_address, rt);
            } else {
                x.emit_movimm(value_of(return_address), rt);
            }
        }
    }
    w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    const adj = do_cc(i, value_of(d.ba[i]), TAKEN, false);
    if (not_idle(i)) {
        count_target(i, adj);
        w.load_regs_bt(&branch.regmap, branch.is32, d.ba[i]);
        finish_taken(i);
    }
}

fn delay_uses(i: usize, register: u8) bool {
    return (register == d.rt1[i + 1] or register == d.rt2[i + 1]) and register != 0;
}

pub fn rjump_assemble(i: usize, i_regs: *const a.RegStat) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    var rs = find(branch, d.rs1[i]);
    if (delay_uses(i, d.rs1[i])) {
        const temp = find(branch, RTEMP);
        x.emit_mov(rs, temp);
        rs = temp;
    }
    w.address_generation(i + 1, i_regs, &regs.regmap_entry);
    if (d.rs1[i] == 31) {
        const early = find(regs, RHASH);
        if (early >= 0) {
            x.emit_movimm(0x1f0, early);
        }
    }
    delay_slot(i + 1, i_regs);
    var unneeded = branch.u | 1 | bit(d.rt1[i]);
    const unneeded_upper = branch.uu | 1 | bit(d.rt1[i]);
    unneeded = unneeded & ~bit(d.rs1[i]);
    w.wb_invalidate(&regs.regmap, &branch.regmap, regs.dirty, regs.is32, unneeded, unneeded_upper);
    w.load_regs(&regs.regmap, &branch.regmap, regs.was32, d.rs1[i], CCREG);
    if (d.rt1[i] != 0) {
        x.emit_movimm(value_of(address_of(i, 8)), find(branch, d.rt1[i]));
    }
    const rh = find(branch, RHASH);
    if (d.rs1[i] == 31) {
        if (regs.regmap[@intCast(rh)] != RHASH) {
            x.emit_movimm(0x1f0, rh);
        }
        x.emit_and(rs, rh, rh);
    }
    w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, 0xFFFFFFFF);
    x.emit_addimm_and_set_flags(divided(a.ccadj[i] + 2), HOST_CCREG);
    add_cycle_stub(i, here(), state.links.jump_vaddr[@intCast(rs)], 0, -1, TAKEN);
    x.emit_jns(0);
    if (d.rs1[i] == 31) {
        miniht_jump(rs, rh);
    } else {
        x.emit_jmp(state.links.jump_vaddr[@intCast(rs)]);
    }
}

const Operands = struct {
    s1l: i64,
    s1h: i64,
    s2l: i64,
    s2h: i64,
    only32: bool,
};

fn operands(regs: *const a.RegStat, i: usize) Operands {
    return .{ .s1l = find(regs, d.rs1[i]), .s1h = find(regs, @as(i32, d.rs1[i]) | 64), .s2l = find(regs, d.rs2[i]), .s2h = find(regs, @as(i32, d.rs2[i]) | 64), .only32 = false };
}

fn compare_high(o: Operands) void {
    if (o.s2h >= 0) {
        x.emit_cmp(o.s1h, o.s2h);
    } else {
        x.emit_test(o.s1h, o.s1h);
    }
}

fn compare_low(o: Operands) void {
    if (o.s2l >= 0) {
        x.emit_cmp(o.s1l, o.s2l);
    } else {
        x.emit_test(o.s1l, o.s1l);
    }
}

fn condition(i: usize) u8 {
    return d.opcode[i] & 0x2f;
}

fn invalidate_for_branch(i: usize) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    var unneeded = branch.u & ~(bit(d.rs1[i]) | bit(d.rs2[i]));
    var unneeded_upper = branch.uu & ~(bit(d.us1[i]) | bit(d.us2[i]));
    unneeded = unneeded | 1;
    unneeded_upper = unneeded_upper | 1;
    w.wb_invalidate(&regs.regmap, &branch.regmap, regs.dirty, regs.is32, unneeded, unneeded_upper);
}

const Unneeded = struct {
    low: u64,
    high: u64,
};

fn delay_unneeded(i: usize) Unneeded {
    const branch = &r.branch_regs[i];
    const low = branch.u & ~(bit(d.rs1[i + 1]) | bit(d.rs2[i + 1]));
    var high = branch.uu & ~(bit(d.us1[i + 1]) | bit(d.us2[i + 1]));
    if ((~high & bit(d.rt1[i + 1])) != 0) {
        high = high & ~(bit(d.dep1[i + 1]) | bit(d.dep2[i + 1]));
    }
    return .{ .low = low | 1, .high = high | 1 };
}

fn delay_on_path(i: usize, unneeded: Unneeded, second: i32) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    w.wb_invalidate(&regs.regmap, &branch.regmap, regs.dirty, regs.is32, unneeded.low, unneeded.high);
    w.load_regs(&regs.regmap, &branch.regmap, regs.was32, d.rs1[i + 1], d.rs2[i + 1]);
    w.address_generation(i + 1, branch, null);
    w.load_regs(&regs.regmap, &branch.regmap, regs.was32, CCREG, second);
    delay_slot(i + 1, branch);
}

fn taken_path(i: usize, unneeded: Unneeded) void {
    const branch = &r.branch_regs[i];
    delay_on_path(i, unneeded, INVCP);
    if (find(branch, CCREG) == -1) {
        x.emit_loadreg(CCREG, HOST_CCREG);
    }
    w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    const adj = do_cc(i, value_of(d.ba[i]), TAKEN, false);
    if (not_idle(i)) {
        count_target(i, adj);
        w.load_regs_bt(&branch.regmap, branch.is32, d.ba[i]);
        finish_taken(i);
    }
}

fn not_taken_path(i: usize, unneeded: Unneeded) void {
    const branch = &r.branch_regs[i];
    const likely = d.likely[i] != 0;
    if (!likely) {
        delay_on_path(i, unneeded, CCREG);
    }
    const next = value_of(address_of(i, 8));
    if (find(branch, CCREG) == -1 and !likely) {
        x.emit_loadreg(CCREG, HOST_CCREG);
        x.emit_addimm_and_set_flags(divided(a.ccadj[i] + 2), HOST_CCREG);
        const jaddr = here();
        x.emit_jns(0);
        add_cycle_stub(i, jaddr, here(), 0, next, NOTTAKEN);
        x.emit_storereg(CCREG, HOST_CCREG);
    } else {
        x.emit_addimm_and_set_flags(divided(a.ccadj[i] + 2), HOST_CCREG);
        const jaddr = here();
        x.emit_jns(0);
        add_cycle_stub(i, jaddr, here(), 0, next, if (likely) NULLDS else NOTTAKEN);
    }
}

fn unconditional_first(i: usize) void {
    const branch = &r.branch_regs[i];
    const adj = do_cc(i, value_of(d.ba[i]), TAKEN, false);
    if (not_idle(i)) {
        count_target(i, adj);
        w.load_regs_bt(&branch.regmap, branch.is32, d.ba[i]);
        finish_taken(i);
    }
}

fn never_first(i: usize) void {
    x.emit_addimm_and_set_flags(divided(a.ccadj[i] + 2), HOST_CCREG);
    const jaddr = here();
    x.emit_jns(0);
    add_cycle_stub(i, jaddr, here(), 0, value_of(address_of(i, 8)), NOTTAKEN);
}

fn inverted_exit(i: usize, adj: i32) void {
    const branch = &r.branch_regs[i];
    if (adj != 0) {
        x.emit_addimm(HOST_CCREG, -divided(adj), HOST_CCREG);
    }
    w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    w.load_regs_bt(&branch.regmap, branch.is32, d.ba[i]);
    finish_taken(i);
}

const Jumps = struct {
    taken: i64 = 0,
    nottaken: i64 = 0,
    nottaken1: i64 = 0,
};

fn link_here(i: usize) void {
    linker.add(here(), d.ba[i], internal(i));
}

fn remember_or_link(i: usize, invert: bool, slot: *i64) void {
    if (invert) {
        slot.* = here();
    } else {
        link_here(i);
    }
}

fn high_after(i: usize, o: Operands, invert: bool, jumps: *Jumps) void {
    const op = d.opcode[i];
    if (op == 4) {
        compare_high(o);
        jumps.nottaken1 = here();
        x.emit_jne(1);
    }
    if (op == 5) {
        compare_high(o);
        remember_or_link(i, invert, &jumps.taken);
        x.emit_jne(0);
    }
    if (op == 6) {
        x.emit_test(o.s1h, o.s1h);
        remember_or_link(i, invert, &jumps.taken);
        x.emit_js(0);
        jumps.nottaken1 = here();
        x.emit_jne(1);
    }
    if (op == 7) {
        x.emit_test(o.s1h, o.s1h);
        jumps.nottaken1 = here();
        x.emit_js(1);
        remember_or_link(i, invert, &jumps.taken);
        x.emit_jne(0);
    }
}

fn low_after(i: usize, o: Operands, invert: bool, jumps: *Jumps) void {
    const op = d.opcode[i];
    if (op == 4) {
        compare_low(o);
        if (invert) {
            jumps.nottaken = here();
            x.emit_jne(1);
        } else {
            link_here(i);
            x.emit_jeq(0);
        }
    }
    if (op == 5) {
        compare_low(o);
        if (invert) {
            jumps.nottaken = here();
            x.emit_jeq(1);
        } else {
            link_here(i);
            x.emit_jne(0);
        }
    }
    if (op == 6) {
        x.emit_cmpimm(o.s1l, 1);
        if (invert) {
            jumps.nottaken = here();
            if (o.only32) {
                x.emit_jge(1);
            } else {
                x.emit_jae(1);
            }
        } else {
            link_here(i);
            if (o.only32) {
                x.emit_jl(0);
            } else {
                x.emit_jb(0);
            }
        }
    }
    if (op == 7) {
        x.emit_cmpimm(o.s1l, 1);
        if (invert) {
            jumps.nottaken = here();
            if (o.only32) {
                x.emit_jl(1);
            } else {
                x.emit_jb(1);
            }
        } else {
            link_here(i);
            if (o.only32) {
                x.emit_jge(0);
            } else {
                x.emit_jae(0);
            }
        }
    }
}

fn compare_before(i: usize, o: Operands, jumps: *Jumps) void {
    const kind = condition(i);
    if (!o.only32) {
        if (kind == 4) {
            compare_high(o);
            jumps.nottaken1 = here();
            x.emit_jne(2);
        }
        if (kind == 5) {
            compare_high(o);
            jumps.taken = here();
            x.emit_jne(1);
        }
        if (kind == 6) {
            x.emit_test(o.s1h, o.s1h);
            jumps.taken = here();
            x.emit_js(1);
            jumps.nottaken1 = here();
            x.emit_jne(2);
        }
        if (kind == 7) {
            x.emit_test(o.s1h, o.s1h);
            jumps.nottaken1 = here();
            x.emit_js(2);
            jumps.taken = here();
            x.emit_jne(1);
        }
    }
    if (kind == 4) {
        compare_low(o);
        jumps.nottaken = here();
        x.emit_jne(2);
    }
    if (kind == 5) {
        compare_low(o);
        jumps.nottaken = here();
        x.emit_jeq(2);
    }
    if (kind == 6) {
        x.emit_cmpimm(o.s1l, 1);
        jumps.nottaken = here();
        if (o.only32) {
            x.emit_jge(2);
        } else {
            x.emit_jae(2);
        }
    }
    if (kind == 7) {
        x.emit_cmpimm(o.s1l, 1);
        jumps.nottaken = here();
        if (o.only32) {
            x.emit_jl(2);
        } else {
            x.emit_jb(2);
        }
    }
}

pub fn cjump_assemble(i: usize, i_regs: *const a.RegStat) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    const invert = !w.match_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    const usable_before = s_.cop1_usable;
    var unconditional = false;
    var never = false;
    const early = d.ooo[i] != 0;
    var o = operands(if (early) branch else i_regs, i);
    if (d.rs1[i] == 0 and d.rs2[i] == 0) {
        if ((d.opcode[i] & 1) != 0) {
            never = true;
        } else {
            unconditional = true;
        }
    } else if (d.rs1[i] == 0) {
        o.s1l = o.s2l;
        o.s1h = o.s2h;
        o.s2l = -1;
        o.s2h = -1;
        o.only32 = a.test_bit(regs.was32, d.rs2[i]);
    } else if (d.rs2[i] == 0) {
        o.s2l = -1;
        o.s2h = -1;
        o.only32 = a.test_bit(regs.was32, d.rs1[i]);
    } else {
        o.only32 = a.test_bit(regs.was32, d.rs1[i]) and a.test_bit(regs.was32, d.rs2[i]);
    }
    if (early) {
        w.address_generation(i + 1, i_regs, &regs.regmap_entry);
        delay_slot(i + 1, i_regs);
        invalidate_for_branch(i);
        w.load_regs(&regs.regmap, &branch.regmap, regs.was32, d.rs1[i], d.rs2[i]);
        w.load_regs(&regs.regmap, &branch.regmap, regs.was32, CCREG, CCREG);
        if (unconditional) {
            w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
            unconditional_first(i);
        } else if (never) {
            never_first(i);
        } else {
            var jumps: Jumps = .{};
            const adj = do_cc(i, -1, 0, invert);
            if (adj != 0 and !invert) {
                count_target(i, adj);
            }
            if (!o.only32) {
                high_after(i, o, invert, &jumps);
            }
            low_after(i, o, invert, &jumps);
            if (invert) {
                x.set_jump_target(jumps.taken, here());
                inverted_exit(i, adj);
                x.set_jump_target(jumps.nottaken, here());
            }
            x.set_jump_target(jumps.nottaken1, here());
            if (adj != 0 and !invert) {
                x.emit_addimm(HOST_CCREG, divided(adj), HOST_CCREG);
            }
        }
    } else {
        var jumps: Jumps = .{};
        if (!unconditional and !never) {
            compare_before(i, o, &jumps);
        }
        const unneeded = delay_unneeded(i);
        if (!never) {
            x.set_jump_target(jumps.taken, here());
            taken_path(i, unneeded);
        }
        s_.cop1_usable = usable_before;
        if (!unconditional) {
            x.set_jump_target(jumps.nottaken1, here());
            x.set_jump_target(jumps.nottaken, here());
            not_taken_path(i, unneeded);
        }
    }
}

fn sign_branch(i: usize, value: i64, invert: bool, nottaken: *i64) void {
    const op2 = d.opcode2[i];
    if (op2 == 0) {
        x.emit_test(value, value);
        if (invert) {
            nottaken.* = here();
            x.emit_jns(1);
        } else {
            link_here(i);
            x.emit_js(0);
        }
    }
    if (op2 == 1) {
        x.emit_test(value, value);
        if (invert) {
            nottaken.* = here();
            x.emit_js(1);
        } else {
            link_here(i);
            x.emit_jns(0);
        }
    }
}

pub fn sjump_assemble(i: usize, i_regs: *const a.RegStat) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    const invert = !w.match_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    const usable_before = s_.cop1_usable;
    var unconditional = false;
    var never = false;
    var only32 = false;
    const early = d.ooo[i] != 0;
    const o = operands(if (early) branch else i_regs, i);
    if (d.rs1[i] == 0) {
        if ((d.opcode2[i] & 1) != 0) {
            unconditional = true;
        } else {
            never = true;
        }
    } else {
        only32 = a.test_bit(regs.was32, d.rs1[i]);
    }
    if (early) {
        w.address_generation(i + 1, i_regs, &regs.regmap_entry);
        delay_slot(i + 1, i_regs);
        invalidate_for_branch(i);
        w.load_regs(&regs.regmap, &branch.regmap, regs.was32, d.rs1[i], d.rs1[i]);
        w.load_regs(&regs.regmap, &branch.regmap, regs.was32, CCREG, CCREG);
        if (d.rt1[i] == 31) {
            const rt = find(branch, 31);
            if (rt >= 0) {
                x.emit_movimm(value_of(address_of(i, 8)), rt);
            }
        }
        if (unconditional) {
            w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
            unconditional_first(i);
        } else if (never) {
            never_first(i);
        } else {
            var nottaken: i64 = 0;
            const adj = do_cc(i, -1, 0, invert);
            if (adj != 0 and !invert) {
                count_target(i, adj);
            }
            sign_branch(i, if (!only32) o.s1h else o.s1l, invert, &nottaken);
            if (invert) {
                inverted_exit(i, adj);
                x.set_jump_target(nottaken, here());
            }
            if (adj != 0 and !invert) {
                x.emit_addimm(HOST_CCREG, divided(adj), HOST_CCREG);
            }
        }
    } else {
        var nottaken: i64 = 0;
        if (!unconditional) {
            const value = if (!only32) o.s1h else o.s1l;
            if ((d.opcode2[i] & 0x1d) == 0) {
                x.emit_test(value, value);
                nottaken = here();
                x.emit_jns(1);
            }
            if ((d.opcode2[i] & 0x1d) == 1) {
                x.emit_test(value, value);
                nottaken = here();
                x.emit_js(1);
            }
        }
        const unneeded = delay_unneeded(i);
        if (!never) {
            taken_path(i, unneeded);
        }
        s_.cop1_usable = usable_before;
        if (!unconditional) {
            x.set_jump_target(nottaken, here());
            not_taken_path(i, unneeded);
        }
    }
}

fn float_check(i: usize, map: *const [HOST_REGS]i8, i_regs: *const a.RegStat) void {
    if (s_.cop1_usable) {
        return;
    }
    const cs = in_map(map, CSREG);
    x.emit_testimm(cs, 0x20000000);
    const jaddr = here();
    x.emit_jeq(0);
    s_.add(.{ .kind = s_.FP_STUB, .addr = jaddr, .retaddr = here(), .i = i, .host = cs, .regs = i_regs, .adjust = 0, .reglist = 0 });
    s_.cop1_usable = true;
}

pub fn fjump_assemble(i: usize, i_regs: *const a.RegStat) void {
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    const invert = !w.match_bt(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    const early = d.ooo[i] != 0;
    var fs: i64 = 0;
    if (early) {
        fs = find(branch, FSREG);
        w.address_generation(i + 1, i_regs, &regs.regmap_entry);
    } else {
        fs = find(i_regs, FSREG);
    }
    float_check(i, &i_regs.regmap, i_regs);
    const on_true = (a.source[i] & 0x10000) != 0;
    var nottaken: i64 = 0;
    if (early) {
        delay_slot(i + 1, i_regs);
        invalidate_for_branch(i);
        w.load_regs(&regs.regmap, &branch.regmap, regs.was32, d.rs1[i], d.rs1[i]);
        w.load_regs(&regs.regmap, &branch.regmap, regs.was32, CCREG, CCREG);
        const adj = do_cc(i, -1, 0, invert);
        if (adj != 0 and !invert) {
            count_target(i, adj);
        }
        x.emit_testimm(fs, 0x800000);
        if (invert) {
            nottaken = here();
            if (on_true) {
                x.emit_jeq(1);
            } else {
                x.emit_jne(1);
            }
        } else {
            link_here(i);
            if (on_true) {
                x.emit_jne(0);
            } else {
                x.emit_jeq(0);
            }
        }
        if (invert) {
            inverted_exit(i, adj);
            x.set_jump_target(nottaken, here());
        }
        if (adj != 0 and !invert) {
            x.emit_addimm(HOST_CCREG, divided(adj), HOST_CCREG);
        }
    } else {
        x.emit_testimm(fs, 0x800000);
        nottaken = here();
        if (on_true) {
            x.emit_jeq(1);
        } else {
            x.emit_jne(1);
        }
        const unneeded = delay_unneeded(i);
        taken_path(i, unneeded);
        x.set_jump_target(nottaken, here());
        not_taken_path(i, unneeded);
    }
}

fn free_register(regs: *const a.RegStat, i: usize, from: usize, skip_target: bool) usize {
    for (from..HOST_REGS) |hr| {
        const held = @as(i32, regs.regmap[hr]) & 63;
        const reserved = hr == EXCLUDED or hr == HOST_CCREG or (skip_target and hr == HOST_BTREG);
        if (!reserved and held != d.rs1[i] and held != d.rs2[i]) {
            return hr;
        }
    }
    return HOST_REGS;
}

const Choice = struct {
    addr: i64 = 0,
    alt: i64 = 0,
    ntaddr: i64 = 0,
};

fn target_select(i: usize, o: Operands, pick: Choice) void {
    const taken = value_of(d.ba[i]);
    const next = value_of(address_of(i, 8));
    const kind = condition(i);
    const op = d.opcode[i];
    const op2 = d.opcode2[i];
    if (kind == 4) {
        x.emit_mov2imm_compact(taken, pick.addr, next, pick.alt);
        if (o.s1h >= 0) {
            compare_high(o);
            x.emit_cmovne_reg(pick.alt, pick.addr);
        }
        compare_low(o);
        x.emit_cmovne_reg(pick.alt, pick.addr);
    }
    if (kind == 5) {
        x.emit_mov2imm_compact(next, pick.addr, taken, pick.alt);
        if (o.s1h >= 0) {
            compare_high(o);
            x.emit_cmovne_reg(pick.alt, pick.addr);
        }
        compare_low(o);
        x.emit_cmovne_reg(pick.alt, pick.addr);
    }
    if (kind == 6) {
        x.emit_mov2imm_compact(taken, pick.alt, next, pick.addr);
        x.emit_cmpimm(o.s1l, 1);
        if (o.s1h >= 0) {
            x.emit_mov(pick.addr, pick.ntaddr);
        }
        x.emit_cmovl_reg(pick.alt, pick.addr);
        if (o.s1h >= 0) {
            x.emit_test(o.s1h, o.s1h);
            x.emit_cmovne_reg(pick.ntaddr, pick.addr);
            x.emit_cmovs_reg(pick.alt, pick.addr);
        }
    }
    if (kind == 7) {
        x.emit_mov2imm_compact(taken, pick.addr, next, pick.ntaddr);
        x.emit_cmpimm(o.s1l, 1);
        if (o.s1h >= 0) {
            x.emit_mov(pick.addr, pick.alt);
        }
        x.emit_cmovl_reg(pick.ntaddr, pick.addr);
        if (o.s1h >= 0) {
            x.emit_test(o.s1h, o.s1h);
            x.emit_cmovne_reg(pick.alt, pick.addr);
            x.emit_cmovs_reg(pick.ntaddr, pick.addr);
        }
    }
    if (op == 1 and (op2 & 0x2D) == 0) {
        x.emit_mov2imm_compact(taken, pick.alt, next, pick.addr);
        sign_test(o);
        x.emit_cmovs_reg(pick.alt, pick.addr);
    }
    if (op == 1 and (op2 & 0x2D) == 1) {
        x.emit_mov2imm_compact(taken, pick.addr, next, pick.alt);
        sign_test(o);
        x.emit_cmovs_reg(pick.alt, pick.addr);
    }
    if (op == 0x11 and op2 == 0x08) {
        if ((a.source[i] & 0x10000) != 0) {
            flag_select(o, taken, pick.alt, next, pick.addr, pick);
        } else {
            flag_select(o, taken, pick.addr, next, pick.alt, pick);
        }
    }
}

fn sign_test(o: Operands) void {
    if (o.s1h >= 0) {
        x.emit_test(o.s1h, o.s1h);
    } else {
        x.emit_test(o.s1l, o.s1l);
    }
}

fn flag_select(o: Operands, first: i64, first_reg: i64, second: i64, second_reg: i64, pick: Choice) void {
    x.emit_mov2imm_compact(first, first_reg, second, second_reg);
    x.emit_testimm(o.s1l, 0x800000);
    x.emit_cmovne_reg(pick.alt, pick.addr);
}

fn return_target(i: usize) void {
    const branch = &r.branch_regs[i];
    var o = operands(branch, i);
    if (d.rs1[i] == 0) {
        o.s1l = o.s2l;
        o.s1h = o.s2h;
        o.s2l = -1;
        o.s2h = -1;
    } else if (d.rs2[i] == 0) {
        o.s2l = -1;
        o.s2h = -1;
    }
    if (a.test_bit(branch.is32, d.rs1[i]) and a.test_bit(branch.is32, d.rs2[i])) {
        o.s1h = -1;
        o.s2h = -1;
    }
    var pick: Choice = .{};
    const first = free_register(branch, i, 0, false);
    const second = free_register(branch, i, first + 1, false);
    if (first < HOST_REGS) {
        pick.addr = @intCast(first);
    }
    if (second < HOST_REGS) {
        pick.alt = @intCast(second);
    }
    if ((d.opcode[i] & 0x2E) == 6) {
        pick.ntaddr = @intCast(free_register(branch, i, second + 1, false));
    }
    target_select(i, o, pick);
    x.emit_writeword(pick.addr, s_.hot_address(@ptrCast(&state.hot.pcaddr)));
}

fn jump_register(i: usize) i64 {
    const branch = &r.branch_regs[i];
    if (delay_uses(i, d.rs1[i])) {
        return find(branch, RTEMP);
    }
    return find(branch, d.rs1[i]);
}

fn conditional(kind: u8) bool {
    return kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP;
}

pub fn do_ccstub(n: usize) void {
    const stub = s_.list[n];
    x.set_jump_target(stub.addr, here());
    const i = stub.i;
    const branch = &r.branch_regs[i];
    const regs = &a.regs[i];
    const taken = stub.host;
    if (taken == NULLDS) {
        w.wb_dirtys(&regs.regmap, regs.is32, regs.dirty);
    } else if (taken != TAKEN) {
        w.wb_dirtys(&branch.regmap, branch.is32, branch.dirty);
    } else if (internal(i)) {
        w.wb_needed_dirtys(&branch.regmap, branch.is32, branch.dirty, d.ba[i]);
    }
    if (stub.pc != -1) {
        x.emit_movimm(stub.pc, 0);
        x.emit_writeword(0, s_.hot_address(@ptrCast(&state.hot.pcaddr)));
    } else if (conditional(d.itype[i])) {
        return_target(i);
    } else if (d.itype[i] == d.RJUMP) {
        x.emit_writeword(jump_register(i), s_.hot_address(@ptrCast(&state.hot.pcaddr)));
    }
    if (stub.adjust != 0) {
        x.emit_addimm(HOST_CCREG, divided(stub.adjust), HOST_CCREG);
    }
    x.emit_call(state.links.cc_interrupt);
    if (stub.adjust != 0) {
        x.emit_addimm(HOST_CCREG, -divided(stub.adjust), HOST_CCREG);
    }
    if (taken == TAKEN) {
        if (internal(i)) {
            w.load_needed_regs(&branch.regmap, &a.regs[target_index(i)].regmap_entry);
        } else if (d.itype[i] == d.RJUMP) {
            x.emit_readword(s_.hot_address(@ptrCast(&state.hot.pcaddr)), jump_register(i));
        }
    } else if (taken == NOTTAKEN) {
        reload_after(i, &branch.regmap);
    } else if (taken == NULLDS) {
        reload_after(i, &regs.regmap);
    } else {
        w.load_all_regs(&branch.regmap);
    }
    x.emit_jmp(stub.retaddr);
}

fn reload_after(i: usize, map: *const [HOST_REGS]i8) void {
    if (i + 2 < d.slen) {
        w.load_needed_regs(map, &r.regmap_pre[i + 2]);
    } else {
        w.load_all_regs(map);
    }
}

pub fn extjump(addr: i64, target: u32, handler: i64) void {
    const code: [*]const u8 = @ptrFromInt(@as(usize, @intCast(addr)));
    const field = if (code[0] == 0x0f) addr + 2 else addr + 1;
    x.emit_lea_rip(field, x.ARG1_REG);
    x.emit_movimm(value_of(target), x.ARG2_REG);
    x.emit_jmp(handler);
}

fn leave_block(target: u32) void {
    const branch_addr = here();
    x.emit_jmp(0);
    const stub = here();
    const compiled = linker.check_addr(target);
    extjump(branch_addr, target, state.links.dyna_linker_ds);
    if (compiled != 0) {
        x.set_jump_target(branch_addr, compiled);
        linker.add_link(target, stub);
    } else {
        x.set_jump_target(branch_addr, stub);
    }
}

const Span = struct {
    jumps: Jumps = .{},
    unconditional: bool = false,
    pick: Choice = .{},
};

fn span_registers(i: usize, i_regs: *const a.RegStat) Choice {
    var pick: Choice = .{};
    var from: usize = 0;
    if (i_regs.regmap[@intCast(HOST_BTREG)] < 0) {
        pick.addr = HOST_BTREG;
    } else {
        const first = free_register(i_regs, i, 0, false);
        pick.addr = @intCast(first);
        from = first + 1;
    }
    const second = free_register(i_regs, i, from, true);
    if (second < HOST_REGS) {
        pick.alt = @intCast(second);
    }
    if ((d.opcode[i] & 0x2E) == 6) {
        pick.ntaddr = @intCast(free_register(i_regs, i, second + 1, true));
    }
    return pick;
}

fn span_likely(i: usize, o: Operands, jumps: *Jumps) void {
    const op = d.opcode[i] & 0x3f;
    if (op == 0x14) {
        if (o.s1h >= 0) {
            compare_high(o);
            jumps.nottaken1 = here();
            x.emit_jne(0);
        }
        compare_low(o);
        jumps.nottaken = here();
        x.emit_jne(0);
    }
    if (op == 0x15) {
        if (o.s1h >= 0) {
            compare_high(o);
            jumps.taken = here();
            x.emit_jne(0);
        }
        compare_low(o);
        jumps.nottaken = here();
        x.emit_jeq(0);
        x.set_jump_target(jumps.taken, here());
    }
    if (op == 0x16) {
        if (o.s1h >= 0) {
            x.emit_test(o.s1h, o.s1h);
            jumps.taken = here();
            x.emit_js(0);
            jumps.nottaken1 = here();
            x.emit_jne(0);
        }
        x.emit_cmpimm(o.s1l, 1);
        jumps.nottaken = here();
        if (o.s1h >= 0) {
            x.emit_jae(0);
        } else {
            x.emit_jge(0);
        }
        x.set_jump_target(jumps.taken, here());
    }
    if (op == 0x17) {
        if (o.s1h >= 0) {
            x.emit_test(o.s1h, o.s1h);
            jumps.nottaken1 = here();
            x.emit_js(0);
            jumps.taken = here();
            x.emit_jne(0);
        }
        x.emit_cmpimm(o.s1l, 1);
        jumps.nottaken = here();
        if (o.s1h >= 0) {
            x.emit_jb(0);
        } else {
            x.emit_jl(0);
        }
        x.set_jump_target(jumps.taken, here());
    }
}

fn span_sign(i: usize, o: Operands, pick: Choice, jumps: *Jumps) void {
    const op2 = d.opcode2[i];
    const taken = value_of(d.ba[i]);
    const next = value_of(address_of(i, 8));
    if (op2 == 0) {
        x.emit_mov2imm_compact(taken, pick.alt, next, pick.addr);
        sign_test(o);
        x.emit_cmovs_reg(pick.alt, pick.addr);
    }
    if (op2 == 1) {
        x.emit_mov2imm_compact(taken, pick.addr, next, pick.alt);
        sign_test(o);
        x.emit_cmovs_reg(pick.alt, pick.addr);
    }
    if (op2 == 2) {
        sign_test(o);
        jumps.nottaken = here();
        x.emit_jns(0);
    }
    if (op2 == 3) {
        sign_test(o);
        jumps.nottaken = here();
        x.emit_js(0);
    }
}

fn span_float(i: usize, i_regs: *const a.RegStat, o: Operands, pick: Choice, jumps: *Jumps) void {
    float_check(i, &i_regs.regmap, i_regs);
    const taken = value_of(d.ba[i]);
    const next = value_of(address_of(i, 8));
    const form = a.source[i] & 0x30000;
    if (form == 0 or form == 0x10000) {
        if (form == 0) {
            x.emit_mov2imm_compact(taken, pick.addr, next, pick.alt);
        } else {
            x.emit_mov2imm_compact(taken, pick.alt, next, pick.addr);
        }
        x.emit_testimm(o.s1l, 0x800000);
        x.emit_cmovne_reg(pick.alt, pick.addr);
    } else {
        x.emit_testimm(o.s1l, 0x800000);
        jumps.nottaken = here();
        if (form == 0x20000) {
            x.emit_jne(0);
        } else {
            x.emit_jeq(0);
        }
    }
}

fn span_condition(i: usize, i_regs: *const a.RegStat, o: Operands, span: *Span) void {
    const op = d.opcode[i];
    const op2 = d.opcode2[i];
    const taken = value_of(d.ba[i]);
    const next = value_of(address_of(i, 8));
    const pick = span.pick;
    if (op == 2) {
        span.unconditional = true;
    }
    if (op == 3) {
        x.emit_movimm(next, find(i_regs, 31));
        span.unconditional = true;
    }
    if (op == 0 and (op2 & 0x3E) == 8) {
        x.emit_mov(o.s1l, pick.addr);
        if (op2 == 9) {
            x.emit_movimm(next, find(i_regs, d.rt1[i]));
        }
    }
    if (op == 4 and d.rs1[i] == d.rs2[i]) {
        span.unconditional = true;
    } else if (op == 4 or op == 5) {
        if (op == 4) {
            x.emit_mov2imm_compact(taken, pick.addr, next, pick.alt);
        } else {
            x.emit_mov2imm_compact(next, pick.addr, taken, pick.alt);
        }
        if (o.s1h >= 0) {
            compare_high(o);
            x.emit_cmovne_reg(pick.alt, pick.addr);
        }
        compare_low(o);
        x.emit_cmovne_reg(pick.alt, pick.addr);
    }
    span_likely(i, o, &span.jumps);
    if (op == 6 or op == 7) {
        target_select(i, o, pick);
    }
    if (op == 1) {
        span_sign(i, o, pick, &span.jumps);
    }
    if (op == 0x11 and op2 == 0x08) {
        span_float(i, i_regs, o, pick, &span.jumps);
    }
}

pub fn pagespan_assemble(i: usize, i_regs: *const a.RegStat) void {
    const regs = &a.regs[i];
    var o = operands(i_regs, i);
    if (d.rs1[i] == 0) {
        o.s1l = o.s2l;
        o.s1h = o.s2h;
        o.s2l = -1;
        o.s2h = -1;
    } else if (d.rs2[i] == 0) {
        o.s2l = -1;
        o.s2h = -1;
    }
    if (a.test_bit(i_regs.is32, d.rs1[i]) and a.test_bit(i_regs.is32, d.rs2[i])) {
        o.s1h = -1;
        o.s2h = -1;
    }
    var span: Span = .{ .pick = span_registers(i, i_regs) };
    if ((d.opcode[i] & 0x2e) == 4 or d.opcode[i] == 0x11) {
        w.load_regs(&regs.regmap_entry, &regs.regmap, regs.was32, CCREG, CCREG);
    }
    span_condition(i, i_regs, o, &span);
    const likely = d.likely[i] != 0;
    x.emit_addimm(HOST_CCREG, divided(a.ccadj[i] + 1), HOST_CCREG);
    w.wb_dirtys(&regs.regmap, regs.is32, regs.dirty);
    if (likely or span.unconditional) {
        x.emit_movimm(value_of(d.ba[i]), HOST_BTREG);
    } else if (span.pick.addr != HOST_BTREG) {
        x.emit_mov(span.pick.addr, HOST_BTREG);
    }
    leave_block(address_of(i, 5));
    if (likely) {
        x.set_jump_target(span.jumps.nottaken1, here());
        x.set_jump_target(span.jumps.nottaken, here());
        x.emit_addimm(HOST_CCREG, divided(a.ccadj[i] + 2), HOST_CCREG);
        w.wb_dirtys(&regs.regmap, regs.is32, regs.dirty);
        x.emit_test(HOST_CCREG, HOST_CCREG);
        const jaddr = here();
        x.emit_js(0);
        x.emit_movimm(value_of(address_of(i, 8)), 0);
        x.emit_writeword(0, s_.hot_address(@ptrCast(&state.hot.pcaddr)));
        x.emit_call(state.links.cc_interrupt);
        x.set_jump_target(jaddr, here());
        leave_block(address_of(i, 8));
    }
}

pub fn pagespan_delay_slot() void {
    const regs = &a.regs[0];
    const host: usize = @intCast(HOST_CCREG);
    x.emit_addimm(HOST_CCREG, divided(1), HOST_CCREG);
    if (regs.regmap[host] != CCREG) {
        w.wb_register(CCREG, &regs.regmap_entry, regs.wasdirty, regs.was32);
    }
    if (regs.regmap[@intCast(HOST_BTREG)] != BTREG) {
        x.emit_writeword(HOST_BTREG, s_.hot_address(@ptrCast(&state.hot.branch_target)));
    }
    w.load_regs(&regs.regmap_entry, &regs.regmap, regs.was32, d.rs1[0], d.rs2[0]);
    w.address_generation(0, regs, &regs.regmap_entry);
    load_memory_registers(0);
    s_.cop1_usable = false;
    s_.is_delayslot = false;
    instruction(0, regs);
    var btaddr = find(regs, BTREG);
    if (btaddr < 0) {
        btaddr = find(regs, -1);
        x.emit_readword(s_.hot_address(@ptrCast(&state.hot.branch_target)), btaddr);
    }
    if (regs.regmap[host] != CCREG) {
        x.emit_loadreg(CCREG, HOST_CCREG);
    }
    x.emit_test(HOST_CCREG, HOST_CCREG);
    const jaddr = here();
    x.emit_js(0);
    w.wb_dirtys(&regs.regmap, regs.is32, regs.dirty);
    x.emit_writeword(btaddr, s_.hot_address(@ptrCast(&state.hot.pcaddr)));
    x.emit_call(state.links.cc_interrupt);
    w.load_all_regs(&regs.regmap);
    x.set_jump_target(jaddr, here());
    const after = a.start +% 4;
    x.emit_cmpimm(btaddr, value_of(after));
    const branch = here();
    x.emit_jeq(0);
    w.store_regs_bt(&regs.regmap, regs.is32, regs.dirty, 0xFFFFFFFF);
    x.emit_jmp(state.links.jump_vaddr[@intCast(btaddr)]);
    x.set_jump_target(branch, here());
    w.store_regs_bt(&regs.regmap, regs.is32, regs.dirty, after);
    w.load_regs_bt(&regs.regmap, regs.is32, after);
}
