const d = @import("decode.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const x = @import("assem.zig");
const state = @import("state.zig");
const w = @import("writeback.zig");
const e = @import("assemble.zig");

pub const CC_STUB: u8 = 1;
pub const FP_STUB: u8 = 2;
pub const LOADB_STUB: u8 = 3;
pub const LOADH_STUB: u8 = 4;
pub const LOADW_STUB: u8 = 5;
pub const LOADD_STUB: u8 = 6;
pub const LOADBU_STUB: u8 = 7;
pub const LOADHU_STUB: u8 = 8;
pub const LOADWU_STUB: u8 = 9;
pub const STOREB_STUB: u8 = 10;
pub const STOREH_STUB: u8 = 11;
pub const STOREW_STUB: u8 = 12;
pub const STORED_STUB: u8 = 13;
pub const LOADWR_STUB: u8 = 14;
pub const LOADWL_STUB: u8 = 15;
pub const LOADDR_STUB: u8 = 16;
pub const LOADDL_STUB: u8 = 17;
pub const STOREWL_STUB: u8 = 18;
pub const STOREWR_STUB: u8 = 19;
pub const STOREDL_STUB: u8 = 20;
pub const STOREDR_STUB: u8 = 21;
pub const INVCODE_STUB: u8 = 22;

const CCREG: i32 = d.CCREG;
const HOST_CCREG: i64 = a.HOST_CCREG;
const FTEMP: i32 = a.FTEMP;
const MAX_STUBS = 4096 * 3;

pub const Stub = struct {
    kind: u8,
    addr: i64,
    retaddr: i64,
    i: usize,
    host: i64,
    regs: *const a.RegStat,
    adjust: i32,
    reglist: u32,
    pc: i64 = -1,
};

pub var list: [MAX_STUBS]Stub = undefined;
pub var count: usize = 0;
pub var cop1_usable: bool = false;
pub var is_delayslot: bool = false;

pub fn add(stub: Stub) void {
    list[count] = stub;
    count = count + 1;
}

pub fn find(regs: *const a.RegStat, register: i32) i64 {
    if (a.get_reg(&regs.regmap, register)) |hr| {
        return @intCast(hr);
    }
    return -1;
}

pub fn here() i64 {
    return x.out;
}

pub fn hot_address(pointer: *const anyopaque) i64 {
    return @intCast(@intFromPtr(pointer));
}

pub fn divided(value: i32) i64 {
    return @as(i64, state.count_per_op) * value;
}

pub fn pc_of(i: usize) i64 {
    const pc: u32 = a.start +% @as(u32, @intCast(i * 4));
    return @as(i32, @bitCast(pc));
}

pub fn cop1_check(i: usize, i_regs: *const a.RegStat) void {
    if (cop1_usable) {
        return;
    }
    const cs = find(i_regs, d.CSREG);
    x.emit_testimm(cs, 0x20000000);
    const jaddr = here();
    x.emit_jeq(0);
    add(.{ .kind = FP_STUB, .addr = jaddr, .retaddr = here(), .i = i, .host = cs, .regs = i_regs, .adjust = @intFromBool(is_delayslot), .reglist = 0 });
    cop1_usable = true;
}

fn raise_pending(i: usize, i_regs: *const a.RegStat, delayed: bool) void {
    x.emit_cmpmem_imm(hot_address(&state.hot.pending_exception), 0);
    const jaddr = here();
    x.emit_jeq(0);
    if (!delayed) {
        w.load_all_consts(&a.regs[i].regmap_entry, a.regs[i].was32, a.regs[i].wasdirty, a.regs[i].wasconst, i);
    }
    w.wb_dirtys(&i_regs.regmap_entry, i_regs.was32, i_regs.wasdirty);
    x.emit_jmp(state.links.do_interrupt);
    x.set_jump_target(jaddr, here());
}

fn store_rt_word(rt: i64) void {
    x.emit_writeword(rt, hot_address(&state.hot.wword));
}

fn store_rt_double(rt: i64, high: i64) void {
    x.emit_writeword(rt, hot_address(&state.hot.wdword));
    x.emit_writeword(high, hot_address(&state.hot.wdword) + 4);
}

fn read_handler(kind: u8, rt: i64, rth: i64) i64 {
    if (kind == LOADB_STUB or kind == LOADBU_STUB) {
        return state.links.read_byte;
    } else if (kind == LOADH_STUB or kind == LOADHU_STUB) {
        return state.links.read_hword;
    } else if (kind == LOADW_STUB or kind == LOADWU_STUB) {
        return state.links.read_word;
    } else if (kind == LOADD_STUB) {
        return state.links.read_dword;
    } else if (kind == LOADWL_STUB) {
        store_rt_word(rt);
        return state.links.lwl;
    } else if (kind == LOADWR_STUB) {
        store_rt_word(rt);
        return state.links.lwr;
    } else if (kind == LOADDL_STUB) {
        store_rt_double(rt, rth);
        return state.links.ldl;
    } else if (kind == LOADDR_STUB) {
        store_rt_double(rt, rth);
        return state.links.ldr;
    }
    return 0;
}

fn write_handler(kind: u8, rt: i64, high: i64) i64 {
    if (kind == STOREB_STUB) {
        store_rt_word(rt);
        return state.links.write_byte;
    } else if (kind == STOREH_STUB) {
        store_rt_word(rt);
        return state.links.write_hword;
    } else if (kind == STOREW_STUB) {
        store_rt_word(rt);
        return state.links.write_word;
    } else if (kind == STORED_STUB) {
        store_rt_double(rt, high);
        return state.links.write_dword;
    } else if (kind == STOREWL_STUB) {
        store_rt_word(rt);
        return state.links.swl;
    } else if (kind == STOREWR_STUB) {
        store_rt_word(rt);
        return state.links.swr;
    } else if (kind == STOREDL_STUB) {
        store_rt_double(rt, high);
        return state.links.sdl;
    } else if (kind == STOREDR_STUB) {
        store_rt_double(rt, high);
        return state.links.sdr;
    }
    return 0;
}

fn call_handler(handler: i64, i: usize, delayed: bool, adjust: i32, reglist: u32) void {
    e.save_regs(reglist);
    const pc: u32 = a.start +% @as(u32, @intCast((i + 1) * 4)) +% @intFromBool(delayed);
    x.emit_movimm(@as(i32, @bitCast(pc)), x.ARG1_REG);
    x.emit_movimm(divided(adjust + 1), x.ARG2_REG);
    x.emit_call(handler);
    e.restore_regs(reglist);
}

fn load_result(kind: u8, rt: i64, rth: i64) void {
    if (rt < 0) {
        return;
    }
    const result = hot_address(&state.hot.rdword);
    if (kind == LOADB_STUB) {
        x.emit_movsbl(result, rt);
    } else if (kind == LOADBU_STUB) {
        x.emit_movzbl(result, rt);
    } else if (kind == LOADH_STUB) {
        x.emit_movswl(result, rt);
    } else if (kind == LOADHU_STUB) {
        x.emit_movzwl(result, rt);
    } else if (kind == LOADW_STUB or kind == LOADWU_STUB or kind == LOADWL_STUB or kind == LOADWR_STUB) {
        x.emit_readword(result, rt);
        if (kind == LOADWU_STUB) {
            x.emit_zeroreg(rth);
        }
    } else if (kind == LOADD_STUB or kind == LOADDL_STUB or kind == LOADDR_STUB) {
        x.emit_readword(result, rt);
        if (rth >= 0) {
            x.emit_readword(result + 4, rth);
        }
    }
}

pub fn do_readstub(n: usize) void {
    const stub = list[n];
    x.set_jump_target(stub.addr, here());
    const i = stub.i;
    const i_regs = stub.regs;
    const float = d.itype[i] == d.C1LS;
    const target: i32 = if (float) FTEMP else d.rt1[i];
    const rth = find(i_regs, target | 64);
    const rt = find(i_regs, target);
    x.emit_writeword(stub.host, hot_address(&state.hot.address));
    const handler = read_handler(stub.kind, rt, rth);
    const cc = find(i_regs, CCREG);
    if (cc >= 0) {
        x.emit_storereg(CCREG, cc);
    }
    const delayed = i_regs != &a.regs[i];
    call_handler(handler, i, delayed, stub.adjust, stub.reglist);
    raise_pending(i, i_regs, delayed);
    load_result(stub.kind, rt, rth);
    x.emit_jmp(stub.retaddr);
}

fn store_address(addr_const: u32, addr: i64) void {
    if (addr_const != 0) {
        x.emit_writeword_imm(@as(i32, @bitCast(addr_const)), hot_address(&state.hot.address));
    } else {
        x.emit_writeword(addr, hot_address(&state.hot.address));
    }
}

fn kernel_mapped(addr_const: u32) bool {
    return @as(i32, @bitCast(addr_const)) >= @as(i32, @bitCast(@as(u32, 0xC0000000)));
}

pub fn inline_readstub(kind: u8, i: usize, addr_const: u32, addr: i64, i_regs: *const a.RegStat, target: i32, adjust: i32, reglist: u32) void {
    const rth = find(i_regs, target | 64);
    const rt = find(i_regs, target);
    store_address(addr_const, addr);
    const handler = read_handler(kind, rt, rth);
    const cc = find(i_regs, CCREG);
    if (cc >= 0) {
        x.emit_storereg(CCREG, cc);
    }
    const delayed = i_regs != &a.regs[i];
    call_handler(handler, i, delayed, adjust, reglist);
    if (kernel_mapped(addr_const)) {
        raise_pending(i, i_regs, delayed);
    }
    load_result(kind, rt, rth);
}

pub fn do_writestub(n: usize) void {
    const stub = list[n];
    x.set_jump_target(stub.addr, here());
    const i = stub.i;
    const i_regs = stub.regs;
    const float = d.itype[i] == d.C1LS;
    const source: i32 = if (float) FTEMP else d.rs2[i];
    const rth = find(i_regs, source | 64);
    const rt = find(i_regs, source);
    x.emit_writeword(stub.host, hot_address(&state.hot.address));
    const handler = write_handler(stub.kind, rt, if (source != 0) rth else rt);
    const cc = find(i_regs, CCREG);
    if (cc >= 0) {
        x.emit_storereg(CCREG, cc);
    }
    const delayed = i_regs != &a.regs[i];
    call_handler(handler, i, delayed, stub.adjust, stub.reglist);
    raise_pending(i, i_regs, delayed);
    if (cc >= 0) {
        x.emit_loadreg(CCREG, cc);
    }
    x.emit_jmp(stub.retaddr);
}

pub fn inline_writestub(kind: u8, i: usize, addr_const: u32, addr: i64, i_regs: *const a.RegStat, target: i32, adjust: i32, reglist: u32) void {
    const rth = find(i_regs, target | 64);
    const rt = find(i_regs, target);
    store_address(addr_const, addr);
    const handler = write_handler(kind, rt, if (target != 0) rth else rt);
    const cc = find(i_regs, CCREG);
    if (cc >= 0) {
        x.emit_storereg(CCREG, cc);
    }
    const delayed = i_regs != &a.regs[i];
    call_handler(handler, i, delayed, adjust, reglist);
    if (kernel_mapped(addr_const) or (addr_const >> 16) == 0xa430 or (addr_const >> 16) == 0x8430) {
        raise_pending(i, i_regs, delayed);
    }
    if (cc >= 0) {
        x.emit_loadreg(CCREG, cc);
    }
}

pub fn do_cop1stub(n: usize) void {
    const stub = list[n];
    x.set_jump_target(stub.addr, here());
    const i = stub.i;
    const i_regs = stub.regs;
    const ds = stub.adjust;
    if (ds == 0) {
        w.load_all_consts(&a.regs[i].regmap_entry, a.regs[i].was32, a.regs[i].wasdirty, a.regs[i].wasconst, i);
    }
    w.wb_dirtys(&i_regs.regmap_entry, i_regs.was32, i_regs.wasdirty);
    if (find(i_regs, CCREG) < 0) {
        x.emit_loadreg(CCREG, HOST_CCREG);
    }
    const pc: u32 = a.start +% @as(u32, @intCast(i * 4)) +% @as(u32, @intCast(ds));
    x.emit_movimm(@as(i32, @bitCast(pc)), 0);
    x.emit_addimm(HOST_CCREG, divided(a.ccadj[i]), HOST_CCREG);
    x.emit_jmp(state.links.fp_exception);
}

pub fn do_invstub(n: usize) void {
    const stub = list[n];
    if (stub.host == -1) {
        return;
    }
    x.set_jump_target(stub.addr, here());
    e.save_regs(stub.reglist);
    x.emit_call(state.links.invalidate[@intCast(stub.host)]);
    e.restore_regs(stub.reglist);
    x.emit_jmp(stub.retaddr);
}
