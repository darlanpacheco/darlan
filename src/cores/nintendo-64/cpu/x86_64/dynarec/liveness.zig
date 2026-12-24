const decode = @import("decode.zig");

pub var unneeded_reg: [decode.MAXBLOCK]u64 = undefined;
pub var unneeded_reg_upper: [decode.MAXBLOCK]u64 = undefined;
pub var branch_unneeded_reg: [decode.MAXBLOCK]u64 = undefined;
pub var branch_unneeded_reg_upper: [decode.MAXBLOCK]u64 = undefined;

const Needs = struct {
    lower: u64,
    upper: u64,
};

fn mask(register: u8) u64 {
    return @as(u64, 1) << @as(u6, @intCast(register));
}

fn step(needs: Needs, i: usize) Needs {
    const dependency = (~needs.upper >> @as(u6, @intCast(decode.rt1[i]))) & 1;
    var lower = needs.lower | mask(decode.rt1[i]) | mask(decode.rt2[i]);
    var upper = needs.upper | mask(decode.rt1[i]) | mask(decode.rt2[i]);
    lower = lower & ~(mask(decode.rs1[i]) | mask(decode.rs2[i]));
    upper = upper & ~(mask(decode.us1[i]) | mask(decode.us2[i]));
    upper = upper & ~((dependency << @as(u6, @intCast(decode.dep1[i]))) | (dependency << @as(u6, @intCast(decode.dep2[i]))));
    return .{ .lower = lower | 1, .upper = upper | 1 };
}

fn unconditional(i: usize, source: [*]const u32) bool {
    return decode.itype[i] == decode.RJUMP or decode.itype[i] == decode.UJUMP or (source[i] >> 16) == 0x1000;
}

fn save_branch(i: usize, needs: Needs) void {
    branch_unneeded_reg[i] = needs.lower;
    branch_unneeded_reg_upper[i] = needs.upper;
}

fn saved(i: usize) Needs {
    return .{ .lower = unneeded_reg[i], .upper = unneeded_reg_upper[i] };
}

fn merge(a: Needs, b: Needs) Needs {
    return .{ .lower = a.lower & b.lower, .upper = a.upper & b.upper };
}

const everything = Needs{ .lower = 1, .upper = 1 };

fn loop_back(i: usize, target: usize, start: u32, source: [*]const u32, depth: u32) void {
    var taken = everything;
    if (!unconditional(i, source)) {
        taken = saved(i + 2);
    }
    taken = step(taken, i + 1);
    if (decode.likely[i] != 0) {
        if (i + 1 < decode.slen) {
            taken = merge(taken, saved(i + 2));
        } else {
            taken = everything;
        }
    }
    taken = step(taken, i);
    unneeded_reg[i] = taken.lower;
    unneeded_reg_upper[i] = taken.upper;
    if (depth < 2) {
        unneeded_registers(target, @as(i64, @intCast(i)) - 1, depth + 1, start, source);
    } else {
        unneeded_reg[target] = 1;
        unneeded_reg_upper[target] = 1;
    }
}

fn branch(i: usize, needs: Needs, start: u32, source: [*]const u32, depth: u32) Needs {
    const slen = decode.slen;
    if (decode.rt1[i] == 31 and i + 2 < slen) {
        decode.bt[i + 2] = 1;
    }

    const destination = decode.ba[i];
    if (destination < start or destination >= start +% @as(u32, @intCast(slen)) *% 4) {
        save_branch(i, everything);
        var result = step(everything, i + 1);
        if (decode.likely[i] != 0) {
            if (i + 1 < slen) {
                result = merge(result, saved(i + 2));
            } else {
                result = everything;
            }
        }
        return result;
    }

    const target: usize = (destination -% start) >> 2;
    decode.bt[target] = 1;
    if (destination <= start +% @as(u32, @intCast(i)) *% 4) {
        loop_back(i, target, start, source, depth);
    }

    if (unconditional(i, source)) {
        const at_target = saved(target);
        save_branch(i, at_target);
        return step(at_target, i + 1);
    }

    var taken = saved(target);
    save_branch(i, taken);
    const dependency = (~needs.upper >> @as(u6, @intCast(decode.rt1[i + 1]))) & 1;
    const written = mask(decode.rt1[i + 1]) | mask(decode.rt2[i + 1]);
    taken.lower = (taken.lower | written) & ~(mask(decode.rs1[i + 1]) | mask(decode.rs2[i + 1]));
    taken.upper = (taken.upper | written) & ~(mask(decode.us1[i + 1]) | mask(decode.us2[i + 1]));
    taken.upper = taken.upper & ~((dependency << @as(u6, @intCast(decode.dep1[i + 1]))) | (dependency << @as(u6, @intCast(decode.dep2[i + 1]))));
    taken.lower = taken.lower | 1;
    taken.upper = taken.upper | 1;

    var result = needs;
    if (decode.likely[i] != 0) {
        result = taken;
        if (i + 1 < slen) {
            result = merge(result, saved(i + 2));
        }
    } else {
        result = merge(result, taken);
    }

    if (i + 1 < slen) {
        branch_unneeded_reg[i] = branch_unneeded_reg[i] & unneeded_reg[i + 2];
        branch_unneeded_reg_upper[i] = branch_unneeded_reg_upper[i] & unneeded_reg_upper[i + 2];
    } else {
        save_branch(i, everything);
    }
    return result;
}

pub fn unneeded_registers(istart: usize, iend: i64, depth: u32, start: u32, source: [*]const u32) void {
    var needs = everything;
    const count = iend - @as(i64, @intCast(istart)) + 1;
    if (count <= 0) {
        return;
    }

    for (0..@intCast(count)) |offset| {
        const i: usize = @intCast(iend - @as(i64, @intCast(offset)));
        const kind = decode.itype[i];
        if (kind == decode.RJUMP or kind == decode.UJUMP or kind == decode.CJUMP or kind == decode.SJUMP or kind == decode.FJUMP) {
            needs = branch(i, needs, start, source, depth);
        } else if (kind == decode.SYSCALL) {
            needs = everything;
        } else if (kind == decode.COP0 and (source[i] & 0x3f) == 0x18) {
            needs = everything;
        }
        needs = step(needs, i);
        unneeded_reg[i] = needs.lower;
        unneeded_reg_upper[i] = needs.upper;
    }
}
