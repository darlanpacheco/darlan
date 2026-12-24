const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG = a.HOST_CCREG;
const EXCLUDED = a.EXCLUDED;
const CCREG: i32 = d.CCREG;
const MMREG: i32 = 38;
const ROREG: i32 = 39;
const AGEN1: i32 = 46;

const bit = a.bit;
const test_bit = a.test_bit;
const is_jump = a.is_jump;

const Map = [HOST_REGS]i8;

var f_regmap: Map = @splat(-1);

fn host(hr: usize) u32 {
    return @as(u32, 1) << @as(u5, @intCast(hr));
}

fn wide_bit(hr: usize) u64 {
    return @as(u64, 1) << @as(u6, @intCast(hr));
}

fn count_free(regmap: *const Map) i32 {
    var count: i32 = 0;
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and regmap[hr] < 0) {
            count = count + 1;
        }
    }
    return count;
}

fn crowded(regmap: *const Map, i: usize) bool {
    return count_free(regmap) <= d.minimum_free_regs[i];
}

fn crowded_slot(j: usize) bool {
    if (d.ooo[j] != 0) {
        return crowded(&a.regs[j].regmap, j + 1);
    }
    return crowded(&r.branch_regs[j].regmap, j + 1);
}

fn unconditional(i: usize) bool {
    return d.itype[i] == d.UJUMP or d.itype[i] == d.RJUMP or (a.source[i] >> 16) == 0x1000;
}

fn call_before(i: usize) bool {
    return (d.itype[i] == d.UJUMP or d.itype[i] == d.RJUMP) and d.rt1[i] == 31;
}

fn clean_constant(state: *a.RegStat, hr: usize) void {
    state.wasconst = state.wasconst & ~host(hr);
    state.isconst = state.isconst & ~host(hr);
}

fn follow(map: *const Map, hr: usize) void {
    const held = map[hr];
    for (0..HOST_REGS) |n| {
        if (f_regmap[n] == held) {
            f_regmap[n] = -1;
        }
    }
    f_regmap[hr] = held;
}

fn track(state: *const a.RegStat, hr: usize) void {
    const held = state.regmap[hr];
    if (held > 64) {
        if (!test_bit(state.dirty, @intCast(hr))) {
            f_regmap[hr] = held;
        } else {
            f_regmap[hr] = -1;
        }
    } else if (held >= 0 and f_regmap[hr] != held) {
        follow(&state.regmap, hr);
    }
}

fn extend_before_branch(i: usize, hr: usize, wanted: i8) bool {
    const full: i32 = @as(i32, wanted) & 63;
    var k = i;
    for (0..d.MAXBLOCK) |_| {
        if (!(k > 1 and a.regs[k - 1].regmap[hr] == -1)) {
            break;
        }
        if (crowded(&a.regs[k - 1].regmap, k - 1)) {
            break;
        }
        if (a.get_reg(&a.regs[k - 1].regmap, wanted) != null) {
            break;
        }
        if (is_jump(d.itype[k - 2])) {
            break;
        }
        if (k > 2 and call_before(k - 3)) {
            break;
        }
        if (wanted > 63) {
            if (a.get_reg(&a.regs[k - 1].regmap, full) == null) {
                break;
            }
            if (test_bit(a.regs[k - 1].is32, full)) {
                break;
            }
        }
        k = k - 1;
    }
    if (i + 1 < d.slen and test_bit(a.regs[k].is32, full) != test_bit(a.regs[i + 2].was32, full)) {
        return false;
    }
    if (k == 0 or a.regs[k - 1].regmap[hr] != wanted or r.regmap_pre[k][hr] != wanted) {
        return false;
    }
    for (k..i) |n| {
        a.regs[n].regmap_entry[hr] = wanted;
        a.regs[n].regmap[hr] = wanted;
        r.regmap_pre[n + 1][hr] = wanted;
        a.regs[n].wasdirty = a.regs[n].wasdirty & ~wide_bit(hr);
        a.regs[n].dirty = a.regs[n].dirty & ~wide_bit(hr);
        a.regs[n].wasdirty = a.regs[n].wasdirty | (wide_bit(hr) & a.regs[n - 1].dirty);
        a.regs[n].dirty = a.regs[n].dirty | (wide_bit(hr) & a.regs[n].wasdirty);
        clean_constant(&a.regs[n], hr);
    }
    return true;
}

fn fill_branch(i: usize, hr: usize, wanted: i8) void {
    if (a.regs[i - 1].regmap[hr] != wanted or r.regmap_pre[i][hr] != wanted) {
        return;
    }
    const mask = wide_bit(hr);
    a.regs[i].regmap_entry[hr] = wanted;
    a.regs[i].regmap[hr] = wanted;
    a.regs[i].wasdirty = a.regs[i].wasdirty & ~mask;
    a.regs[i].dirty = a.regs[i].dirty & ~mask;
    a.regs[i].wasdirty = a.regs[i].wasdirty | (mask & a.regs[i - 1].dirty);
    a.regs[i].dirty = a.regs[i].dirty | (mask & a.regs[i - 1].dirty);
    clean_constant(&a.regs[i], hr);
    const branch = &r.branch_regs[i];
    branch.regmap_entry[hr] = wanted;
    branch.wasdirty = branch.wasdirty & ~mask;
    branch.wasdirty = branch.wasdirty | (mask & a.regs[i].dirty);
    branch.regmap[hr] = wanted;
    branch.dirty = branch.dirty & ~mask;
    branch.dirty = branch.dirty | (mask & a.regs[i].dirty);
    clean_constant(branch, hr);
    if (!unconditional(i)) {
        r.regmap_pre[i + 2][hr] = wanted;
        a.regs[i + 2].wasdirty = a.regs[i + 2].wasdirty & ~mask;
        a.regs[i + 2].wasdirty = a.regs[i + 2].wasdirty | (mask & a.regs[i].dirty);
    }
}

fn hoist_over(t: usize, j: usize, hr: usize, wanted: i8) void {
    const mask = wide_bit(hr);
    for (t..j) |k| {
        a.regs[k].regmap_entry[hr] = wanted;
        a.regs[k].regmap[hr] = wanted;
        a.regs[k].dirty = a.regs[k].dirty & ~mask;
        clean_constant(&a.regs[k], hr);
        if (!is_jump(d.itype[k])) {
            r.regmap_pre[k + 1][hr] = wanted;
            a.regs[k + 1].wasdirty = a.regs[k + 1].wasdirty & ~mask;
            continue;
        }
        const branch = &r.branch_regs[k];
        branch.regmap_entry[hr] = wanted;
        branch.regmap[hr] = wanted;
        branch.dirty = branch.dirty & ~mask;
        clean_constant(branch, hr);
        if (!unconditional(k)) {
            r.regmap_pre[k + 2][hr] = wanted;
            a.regs[k + 2].wasdirty = a.regs[k + 2].wasdirty & ~mask;
        }
    }
}

fn hit(i: usize, t: usize, j: usize, hr: usize, wanted: i8) void {
    const full: i32 = @as(i32, wanted) & 63;
    if (a.regs[i].regmap[hr] == -1 and r.branch_regs[i].regmap[hr] == -1) {
        if (a.get_reg(&a.regs[i].regmap, wanted) != null or a.get_reg(&r.branch_regs[i].regmap, wanted) != null) {
            return;
        }
        if (a.get_reg(&a.regs[i + 2].regmap, wanted) != null) {
            return;
        }
        if (wanted > 63) {
            if (a.get_reg(&a.regs[i].regmap, full) == null or a.get_reg(&r.branch_regs[i].regmap, full) == null) {
                return;
            }
        }
        if (!extend_before_branch(i, hr, wanted)) {
            return;
        }
        fill_branch(i, hr, wanted);
    }
    hoist_over(t, j, hr, wanted);
    if (a.regs[j].regmap[hr] == wanted) {
        a.regs[j].regmap_entry[hr] = wanted;
    }
}

fn blocked(j: usize, hr: usize, wanted: i8) bool {
    const full: i32 = @as(i32, wanted) & 63;
    if (a.regs[j].regmap[hr] >= 0) {
        return true;
    }
    if (a.get_reg(&a.regs[j].regmap, wanted) != null) {
        return true;
    }
    if (test_bit(a.regs[j + 1].is32, full) != test_bit(a.regs[j].is32, full)) {
        return true;
    }
    if (unconditional(j)) {
        return true;
    }
    if (d.itype[j] == d.CJUMP or d.itype[j] == d.SJUMP or d.itype[j] == d.FJUMP) {
        if (r.branch_regs[j].regmap[hr] >= 0) {
            return true;
        }
        if (crowded_slot(j)) {
            return true;
        }
        if (a.get_reg(&r.branch_regs[j].regmap, wanted) != null) {
            return true;
        }
    }
    if (crowded(&a.regs[j].regmap, j)) {
        return true;
    }
    if (wanted >= 64) {
        if (test_bit(a.regs[j].is32, full) or a.get_reg(&a.regs[j].regmap, full) == null) {
            return true;
        }
    }
    return false;
}

fn hoist(i: usize, t: usize, hr: usize) void {
    const wanted = f_regmap[hr];
    if (wanted <= 0) {
        return;
    }
    const unallocated = a.regs[t].regmap_entry[hr] < 0 and a.get_reg(&r.regmap_pre[t], wanted) == null;
    if (a.regs[t].regmap[hr] != wanted and !unallocated) {
        return;
    }
    const full: i32 = @as(i32, wanted) & 63;
    for (t..i + 1) |j| {
        if (wanted < 34 and test_bit(liveness.unneeded_reg[j], wanted)) {
            break;
        }
        if (wanted > 63) {
            if (test_bit(liveness.unneeded_reg_upper[j], full)) {
                break;
            }
            if (a.get_reg(&a.regs[j].regmap, full) == null or a.get_reg(&a.regs[j].regmap_entry, full) == null) {
                break;
            }
            if (test_bit(a.regs[j].is32, full)) {
                break;
            }
        }
        if (a.regs[j].regmap[hr] == wanted and full < a.TEMPREG) {
            hit(i, t, j, hr, wanted);
            break;
        }
        if (j == i) {
            break;
        }
        if (blocked(j, hr, wanted)) {
            break;
        }
    }
}

fn hoistable(kind: u8) bool {
    return switch (kind) {
        d.NOP, d.MOV, d.ALU, d.SHIFTIMM, d.IMM16, d.LOAD, d.STORE, d.STORELR, d.C1LS, d.SHIFT, d.COP1, d.FLOAT, d.FCOMP, d.FCONV => true,
        else => false,
    };
}

fn loop_branch(i: usize) void {
    if (d.ba[i] < a.start or d.ba[i] >= a.start +% @as(u32, @intCast(i)) *% 4) {
        return;
    }
    if (!hoistable(d.itype[i + 1])) {
        return;
    }
    const t: usize = (d.ba[i] -% a.start) >> 2;
    if (t == 0 or is_jump(d.itype[t - 1])) {
        return;
    }
    if (t >= 2 and call_before(t - 2)) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        track(&a.regs[i], hr);
        track(&r.branch_regs[i], hr);
        if (crowded_slot(i)) {
            f_regmap[hr] = r.branch_regs[i].regmap[hr];
        }
        hoist(i, t, hr);
    }
}

fn claim_cycle_count(n: usize) void {
    a.regs[n].regmap_entry[HOST_CCREG] = @intCast(CCREG);
    a.regs[n].regmap[HOST_CCREG] = @intCast(CCREG);
    r.regmap_pre[n + 1][HOST_CCREG] = @intCast(CCREG);
    a.regs[n + 1].wasdirty = a.regs[n + 1].wasdirty | wide_bit(HOST_CCREG);
    a.regs[n].dirty = a.regs[n].dirty | wide_bit(HOST_CCREG);
    clean_constant(&a.regs[n], HOST_CCREG);
}

fn restore_cycle_count(i: usize) void {
    var j = i;
    for (i..d.slen - 1) |_| {
        if (a.regs[j].regmap[HOST_CCREG] != -1) {
            break;
        }
        if (crowded(&a.regs[j].regmap, j)) {
            break;
        }
        j = j + 1;
    }
    if (a.regs[j].regmap[HOST_CCREG] == CCREG) {
        for (i..j) |k| {
            claim_cycle_count(k);
        }
        a.regs[j].regmap_entry[HOST_CCREG] = @intCast(CCREG);
    }
    if (!(j > i and f_regmap[HOST_CCREG] == CCREG)) {
        return;
    }
    var k = i;
    for (0..d.MAXBLOCK) |_| {
        if (k == 0 or a.regs[k - 1].regmap[HOST_CCREG] != -1) {
            break;
        }
        if (crowded(&a.regs[k - 1].regmap, k - 1)) {
            break;
        }
        k = k - 1;
    }
    if (k > 0 and a.regs[k - 1].regmap[HOST_CCREG] == CCREG) {
        for (k..i + 1) |n| {
            claim_cycle_count(n);
        }
    }
}

fn straight_line(i: usize) void {
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const held = a.regs[i].regmap[hr];
        if (held > 64) {
            if (!test_bit(a.regs[i].dirty, @intCast(hr))) {
                f_regmap[hr] = held;
            }
        } else if (held >= 0 and f_regmap[hr] != held) {
            follow(&a.regs[i].regmap, hr);
        }
    }
    if (d.bt[i] != 0) {
        restore_cycle_count(i);
    }
    if (!hoistable(d.itype[i])) {
        f_regmap = a.regs[i].regmap;
    }
}

fn loop_allocation() void {
    a.clear_all_regs(&f_regmap);
    for (0..d.slen - 1) |i| {
        const kind = d.itype[i];
        if (kind == d.UJUMP or kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP) {
            loop_branch(i);
        } else {
            straight_line(i);
        }
    }
}

const Pointer = struct {
    earliest_available: [HOST_REGS]i32,
    loop_start: [HOST_REGS]i32,
    score: [HOST_REGS]i32,
    end: [HOST_REGS]i32,
};

var pointer: Pointer = undefined;

fn reset_one(hr: usize, available: i32) void {
    pointer.score[hr] = 0;
    pointer.earliest_available[hr] = available;
    pointer.loop_start[hr] = d.MAXBLOCK;
}

fn reset_all(available: i32) void {
    for (0..HOST_REGS) |hr| {
        reset_one(hr, available);
    }
}

fn is_memory(kind: u8) bool {
    return kind == d.LOAD or kind == d.LOADLR or kind == d.STORE or kind == d.STORELR or kind == d.C1LS;
}

fn score_point(hr: usize, j: usize) void {
    pointer.score[hr] = pointer.score[hr] + 1;
    pointer.end[hr] = @intCast(j);
}

fn loop_entry_allowed(t: usize) bool {
    return t == 1 or (t > 1 and d.itype[t - 2] != d.UJUMP and d.itype[t - 2] != d.RJUMP) or (t > 1 and d.rt1[t - 2] != 31);
}

fn score_branch(j: usize, hr: usize, reg: i32) void {
    const t: i32 = @intCast((d.ba[j] -% a.start) >> 2);
    const at: i32 = @intCast(j);
    if (t < at and t >= pointer.earliest_available[hr]) {
        if (loop_entry_allowed(@intCast(t))) {
            if (t < pointer.loop_start[hr]) {
                pointer.loop_start[hr] = t;
            }
            score_point(hr, j);
        }
    } else if (t < at) {
        if (a.regs[@intCast(t)].regmap[hr] == reg) {
            score_point(hr, j);
        }
    }
    if (is_memory(d.itype[j + 1])) {
        score_point(hr, j);
    }
}

fn scan(i: usize, hr: usize, reg: i32) void {
    pointer.end[hr] = @as(i32, @intCast(i)) - 1;
    for (i..d.slen - 1) |j| {
        if (a.regs[j].regmap[hr] >= 0) {
            break;
        }
        if (is_jump(d.itype[j])) {
            if (r.branch_regs[j].regmap[hr] >= 0 or crowded_slot(j)) {
                break;
            }
        } else if (crowded(&a.regs[j].regmap, j)) {
            break;
        }
        if (is_jump(d.itype[j])) {
            score_branch(j, hr, reg);
        }
        if (unconditional(j)) {
            break;
        } else if (is_memory(d.itype[j])) {
            score_point(hr, j);
        }
    }
}

fn claim_pointer(j: usize, hr: usize, reg: i8, first: i32) void {
    const mask = wide_bit(hr);
    if (@as(i32, @intCast(j)) > first) {
        a.regs[j].regmap_entry[hr] = reg;
    }
    a.regs[j].regmap[hr] = reg;
    a.regs[j].dirty = a.regs[j].dirty & ~mask;
    clean_constant(&a.regs[j], hr);
    if (!is_jump(d.itype[j])) {
        if (j < 1 or !is_jump(d.itype[j - 1])) {
            r.regmap_pre[j + 1][hr] = reg;
            a.regs[j + 1].wasdirty = a.regs[j + 1].wasdirty & ~mask;
        }
        return;
    }
    const branch = &r.branch_regs[j];
    branch.regmap[hr] = reg;
    branch.wasdirty = branch.wasdirty & ~mask;
    branch.dirty = branch.dirty & ~mask;
    clean_constant(branch, hr);
    if (!unconditional(j)) {
        r.regmap_pre[j + 2][hr] = reg;
        a.regs[j + 2].wasdirty = a.regs[j + 2].wasdirty & ~mask;
    }
    const t: i32 = @intCast((d.ba[j] -% a.start) >> 2);
    if (t == first and loop_entry_allowed(@intCast(t))) {
        a.regs[@intCast(t)].regmap_entry[hr] = reg;
    }
}

fn pointer_match(i: usize, reg: i32) ?usize {
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED) {
            scan(i, hr, reg);
        }
    }
    var best: usize = 0;
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and pointer.score[hr] > pointer.score[best]) {
            best = hr;
        }
    }
    if (pointer.score[best] <= 1) {
        return null;
    }
    const at: i32 = @intCast(i);
    if (at < pointer.loop_start[best]) {
        pointer.loop_start[best] = at;
    }
    const first = pointer.loop_start[best];
    var j: usize = @intCast(first);
    for (0..d.MAXBLOCK) |_| {
        if (!(j < d.slen and @as(i32, @intCast(j)) <= pointer.end[best])) {
            break;
        }
        claim_pointer(j, best, @intCast(reg), first);
        j = j + 1;
    }
    var next = j - 1;
    if (is_jump(d.itype[j - 1])) {
        next = next + 1;
    }
    reset_all(@intCast(next + next));
    return next;
}

fn memory_pointer() void {
    const reg: i32 = if (a.using_tlb) MMREG else ROREG;
    pointer.end = @splat(0);
    reset_all(0);
    var i: usize = 0;
    for (0..d.MAXBLOCK) |_| {
        if (i + 1 >= d.slen) {
            break;
        }
        const after: i32 = @intCast(i + 1);
        if (crowded(&a.regs[i].regmap, i)) {
            reset_all(after);
        }
        if (is_jump(d.itype[i]) and crowded_slot(i)) {
            reset_all(after);
        }
        for (0..HOST_REGS) |hr| {
            if (a.regs[i].regmap[hr] >= 0) {
                reset_one(hr, after);
            }
            if (is_jump(d.itype[i]) and r.branch_regs[i].regmap[hr] >= 0) {
                reset_one(hr, after + 1);
            }
        }
        if (unconditional(i)) {
            reset_all(after + 1);
            i = i + 1;
        } else if (is_memory(d.itype[i])) {
            if (pointer_match(i, reg)) |next| {
                i = next;
            }
        }
        i = i + 1;
    }
}

fn preload(i: usize, hr: usize, value: i8) void {
    a.regs[i].regmap[hr] = value;
    r.regmap_pre[i + 1][hr] = value;
    a.regs[i + 1].regmap_entry[hr] = value;
    a.regs[i].isconst = a.regs[i].isconst & ~host(hr);
    a.regs[i].isconst = a.regs[i].isconst | (a.regs[i + 1].isconst & host(hr));
    r.constmap[i][hr] = r.constmap[i + 1][hr];
    a.regs[i + 1].wasdirty = a.regs[i + 1].wasdirty & ~wide_bit(hr);
    a.regs[i].dirty = a.regs[i].dirty & ~wide_bit(hr);
}

var free_regs: i32 = 0;

fn vacant(i: usize, hr: usize) bool {
    return a.regs[i].regmap[hr] < 0 and a.regs[i + 1].regmap_entry[hr] < 0 and free_regs > 0;
}

fn preload_operand(i: usize, operand: u8) void {
    if (operand == 0) {
        return;
    }
    if (a.get_reg(&a.regs[i + 1].regmap, operand)) |hr| {
        if (vacant(i, hr)) {
            preload(i, hr, a.regs[i + 1].regmap[hr]);
            free_regs = free_regs - 1;
        }
    }
}

fn preload_into_target(i: usize) void {
    const source = d.rs1[i + 1];
    if (d.lt1[i + 1] == 0 or a.get_reg(&a.regs[i + 1].regmap, source) != null) {
        return;
    }
    if (a.get_reg(&a.regs[i + 1].regmap, d.rt1[i + 1])) |hr| {
        if (vacant(i, hr)) {
            preload(i, hr, @intCast(source));
            free_regs = free_regs - 1;
        }
    }
}

fn free_in_both(i: usize) ?usize {
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and a.regs[i].regmap[hr] == -1 and a.regs[i + 1].regmap[hr] == -1) {
            return hr;
        }
    }
    return null;
}

fn generator(i: usize) i8 {
    return @intCast(AGEN1 + @as(i32, @intCast((i + 1) & 1)));
}

fn preload_address(i: usize) void {
    const base = d.rs1[i + 1];
    if (a.get_reg(&a.regs[i + 1].regmap, base) != null) {
        return;
    }
    var found = free_in_both(i);
    if (found) |hr| {
        a.regs[i + 1].regmap[hr] = generator(i);
        a.regs[i + 1].isconst = a.regs[i + 1].isconst & ~host(hr);
    } else {
        found = a.get_reg(&a.regs[i + 1].regmap, -1);
    }
    if (found) |hr| {
        if (vacant(i, hr)) {
            preload(i, hr, @intCast(base));
            free_regs = free_regs - 1;
        }
    }
}

fn move_temporary(i: usize, hr: usize, nr: usize) void {
    const base: i8 = @intCast(d.rs1[i + 1]);
    const ftemp: i8 = @intCast(a.FTEMP);
    a.regs[i + 1].regmap[hr] = -1;
    r.regmap_pre[i + 2][hr] = -1;
    a.regs[i + 1].regmap[nr] = ftemp;
    r.regmap_pre[i + 2][nr] = ftemp;
    a.regs[i].regmap[nr] = base;
    r.regmap_pre[i + 1][nr] = base;
    a.regs[i + 1].regmap_entry[nr] = base;
    a.regs[i].isconst = a.regs[i].isconst & ~host(nr);
    a.regs[i + 1].isconst = a.regs[i + 1].isconst & ~host(nr);
    a.regs[i].dirty = a.regs[i].dirty & ~wide_bit(nr);
    a.regs[i + 1].wasdirty = a.regs[i + 1].wasdirty & ~wide_bit(nr);
    a.regs[i + 1].dirty = a.regs[i + 1].dirty & ~wide_bit(nr);
    a.regs[i + 2].wasdirty = a.regs[i + 2].wasdirty & ~wide_bit(nr);
}

fn preload_unaligned(i: usize) void {
    const base = d.rs1[i + 1];
    if (a.get_reg(&a.regs[i + 1].regmap, base) != null) {
        return;
    }
    const found = a.get_reg(&a.regs[i + 1].regmap, a.FTEMP);
    if (found == null) {
        return;
    }
    const hr = found.?;
    if (vacant(i, hr)) {
        preload(i, hr, @intCast(base));
        free_regs = free_regs - 1;
        return;
    }
    if (free_in_both(i)) |nr| {
        if (free_regs > 0) {
            move_temporary(i, hr, nr);
            free_regs = free_regs - 1;
        }
    }
}

fn preload_constant_address(i: usize) void {
    const kind = d.itype[i + 1];
    const op = d.opcode[i + 1];
    var found: ?usize = null;
    if (kind == d.LOADLR or op == 0x31 or op == 0x35) {
        found = a.get_reg(&a.regs[i + 1].regmap, a.FTEMP);
    }
    if (kind == d.LOAD or kind == d.STORE or kind == d.STORELR or op == 0x39 or op == 0x3D) {
        found = a.get_reg(&a.regs[i + 1].regmap, generator(i));
        if (found == null) {
            found = a.get_reg(&a.regs[i + 1].regmap, -1);
        }
    }
    if (found) |hr| {
        if (a.regs[i].regmap[hr] < 0 and free_regs > 0) {
            if (a.get_reg(&a.regs[i + 1].regmap, d.rs1[i + 1])) |rs| {
                if ((a.regs[i + 1].wasconst & host(rs)) != 0) {
                    a.regs[i].regmap[hr] = generator(i);
                    r.regmap_pre[i + 1][hr] = generator(i);
                    a.regs[i + 1].regmap_entry[hr] = generator(i);
                    a.regs[i].isconst = a.regs[i].isconst & ~host(hr);
                    a.regs[i + 1].wasdirty = a.regs[i + 1].wasdirty & ~wide_bit(hr);
                    a.regs[i].dirty = a.regs[i].dirty & ~wide_bit(hr);
                }
            }
        }
    }
}

fn simple(i: usize) bool {
    const kind = d.itype[i];
    return kind == d.ALU or kind == d.MOV or kind == d.LOAD or kind == d.SHIFTIMM or kind == d.IMM16 or (kind == d.COP1 and d.opcode2[i] < 3);
}

fn early_loads() void {
    for (0..d.slen - 1) |i| {
        free_regs = count_free(&a.regs[i].regmap) - d.minimum_free_regs[i];
        if (i != 0 and is_jump(d.itype[i - 1])) {
            continue;
        }
        if (d.bt[i + 1] != 0 or !simple(i)) {
            continue;
        }
        preload_operand(i, d.rs1[i + 1]);
        preload_operand(i, d.rs2[i + 1]);
        preload_into_target(i);
        const kind = d.itype[i + 1];
        const op = d.opcode[i + 1];
        if (kind == d.LOAD or kind == d.STORE or kind == d.STORELR or op == 0x39 or op == 0x3D) {
            preload_address(i);
        }
        if (kind == d.LOADLR or op == 0x31 or op == 0x35) {
            preload_unaligned(i);
        }
        if (kind == d.LOAD or kind == d.LOADLR or kind == d.STORE or kind == d.STORELR) {
            preload_constant_address(i);
        }
    }
}

pub fn preallocate() void {
    if (d.slen == 0) {
        return;
    }
    loop_allocation();
    memory_pointer();
    early_loads();
}
