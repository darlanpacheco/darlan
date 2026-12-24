const d = @import("decode.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const x = @import("assem.zig");
const state = @import("state.zig");
const w = @import("writeback.zig");
const e = @import("assemble.zig");
const s_ = @import("stubs.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG: i64 = a.HOST_CCREG;
const CCREG: i32 = d.CCREG;
const FSREG: i32 = d.FSREG;
const CP0_COUNT = 9;
const CP0_COMPARE = 11;
const CP0_STATUS = 12;

const find = s_.find;
const here = s_.here;

fn register_list(i_regs: *const a.RegStat) u32 {
    var list: u32 = 0;
    for (0..HOST_REGS) |hr| {
        if (i_regs.regmap[hr] >= 0) {
            list = list | (@as(u32, 1) << @as(u5, @intCast(hr)));
        }
    }
    return list;
}

fn store_counter(cc: i64) void {
    if (cc >= 0) {
        x.emit_storereg(CCREG, cc);
    }
}

fn move_from_cop0(i: usize, i_regs: *const a.RegStat, list_in: u32) void {
    var list = list_in;
    if (d.rt1[i] == 0) {
        return;
    }
    const t = find(i_regs, d.rt1[i]);
    const copr = (a.source[i] >> 11) & 0x1f;
    if (t < 0) {
        return;
    }
    list = list & ~(@as(u32, 1) << @as(u5, @intCast(t)));
    store_counter(find(i_regs, CCREG));
    e.save_regs(list);
    x.emit_movimm(copr, x.ARG1_REG);
    x.emit_movimm(s_.divided(a.ccadj[i]), x.ARG2_REG);
    x.emit_call(state.links.mfc0);
    e.restore_regs(list);
    x.emit_readword(s_.hot_address(&state.hot.rt), t);
}

fn move_to_cop0(i: usize, i_regs: *const a.RegStat, list: u32) void {
    const s = find(i_regs, d.rs1[i]);
    const copr = (a.source[i] >> 11) & 0x1f;
    x.emit_writeword(s, s_.hot_address(&state.hot.rt));
    const cc = find(i_regs, CCREG);
    store_counter(cc);
    e.save_regs(list);
    x.emit_movimm(copr, x.ARG1_REG);
    x.emit_movimm(s_.divided(a.ccadj[i] + @intFromBool(copr == CP0_STATUS)), x.ARG2_REG);
    x.emit_movimm(s_.pc_of(i), x.ARG3_REG);
    x.emit_call(state.links.mtc0);
    e.restore_regs(list);
    if (copr == CP0_COUNT or copr == CP0_STATUS) {
        x.emit_cmpmem_imm(s_.hot_address(&state.hot.pending_exception), 0);
        const jaddr = here();
        x.emit_jeq(0);
        w.load_all_consts(&a.regs[i].regmap_entry, a.regs[i].was32, a.regs[i].wasdirty, a.regs[i].wasconst, i);
        w.wb_dirtys(&i_regs.regmap_entry, i_regs.was32, i_regs.wasdirty);
        x.emit_jmp(state.links.do_interrupt);
        x.set_jump_target(jaddr, here());
    }
    if (copr == CP0_COUNT or copr == CP0_COMPARE or copr == CP0_STATUS) {
        if (cc >= 0) {
            x.emit_loadreg(CCREG, cc);
        }
    }
    s_.cop1_usable = false;
}

fn call_saved(handler: i64, list: u32) void {
    e.save_regs(list);
    x.emit_call(handler);
    e.restore_regs(list);
}

fn write_tlb(i: usize, i_regs: *const a.RegStat, list: u32, handler: i64) void {
    store_counter(find(i_regs, CCREG));
    e.save_regs(list);
    x.emit_movimm(s_.pc_of(i), x.ARG1_REG);
    x.emit_movimm(s_.divided(a.ccadj[i]), x.ARG2_REG);
    x.emit_call(handler);
    e.restore_regs(list);
}

pub fn cop0_assemble(i: usize, i_regs: *const a.RegStat) void {
    const list = register_list(i_regs);
    const op2 = d.opcode2[i];
    if (op2 == 0) {
        move_from_cop0(i, i_regs, list);
    } else if (op2 == 4) {
        move_to_cop0(i, i_regs, list);
    } else {
        const funct = a.source[i] & 0x3f;
        if (funct == 0x08) {
            call_saved(state.links.tlbp, list);
        } else if (funct == 0x01) {
            call_saved(state.links.tlbr, list);
        } else if (funct == 0x02) {
            write_tlb(i, i_regs, list, state.links.tlbwi);
        } else if (funct == 0x06) {
            write_tlb(i, i_regs, list, state.links.tlbwr);
        } else if (funct == 0x18) {
            if (i_regs.regmap[@intCast(HOST_CCREG)] != CCREG) {
                x.emit_loadreg(CCREG, HOST_CCREG);
            }
            x.emit_addimm(HOST_CCREG, s_.divided(a.ccadj[i]), HOST_CCREG);
            x.emit_jmp(state.links.jump_eret);
        }
    }
}

pub fn syscall_assemble(i: usize, i_regs: *const a.RegStat) void {
    _ = i_regs;
    x.emit_movimm(s_.pc_of(i), 0);
    x.emit_addimm(HOST_CCREG, s_.divided(a.ccadj[i]), HOST_CCREG);
    x.emit_jmp(state.links.jump_syscall);
}
