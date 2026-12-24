const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const x = @import("assem.zig");
const w = @import("writeback.zig");
const c = @import("system.zig");
const s_ = @import("stubs.zig");
const b = @import("branches.zig");
const linker = @import("linker.zig");
const state = @import("state.zig");

const HOST_CCREG: i64 = a.HOST_CCREG;
const CCREG: i32 = d.CCREG;
const INVCP: i32 = a.INVCP;

const here = s_.here;
const divided = s_.divided;

fn unconditional_jump(i: usize) bool {
    return d.itype[i] == d.UJUMP or d.itype[i] == d.RJUMP or (a.source[i] >> 16) == 0x1000;
}

fn follows_jump(i: usize) bool {
    return i >= 2 and unconditional_jump(i - 2);
}

fn is_branch(kind: u8) bool {
    return kind == d.RJUMP or kind == d.UJUMP or kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP;
}

fn conditional(kind: u8) bool {
    return kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP;
}

fn preload(i: usize, register: i32) void {
    const regs = &a.regs[i];
    w.load_regs(&regs.regmap_entry, &regs.regmap, regs.was32, register, register);
}

fn preload_delay_slot(i: usize) void {
    if (d.rs1[i + 1] != d.rs1[i] and d.rs1[i + 1] != d.rs2[i]) {
        preload(i, d.rs1[i + 1]);
    }
    if (d.rs2[i + 1] != d.rs1[i + 1] and d.rs2[i + 1] != d.rs1[i] and d.rs2[i + 1] != d.rs2[i]) {
        preload(i, d.rs2[i + 1]);
    }
    if (d.itype[i + 1] == d.STORE or d.itype[i + 1] == d.STORELR or (d.opcode[i + 1] & 0x3b) == 0x39) {
        preload(i, INVCP);
    }
}

fn not_written(i: usize, register: u8) bool {
    return register != d.rt1[i] and register != d.rt2[i];
}

fn preload_next(i: usize) void {
    if (d.rs1[i + 1] != d.rs1[i] and d.rs1[i + 1] != d.rs2[i]) {
        if (not_written(i, d.rs1[i + 1])) {
            preload(i, d.rs1[i + 1]);
        }
    }
    if (d.rs2[i + 1] != d.rs1[i + 1] and d.rs2[i + 1] != d.rs1[i] and d.rs2[i + 1] != d.rs2[i]) {
        if (not_written(i, d.rs2[i + 1])) {
            preload(i, d.rs2[i + 1]);
        }
    }
}

fn entry(i: usize) void {
    const regs = &a.regs[i];
    const kind = d.itype[i];
    b.instr_addr[i] = here();
    b.prepare_entry(i);
    w.load_consts(&r.regmap_pre[i], &regs.regmap, regs.was32, i);
    if (is_branch(kind)) {
        preload_delay_slot(i);
    } else if (i + 1 < d.slen) {
        preload_next(i);
    }
    if (kind == d.CJUMP or kind == d.FJUMP) {
        preload(i, CCREG);
    }
    b.load_memory_registers(i);
    if (d.bt[i] != 0) {
        s_.cop1_usable = false;
    }
}

fn body(i: usize) bool {
    const regs = &a.regs[i];
    const kind = d.itype[i];
    if (kind == d.SYSCALL) {
        c.syscall_assemble(i, regs);
    } else if (kind == d.UJUMP) {
        b.ujump_assemble(i, regs);
    } else if (kind == d.RJUMP) {
        b.rjump_assemble(i, regs);
    } else if (kind == d.CJUMP) {
        b.cjump_assemble(i, regs);
    } else if (kind == d.SJUMP) {
        b.sjump_assemble(i, regs);
    } else if (kind == d.FJUMP) {
        b.fjump_assemble(i, regs);
    } else if (kind == d.SPAN) {
        b.pagespan_assemble(i, regs);
    } else {
        b.instruction(i, regs);
    }
    return is_branch(kind);
}

fn fall_through() void {
    const count = d.slen;
    const next = a.start +% @as(u32, @intCast(count * 4));
    if (count > 1) {
        const i = count - 2;
        if (unconditional_jump(i) or d.itype[count - 1] == d.SPAN) {
            return;
        }
        if (!conditional(d.itype[i])) {
            leave(count - 1, next);
        } else if (d.likely[i] == 0) {
            const branch = &r.branch_regs[i];
            w.store_regs_bt(&branch.regmap, branch.is32, branch.dirty, next);
        } else {
            const regs = &a.regs[i];
            w.store_regs_bt(&regs.regmap, regs.is32, regs.dirty, next);
        }
    } else {
        leave(count - 1, next);
    }
    linker.add(here(), next, false);
    x.emit_jmp(0);
}

fn leave(last: usize, next: u32) void {
    const regs = &a.regs[last];
    w.store_regs_bt(&regs.regmap, regs.is32, regs.dirty, next);
    if (regs.regmap[@intCast(HOST_CCREG)] != CCREG) {
        x.emit_loadreg(CCREG, HOST_CCREG);
    }
    x.emit_addimm(HOST_CCREG, divided(a.ccadj[last] + 1), HOST_CCREG);
}

fn stub(n: usize) void {
    const kind = s_.list[n].kind;
    if (kind == s_.CC_STUB) {
        b.do_ccstub(n);
    } else if (kind == s_.FP_STUB) {
        s_.do_cop1stub(n);
    } else if (kind == s_.INVCODE_STUB) {
        s_.do_invstub(n);
    } else if ((kind >= s_.STOREB_STUB and kind <= s_.STORED_STUB) or kind >= s_.STOREWL_STUB) {
        s_.do_writestub(n);
    } else {
        s_.do_readstub(n);
    }
}

pub fn assemble(delayed: bool) void {
    var skip = delayed;
    var is32_pre: u64 = 0;
    var dirty_pre: u64 = 0;
    linker.count = 0;
    s_.count = 0;
    s_.is_delayslot = false;
    s_.cop1_usable = false;
    if (delayed) {
        b.pagespan_delay_slot();
    }
    for (0..d.slen) |i| {
        if (skip) {
            skip = false;
            b.instr_addr[i] = 0;
            continue;
        }
        const regs = &a.regs[i];
        const kind = d.itype[i];
        if (!follows_jump(i)) {
            const u = liveness.unneeded_reg[i];
            const uu = liveness.unneeded_reg_upper[i];
            w.wb_sx(&r.regmap_pre[i], regs.wasdirty, is32_pre, regs.was32, uu);
            w.wb_valid(&r.regmap_pre[i], dirty_pre, regs.wasdirty, is32_pre, u, uu);
        }
        if (conditional(kind) and d.likely[i] == 0) {
            is32_pre = r.branch_regs[i].is32;
            dirty_pre = r.branch_regs[i].dirty;
        } else {
            is32_pre = regs.is32;
            dirty_pre = regs.dirty;
        }
        if (!follows_jump(i)) {
            w.wb_invalidate(&r.regmap_pre[i], &regs.regmap_entry, regs.wasdirty, regs.was32, liveness.unneeded_reg[i], liveness.unneeded_reg_upper[i]);
            w.loop_preload(&r.regmap_pre[i], &regs.regmap_entry);
        }
        entry(i);
        skip = body(i);
    }
    fall_through();
    for (0..s_.list.len) |n| {
        if (n >= s_.count) {
            break;
        }
        stub(n);
    }
}

pub fn link() void {
    for (0..linker.count) |n| {
        const item = linker.links[n];
        if (!item.internal) {
            const stub_start = here();
            const compiled = linker.check_addr(item.target);
            b.extjump(item.addr, item.target, state.links.dyna_linker);
            if (compiled != 0) {
                x.set_jump_target(item.addr, compiled);
                linker.add_link(item.target, stub_start);
            } else {
                x.set_jump_target(item.addr, stub_start);
            }
        } else {
            x.set_jump_target(item.addr, b.instr_addr[(item.target -% a.start) >> 2]);
        }
    }
}
