const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");

const HOST_REGS = a.HOST_REGS;
const EXCLUDED = a.EXCLUDED;
const CCREG: i32 = d.CCREG;
const CSREG: i32 = d.CSREG;

pub var will_dirty: [d.MAXBLOCK]u32 = @splat(0);
pub var wont_dirty: [d.MAXBLOCK]u32 = @splat(0);

const Pair = struct {
    will: u32,
    wont: u32,
};

const is_jump = a.is_jump;

fn host(hr: usize) u32 {
    return @as(u32, 1) << @as(u5, @intCast(hr));
}

fn unconditional(i: usize) bool {
    return d.itype[i] == d.RJUMP or d.itype[i] == d.UJUMP or (a.source[i] >> 16) == 0x1000;
}

fn written(i: usize, held: i32) bool {
    return (held & 63) == d.rt1[i] or (held & 63) == d.rt2[i];
}

fn written_by_pair(i: usize, held: i32) bool {
    return written(i, held) or written(i + 1, held);
}

fn settle(mask: u32, hr: usize, held: i32, zero_counts: bool) u32 {
    var out = mask;
    if ((held & 63) > 33) {
        out = out & ~host(hr);
    }
    if (held == 0 or (zero_counts and held < 0)) {
        out = out & ~host(hr);
    }
    if (held == CCREG) {
        out = out | host(hr);
    }
    return out;
}

fn slot_will_taken(i: usize, hr: usize, mask: u32) u32 {
    const branch: i32 = r.branch_regs[i].regmap[hr];
    const held: i32 = a.regs[i].regmap[hr];
    var out = mask;
    if (written_by_pair(i, branch)) {
        out = out | host(hr);
    }
    out = settle(out, hr, branch, true);
    if (written_by_pair(i, held)) {
        out = out | host(hr);
    }
    return settle(out, hr, held, true);
}

fn slot_will_conditional(i: usize, hr: usize, mask: u32) u32 {
    const branch: i32 = r.branch_regs[i].regmap[hr];
    const held: i32 = a.regs[i].regmap[hr];
    var out = mask;
    if (written_by_pair(i, branch)) {
        out = out | host(hr);
    }
    out = settle(out, hr, branch, false);
    if (written(i + 1, held)) {
        out = out | host(hr);
    }
    return settle(out, hr, held, true);
}

fn slot_wont(i: usize, hr: usize, mask: u32) u32 {
    const branch: i32 = r.branch_regs[i].regmap[hr];
    const held: i32 = a.regs[i].regmap[hr];
    var out = mask;
    if (written_by_pair(i, held) or held == CCREG) {
        out = out | host(hr);
    }
    if (written_by_pair(i, branch) or branch == CCREG) {
        out = out | host(hr);
    }
    return out;
}

fn merge_taken(i: usize, mask: u32) u32 {
    var out = mask;
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED) {
            out = slot_will_taken(i, hr, out);
        }
    }
    return out;
}

fn merge_conditional(i: usize, mask: u32) u32 {
    var out = mask;
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and d.likely[i] == 0) {
            out = slot_will_conditional(i, hr, out);
        }
    }
    return out;
}

fn merge_wont(i: usize, mask: u32) u32 {
    var out = mask;
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED) {
            out = slot_wont(i, hr, out);
        }
    }
    return out;
}

fn write_branch(i: usize, state: *const Pair) void {
    r.branch_regs[i].dirty = r.branch_regs[i].dirty & state.wont;
    r.branch_regs[i].dirty = r.branch_regs[i].dirty | state.will;
}

fn unneeded_at(i: usize, held: i32) u32 {
    return @as(u32, @truncate((liveness.unneeded_reg[i] >> @as(u6, @intCast(held & 63))) & 1));
}

fn general(held: i32) bool {
    return (held & 63) > 0 and (held & 63) < CSREG;
}

fn leaving(i: usize, state: *Pair, next: *const Pair, wr: bool) void {
    if (unconditional(i)) {
        state.will = merge_taken(i, 0);
        state.wont = 0;
    } else {
        state.will = merge_conditional(i, 0);
        state.wont = next.wont;
    }
    state.wont = merge_wont(i, state.wont);
    if (wr) {
        write_branch(i, state);
    }
}

fn remapped(i: usize, temp: *Pair) void {
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED or a.regs[i].regmap[hr] == r.regmap_pre[i][hr]) {
            continue;
        }
        temp.will = temp.will & ~host(hr);
        temp.wont = temp.wont & ~host(hr);
        const pre: i32 = r.regmap_pre[i][hr];
        if (general(pre)) {
            temp.will = temp.will | (unneeded_at(i, pre) << @as(u5, @intCast(hr)));
            temp.wont = temp.wont | (unneeded_at(i, pre) << @as(u5, @intCast(hr)));
        } else {
            temp.will = temp.will | host(hr);
            temp.wont = temp.wont | host(hr);
        }
    }
}

fn backward(i: usize, iend: usize, next: *const Pair, wr: bool) void {
    var temp: Pair = .{ .will = 0, .wont = 0 };
    if (unconditional(i)) {
        temp.will = merge_taken(i, 0);
    } else {
        temp = next.*;
        temp.will = merge_conditional(i, temp.will);
    }
    temp.wont = merge_wont(i, temp.wont);
    if (i < iend) {
        remapped(i, &temp);
    }
    const t: usize = (d.ba[i] -% a.start) >> 2;
    if (wr) {
        will_dirty[i] = temp.will;
        wont_dirty[i] = temp.wont;
        if (i > t) {
            clean_registers(t, i - 1, false);
        }
    } else {
        will_dirty[t] = 0;
        wont_dirty[t] = 0xFFFFFFFF;
    }
}

fn target_dead(t: usize, hr: usize, held: i32) u32 {
    return unneeded_at(t, held) << @as(u5, @intCast(hr));
}

fn inside_unconditional(i: usize, t: usize, state: *Pair) void {
    state.will = 0;
    state.wont = 0;
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const branch = r.branch_regs[i].regmap[hr];
        if (branch == a.regs[t].regmap_entry[hr]) {
            state.will = state.will | (will_dirty[t] & host(hr));
            state.wont = state.wont | (wont_dirty[t] & host(hr));
        }
        if (branch >= 0) {
            state.will = state.will | target_dead(t, hr, branch);
            state.wont = state.wont | target_dead(t, hr, branch);
        }
    }
    state.will = merge_taken(i, state.will);
}

fn inside_conditional(i: usize, t: usize, state: *Pair, next: *const Pair) void {
    state.* = next.*;
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const branch = r.branch_regs[i].regmap[hr];
        if (branch == a.regs[t].regmap_entry[hr]) {
            state.will = state.will & (will_dirty[t] & host(hr));
            state.wont = state.wont | (wont_dirty[t] & host(hr));
        } else if (branch >= 0) {
            state.will = state.will & target_dead(t, hr, branch);
            state.wont = state.wont | target_dead(t, hr, branch);
        }
    }
    state.will = merge_conditional(i, state.will);
}

fn inside(i: usize, state: *Pair, next: *const Pair, wr: bool) void {
    const t: usize = (d.ba[i] -% a.start) >> 2;
    if (unconditional(i)) {
        inside_unconditional(i, t, state);
    } else {
        inside_conditional(i, t, state, next);
    }
    state.wont = merge_wont(i, state.wont);
    if (wr) {
        write_branch(i, state);
    }
}

fn branch_case(i: usize, iend: usize, state: *Pair, next: *const Pair, wr: bool) void {
    const address = d.ba[i];
    if (address < a.start or address >= a.start +% @as(u32, @intCast(d.slen)) *% 4) {
        leaving(i, state, next, wr);
        return;
    }
    if (address <= a.start +% @as(u32, @intCast(i)) *% 4) {
        backward(i, iend, next, wr);
    }
    inside(i, state, next, wr);
}

fn own_results(i: usize, istart: usize, state: *Pair) void {
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const held: i32 = a.regs[i].regmap[hr];
        if (written(i, held)) {
            state.will = state.will | host(hr);
        }
        state.will = settle(state.will, hr, held, true);
        if (written(i, held) or held == CCREG) {
            state.wont = state.wont | host(hr);
        }
        if (i > istart and !is_jump(d.itype[i])) {
            if (written(i - 1, held)) {
                state.wont = state.wont | host(hr);
            }
        }
    }
}

fn mask_next(n: usize, i: usize, wont: u32) void {
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and a.regs[i].regmap[hr] == r.regmap_pre[n][hr]) {
            a.regs[n].wasdirty = a.regs[n].wasdirty & (wont | ~host(hr));
        }
    }
}

fn record(i: usize, iend: usize, state: *const Pair) void {
    a.regs[i].dirty = a.regs[i].dirty | state.will;
    a.regs[i].dirty = a.regs[i].dirty & state.wont;
    if (is_jump(d.itype[i])) {
        if (i + 1 < iend and !unconditional(i)) {
            mask_next(i + 2, i, state.wont);
        }
    } else if (i < iend) {
        mask_next(i + 1, i, state.wont);
    }
}

fn settle_entry(i: usize, hr: usize, state: *const Pair) void {
    a.regs[i].wasdirty = a.regs[i].wasdirty & (state.wont | ~host(hr));
    a.regs[i].wasdirty = a.regs[i].wasdirty | (state.will & host(hr));
}

fn mappings(i: usize, state: *Pair, wr: bool) void {
    const temp = state.*;
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const pre: i32 = r.regmap_pre[i][hr];
        if (a.regs[i].regmap[hr] == pre) {
            if (wr) {
                settle_entry(i, hr, state);
            }
            continue;
        }
        var moved: ?usize = null;
        if (pre >= 0) {
            moved = a.get_reg(&a.regs[i].regmap, pre);
        }
        state.will = state.will & ~host(hr);
        state.wont = state.wont & ~host(hr);
        if (moved) |nr| {
            const shift: u5 = @intCast(nr);
            state.will = state.will | (((temp.will >> shift) & 1) << @as(u5, @intCast(hr)));
            state.wont = state.wont | (((temp.wont >> shift) & 1) << @as(u5, @intCast(hr)));
            if (wr) {
                settle_entry(i, hr, state);
            }
        } else if (general(pre)) {
            state.will = state.will | (unneeded_at(i, pre) << @as(u5, @intCast(hr)));
            state.wont = state.wont | (unneeded_at(i, pre) << @as(u5, @intCast(hr)));
        } else {
            state.wont = state.wont | host(hr);
        }
    }
}

pub fn clean_registers(istart: usize, iend: usize, wr: bool) void {
    var state: Pair = .{ .will = 0, .wont = 0 };
    if (iend + 1 != d.slen) {
        state = .{ .will = will_dirty[iend + 1], .wont = wont_dirty[iend + 1] };
    }
    var next = state;
    for (0..iend + 1 - istart) |step| {
        const i = iend - step;
        if (is_jump(d.itype[i])) {
            branch_case(i, iend, &state, &next, wr);
        } else if (d.itype[i] == d.SYSCALL or (d.itype[i] == d.COP0 and (a.source[i] & 0x3f) == 0x18)) {
            state = .{ .will = 0, .wont = 0 };
        }
        next = state;
        own_results(i, istart, &state);
        will_dirty[i] = state.will;
        wont_dirty[i] = state.wont;
        if (wr) {
            record(i, iend, &state);
        }
        mappings(i, &state, wr);
    }
}
