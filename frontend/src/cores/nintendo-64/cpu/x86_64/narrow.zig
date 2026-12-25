const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");

const HOST_REGS = a.HOST_REGS;

pub var pr32: [d.MAXBLOCK]u64 = @splat(0);
pub var requires_32bit: [d.MAXBLOCK]u64 = @splat(0);

var r32: u32 = 0;

const test_bit = a.test_bit;
const is_jump = a.is_jump;

fn low(register: u8) u32 {
    return @truncate(a.bit(register));
}

fn keep(mask: u64) void {
    r32 = @truncate(@as(u64, r32) & mask);
}

fn add(mask: u64) void {
    r32 = @truncate(@as(u64, r32) | mask);
}

fn drop_results(i: usize) void {
    keep(~a.bit(d.rt1[i]));
    keep(~a.bit(d.rt2[i]));
}

fn need_sources(i: usize, state: usize) void {
    const was32 = a.regs[state].was32;
    const sources = [2]u8{ d.us1[i], d.us2[i] };
    for (sources) |register| {
        if (register > 0 and test_bit(was32, register)) {
            r32 = r32 | low(register);
        }
    }
    const deps = [2]u8{ d.dep1[i], d.dep2[i] };
    for (deps) |register| {
        if (register != 0 and !test_bit(liveness.unneeded_reg_upper[state], register) and test_bit(was32, register)) {
            r32 = r32 | low(register);
        }
    }
}

fn at_target(i: usize, final: bool) void {
    const t: usize = (d.ba[i] -% a.start) >> 2;
    const was32 = a.regs[i].was32;
    const results = ~a.bit(d.rt1[i + 1]) & ~a.bit(d.rt2[i + 1]);
    if (d.ba[i] > a.start +% @as(u32, @intCast(i)) *% 4) {
        const wanted = if (final) requires_32bit[t] else pr32[t];
        if ((wanted & ~was32) == 0) {
            add(wanted & results);
        }
        return;
    }
    if (final) {
        if ((pr32[t] & ~was32) == 0) {
            add(pr32[t] & results);
        }
        return;
    }
    const wanted = a.regs[t].was32 & ~liveness.unneeded_reg_upper[t];
    if ((wanted & ~was32) == 0) {
        add(wanted & results);
    }
}

fn at_branch(i: usize, final: bool) void {
    r32 = 0;
    if (d.ba[i] >= a.start and d.ba[i] < a.start +% @as(u32, @intCast(d.slen)) *% 4) {
        at_target(i, final);
    }
    if (d.itype[i] != d.RJUMP and d.itype[i] != d.UJUMP and (a.source[i] >> 16) != 0x1000) {
        if (i + 2 < d.slen) {
            add(if (final) requires_32bit[i + 2] else pr32[i + 2]);
            keep(a.regs[i].was32);
            if (final) {
                d.bt[i + 2] = 1;
            }
        }
    }
    if (d.likely[i] == 0) {
        drop_results(i + 1);
    }
    need_sources(i + 1, i);
}

fn dirty_inputs(i: usize, out: *u64) void {
    for (0..HOST_REGS) |hr| {
        const entry: i32 = a.regs[i].regmap_entry[hr];
        if (entry <= 0 or entry >= 64) {
            continue;
        }
        const shift: u6 = @intCast(hr);
        if (test_bit(a.regs[i].was32, entry) and ((a.regs[i].wasdirty >> shift) & 1) != 0) {
            if (!test_bit(liveness.unneeded_reg_upper[i], entry)) {
                out.* = out.* | a.bit(entry);
            }
        }
    }
}

fn instruction(i: usize, final: bool) void {
    if (is_jump(d.itype[i])) {
        at_branch(i, final);
    } else if (d.itype[i] == d.SYSCALL or (d.itype[i] == d.COP0 and (a.source[i] & 0x3f) == 0x18)) {
        r32 = 0;
    }
    drop_results(i);
    need_sources(i, i);
    if (final) {
        requires_32bit[i] = r32;
        dirty_inputs(i, &requires_32bit[i]);
    } else {
        pr32[i] = r32;
        dirty_inputs(i, &pr32[i]);
    }
}

fn pass(final: bool) void {
    r32 = 0;
    for (0..d.slen) |step| {
        instruction(d.slen - 1 - step, final);
    }
}

pub fn narrow() void {
    pass(false);
    pass(true);
    if (d.slen > 0 and d.itype[d.slen - 1] == d.SPAN) {
        d.bt[d.slen - 1] = 1;
    }
}
