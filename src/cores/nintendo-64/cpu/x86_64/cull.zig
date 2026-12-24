const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG = a.HOST_CCREG;
const CCREG: i32 = d.CCREG;
const PTEMP: i32 = 41;

pub var needed_reg: [d.MAXBLOCK]u32 = @splat(0);

var nr: u32 = 0;

const bit = a.bit;
const test_bit = a.test_bit;
const is_jump = a.is_jump;

fn host(hr: usize) u32 {
    return @as(u32, 1) << @as(u5, @intCast(hr));
}

fn need(hr: usize) void {
    nr = nr | host(hr);
}

fn drop(hr: usize) void {
    nr = nr & ~host(hr);
}

fn in_block(address: u32) bool {
    return address >= a.start and address < a.start +% @as(u32, @intCast(d.slen)) *% 4;
}

fn unconditional(i: usize) bool {
    return d.itype[i] == d.RJUMP or d.itype[i] == d.UJUMP or (a.source[i] >> 16) == 0x1000;
}

fn stores(i: usize) bool {
    return d.itype[i] == d.STORE or d.itype[i] == d.STORELR or (d.opcode[i] & 0x3b) == 0x39;
}

fn need_sources(i: usize, at: usize, hr: usize) void {
    const pre: i32 = r.regmap_pre[at][hr];
    const entry: i32 = a.regs[at].regmap_entry[hr];
    if (d.us1[i] == (pre & 63) or d.us2[i] == (pre & 63)) {
        need(hr);
    }
    if (d.rs1[i] == pre or d.rs2[i] == pre) {
        need(hr);
    }
    if (d.us1[i] == (entry & 63) or d.us2[i] == (entry & 63)) {
        need(hr);
    }
    if (d.rs1[i] == entry or d.rs2[i] == entry) {
        need(hr);
    }
}

fn need_invalidation_pointer(i: usize, at: usize, hr: usize) void {
    if (!stores(i)) {
        return;
    }
    if (r.regmap_pre[at][hr] == a.INVCP) {
        need(hr);
    }
    if (a.regs[at].regmap_entry[hr] == a.INVCP) {
        need(hr);
    }
}

fn drop_overwritten(i: usize, at: usize, hr: usize) void {
    const held: i32 = @as(i32, a.regs[at].regmap[hr]) & 63;
    if (d.rt1[i] != 0 and d.rt1[i] == held) {
        drop(hr);
    }
    if (d.rt2[i] != 0 and d.rt2[i] == held) {
        drop(hr);
    }
}

fn need_after_test(i: usize) void {
    if (i + 2 >= d.slen) {
        return;
    }
    nr = nr | needed_reg[i + 2];
    for (0..HOST_REGS) |hr| {
        const pre: i32 = r.regmap_pre[i + 2][hr];
        if (pre >= 0 and a.get_reg(&a.regs[i + 2].regmap_entry, pre) == null) {
            drop(hr);
        }
    }
}

fn merge_delay_slot(i: usize, hr: usize) void {
    const slot = i + 1;
    if (d.likely[i] == 0) {
        drop_overwritten(slot, i, hr);
    }
    need_sources(slot, i, hr);
    const pre: i32 = @as(i32, r.regmap_pre[i][hr]) & 63;
    const entry: i32 = @as(i32, a.regs[i].regmap_entry[hr]) & 63;
    if (d.dep1[slot] != 0 and !test_bit(liveness.unneeded_reg_upper[i], d.dep1[slot])) {
        if (d.dep1[slot] == pre or d.dep2[slot] == pre) {
            need(hr);
        }
    }
    if (d.dep2[slot] != 0 and !test_bit(liveness.unneeded_reg_upper[i], d.dep2[slot])) {
        if (d.dep1[slot] == entry or d.dep2[slot] == entry) {
            need(hr);
        }
    }
    need_invalidation_pointer(slot, i, hr);
}

fn at_branch(i: usize) void {
    nr = 0;
    if (in_block(d.ba[i])) {
        const t: usize = (d.ba[i] -% a.start) >> 2;
        for (0..HOST_REGS) |hr| {
            const entry = a.regs[i].regmap_entry[hr];
            if (entry >= 0 and entry == a.regs[t].regmap_entry[hr]) {
                need(hr);
            }
        }
    }
    if (!unconditional(i)) {
        need_after_test(i);
    }
    for (0..HOST_REGS) |hr| {
        merge_delay_slot(i, hr);
    }
}

fn straight(i: usize) void {
    if (i + 1 >= d.slen) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        const next: i32 = r.regmap_pre[i + 1][hr];
        if (next >= 0 and a.get_reg(&a.regs[i + 1].regmap_entry, next) == null) {
            drop(hr);
        }
        const held: i32 = a.regs[i].regmap[hr];
        if (held != next or held != r.regmap_pre[i][hr] or held < 0) {
            drop(hr);
        }
    }
}

fn written_just_before(i: usize, held: i32) bool {
    var live = false;
    if (held > 0 and held < 64) {
        live = !test_bit(liveness.unneeded_reg[i], held);
    } else if (held > 64) {
        live = !test_bit(liveness.unneeded_reg_upper[i], held & 63);
    }
    return live and (d.rt1[i - 1] == (held & 63) or d.rt2[i - 1] == (held & 63));
}

fn need_operands(i: usize, hr: usize) void {
    drop_overwritten(i, i, hr);
    if ((@as(i32, a.regs[i].regmap[hr]) & 63) == a.FTEMP) {
        drop(hr);
    }
    need_sources(i, i, hr);
    const pre: i32 = r.regmap_pre[i][hr];
    const entry: i32 = a.regs[i].regmap_entry[hr];
    const deps = [2]u8{ d.dep1[i], d.dep2[i] };
    for (deps) |dependency| {
        if (dependency != 0 and !test_bit(liveness.unneeded_reg_upper[i], dependency)) {
            if (dependency == (pre & 63) or dependency == (entry & 63)) {
                need(hr);
            }
        }
    }
    need_invalidation_pointer(i, i, hr);
    if (i > 0 and d.bt[i] == 0 and test_bit(a.regs[i].wasdirty, @intCast(hr))) {
        if (written_just_before(i, pre) or written_just_before(i, entry)) {
            need(hr);
        }
    }
}

fn operand_of(i: usize, held: i32) bool {
    return held == d.rs1[i] or held == d.rs2[i] or held == d.rt1[i] or held == d.rt2[i];
}

fn map_register(i: usize, none: i32) i32 {
    if (a.using_tlb) {
        const kind = d.itype[i];
        if (kind == d.LOAD or kind == d.LOADLR or kind == d.STORE or kind == d.STORELR or kind == d.C1LS) {
            return a.TLREG;
        }
        return none;
    }
    if (stores(i)) {
        return a.INVCP;
    }
    return none;
}

fn temp_register(i: usize, none: i32) i32 {
    const kind = d.itype[i];
    if (kind == d.LOADLR or kind == d.STORELR or kind == d.C1LS) {
        return a.FTEMP;
    }
    return none;
}

const Slot = struct {
    d1: i32,
    d2: i32,
    map: i32,
    temp: i32,
};

fn kept_across(i: usize, held: i32, slot: *const Slot) bool {
    const full = held & 63;
    const upper = held ^ 64;
    if (operand_of(i, full)) {
        return true;
    }
    if (full == d.rt1[i + 1] or full == d.rt2[i + 1]) {
        return true;
    }
    if (upper == d.us1[i + 1] or upper == d.us2[i + 1] or upper == slot.d1 or upper == slot.d2) {
        return true;
    }
    if (held == d.rs1[i + 1] or held == d.rs2[i + 1] or full == slot.temp) {
        return true;
    }
    return held == PTEMP or held == a.RHASH or held == a.RHTBL or held == a.RTEMP or held == CCREG or held == slot.map;
}

fn forget_after_test(i: usize, hr: usize) void {
    r.regmap_pre[i + 2][hr] = -1;
    a.regs[i + 2].wasconst = a.regs[i + 2].wasconst & ~host(hr);
}

fn release_at_branch(i: usize, hr: usize) void {
    var slot: Slot = .{ .d1 = 0, .d2 = 0, .map = map_register(i + 1, 0), .temp = temp_register(i + 1, 0) };
    const upper = @as(i32, d.rt1[i + 1]) | 64;
    if (a.get_reg(&a.regs[i].regmap, upper) != null or a.get_reg(&r.branch_regs[i].regmap, upper) != null) {
        slot.d1 = d.dep1[i + 1];
        slot.d2 = d.dep2[i + 1];
    }
    if (kept_across(i, a.regs[i].regmap[hr], &slot)) {
        return;
    }
    a.regs[i].regmap[hr] = -1;
    a.regs[i].isconst = a.regs[i].isconst & ~host(hr);
    if (kept_across(i, r.branch_regs[i].regmap[hr], &slot)) {
        return;
    }
    r.branch_regs[i].regmap[hr] = -1;
    r.branch_regs[i].regmap_entry[hr] = -1;
    if (!unconditional(i) and d.likely[i] == 0 and i + 2 < d.slen) {
        forget_after_test(i, hr);
    }
}

fn kept_here(i: usize, held: i32, slot: *const Slot) bool {
    const full = held & 63;
    const upper = held ^ 64;
    if (full == d.rt1[i] or full == d.rt2[i]) {
        return true;
    }
    if (upper == d.us1[i] or upper == d.us2[i] or upper == slot.d1 or upper == slot.d2) {
        return true;
    }
    if (held == d.rs1[i] or held == d.rs2[i] or full == slot.temp or held == slot.map) {
        return true;
    }
    return d.itype[i] == d.SPAN and held == CCREG;
}

fn release_straight(i: usize, hr: usize) void {
    var slot: Slot = .{ .d1 = 0, .d2 = 0, .map = map_register(i, -1), .temp = temp_register(i, -1) };
    if (a.get_reg(&a.regs[i].regmap, @as(i32, d.rt1[i]) | 64) != null) {
        slot.d1 = d.dep1[i];
        slot.d2 = d.dep2[i];
    }
    if (kept_here(i, a.regs[i].regmap[hr], &slot)) {
        return;
    }
    if (i + 1 < d.slen and r.is_ds[i] == 0) {
        r.regmap_pre[i + 1][hr] = -1;
        if (a.regs[i + 1].regmap_entry[hr] == CCREG) {
            a.regs[i + 1].regmap_entry[hr] = -1;
        }
        a.regs[i + 1].wasconst = a.regs[i + 1].wasconst & ~host(hr);
    }
    a.regs[i].regmap[hr] = -1;
    a.regs[i].isconst = a.regs[i].isconst & ~host(hr);
}

fn release(i: usize, hr: usize) void {
    if (a.regs[i].regmap_entry[hr] != CCREG) {
        a.regs[i].regmap_entry[hr] = -1;
    }
    const held: i32 = @as(i32, a.regs[i].regmap[hr]) & 63;
    if (!operand_of(i, held) and held != PTEMP and held != CCREG) {
        if (!unconditional(i) and d.likely[i] != 0) {
            a.regs[i].regmap[hr] = -1;
            a.regs[i].isconst = a.regs[i].isconst & ~host(hr);
            if (i + 2 < d.slen) {
                forget_after_test(i, hr);
            }
        }
    }
    if (is_jump(d.itype[i])) {
        release_at_branch(i, hr);
    } else if (i > 0) {
        release_straight(i, hr);
    }
}

fn instruction(i: usize) void {
    if (is_jump(d.itype[i])) {
        at_branch(i);
    } else if (d.itype[i] == d.SYSCALL) {
        nr = 0;
    } else if (d.itype[i] == d.COP0 and (a.source[i] & 0x3f) == 0x18) {
        nr = 0;
    } else {
        straight(i);
    }
    for (0..HOST_REGS) |hr| {
        need_operands(i, hr);
    }
    if (i == 0 or d.bt[i] != 0 or d.itype[i] == d.CJUMP or d.itype[i] == d.FJUMP or d.itype[i] == d.SPAN) {
        if (r.regmap_pre[i][HOST_CCREG] == CCREG) {
            need(HOST_CCREG);
        }
        if (a.regs[i].regmap_entry[HOST_CCREG] == CCREG) {
            need(HOST_CCREG);
        }
    }
    needed_reg[i] = nr;
    for (0..HOST_REGS) |hr| {
        if ((nr & host(hr)) == 0) {
            release(i, hr);
        }
    }
}

pub fn cull() void {
    nr = 0;
    for (0..d.slen) |step| {
        instruction(d.slen - 1 - step);
    }
}
