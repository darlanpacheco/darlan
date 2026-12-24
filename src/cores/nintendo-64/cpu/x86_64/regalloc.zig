const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG = a.HOST_CCREG;
const CCREG: i32 = d.CCREG;
const CSREG: i32 = d.CSREG;
const FSREG: i32 = d.FSREG;
const HIREG: i32 = d.HIREG;
const LOREG: i32 = d.LOREG;

const empty: a.RegStat = .{
    .regmap_entry = @splat(0),
    .regmap = @splat(0),
    .was32 = 0,
    .is32 = 0,
    .wasdirty = 0,
    .dirty = 0,
    .u = 0,
    .uu = 0,
    .wasconst = 0,
    .isconst = 0,
    .constmap = @splat(0),
};

pub var branch_regs: [d.MAXBLOCK]a.RegStat = @splat(empty);
pub var regmap_pre: [d.MAXBLOCK][HOST_REGS]i8 = @splat(@splat(0));
pub var constmap: [d.MAXBLOCK][HOST_REGS]u64 = @splat(@splat(0));
pub var p32: [d.MAXBLOCK]u64 = @splat(0);
pub var is_ds: [d.MAXBLOCK]u8 = @splat(0);

var current: a.RegStat = empty;
var delay_pending: bool = false;
var cycles: i32 = 0;

const bit = a.bit;
const test_bit = a.test_bit;
const is_jump = a.is_jump;

fn address_of(i: usize) u32 {
    return a.start +% @as(u32, @intCast(i)) *% 4;
}

fn slot_runs_early(i: usize) bool {
    return i != ((d.ba[i] -% a.start) >> 2) or a.source[i + 1] != 0;
}

fn overwritten(register: u8, slot: usize) bool {
    return register == d.rt1[slot] or register == d.rt2[slot];
}

const Guess = struct {
    is32: u64,
    lastbranch: u64,
};

var guess: Guess = .{ .is32 = 1, .lastbranch = 1 };

fn set_guess(rt: u8, wide: bool) void {
    if (wide) {
        guess.is32 = guess.is32 & ~bit(rt);
    } else {
        guess.is32 = guess.is32 | bit(rt);
    }
}

fn copy_guess(rt: u8, value: u64) void {
    guess.is32 = guess.is32 & ~bit(rt);
    guess.is32 = guess.is32 | (value << @as(u6, @intCast(rt)));
}

fn guessed(register: u8) u64 {
    return (guess.is32 >> @as(u6, @intCast(register))) & 1;
}

fn guess_immediate(op: u8, rt: u8, s1: u8) void {
    if (op == 0x08 or op == 0x09 or op == 0x0a or op == 0x0b or op == 0x0c or op == 0x0f) {
        set_guess(rt, false);
    }
    if (op == 0x18 or op == 0x19) {
        set_guess(rt, true);
    }
    if (op == 0x0d or op == 0x0e) {
        copy_guess(rt, guessed(s1));
    }
}

fn guess_double(rt: u8, s1: u8, s2: u8, commutes: bool) void {
    if (s1 == 0 and s2 == 0) {
        set_guess(rt, false);
    } else if (s2 == 0) {
        copy_guess(rt, guessed(s1));
    } else if (s1 == 0 and commutes) {
        copy_guess(rt, guessed(s2));
    } else {
        set_guess(rt, true);
    }
}

fn guess_alu(op2: u8, rt: u8, s1: u8, s2: u8) void {
    if (op2 >= 0x20 and op2 <= 0x23) {
        set_guess(rt, false);
    }
    if (op2 == 0x2a or op2 == 0x2b) {
        set_guess(rt, false);
    } else if (op2 >= 0x24 and op2 <= 0x27) {
        copy_guess(rt, guessed(s1) & guessed(s2));
    } else if (op2 >= 0x2c and op2 <= 0x2d) {
        guess_double(rt, s1, s2, true);
    } else if (op2 >= 0x2e and op2 <= 0x2f) {
        guess_double(rt, s1, s2, false);
    }
}

fn guess_result(i: usize, slot: usize) void {
    const op = d.opcode[slot];
    const op2 = d.opcode2[slot];
    const rt = d.rt1[slot];
    const s1 = d.rs1[slot];
    const s2 = d.rs2[slot];
    switch (d.itype[slot]) {
        d.LOAD => {
            const first = d.opcode[i];
            set_guess(rt, first == 0x27 or first == 0x37 or first == 0x1A or first == 0x1B);
        },
        d.LOADLR => {
            if (op == 0x1a or op == 0x1b) {
                set_guess(rt, true);
            }
            if (op == 0x22) {
                set_guess(rt, false);
            }
        },
        d.IMM16 => guess_immediate(op, rt, s1),
        d.ALU => guess_alu(op2, rt, s1, s2),
        d.MULTDIV => {
            const both = bit(HIREG) | bit(LOREG);
            if (op2 >= 0x1c and op2 <= 0x1f) {
                guess.is32 = guess.is32 & ~both;
            } else {
                guess.is32 = guess.is32 | both;
            }
        },
        d.MOV => copy_guess(rt, guessed(s1)),
        d.SHIFT => set_guess(rt, op2 >= 0x14 and op2 <= 0x17),
        d.SHIFTIMM => set_guess(rt, op2 >= 0x38 and op2 < 0x3f),
        d.COP0 => {
            if (op2 == 0) {
                set_guess(rt, false);
            }
        },
        d.COP1 => {
            if (op2 == 0 or op2 == 2) {
                set_guess(rt, false);
            }
            if (op2 == 1) {
                set_guess(rt, true);
            }
        },
        else => {},
    }
}

fn guess_entry(i: usize) void {
    var temp = guess.is32;
    const target = address_of(i);
    for (0..i) |j| {
        if (d.ba[j] == target) {
            temp = temp & p32[j];
        }
    }
    for (i..d.slen) |j| {
        if (d.ba[j] == target) {
            temp = 1;
        }
    }
    guess.is32 = temp;
}

fn guess_after_branch(i: usize) void {
    if (i > 0 and (d.itype[i - 1] == d.CJUMP or d.itype[i - 1] == d.SJUMP or d.itype[i - 1] == d.FJUMP)) {
        guess.is32 = if (i > 1) guess.lastbranch else 1;
    }
    if (i <= 1) {
        return;
    }
    const kind = d.itype[i - 2];
    if ((kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP) and d.likely[i - 2] != 0) {
        guess.is32 = if (i > 2) guess.lastbranch else 1;
    }
    if ((d.opcode[i - 2] & 0x2f) == 0x05 and (d.rs1[i - 2] == 0 or d.rs2[i - 2] == 0)) {
        if (d.rs1[i - 2] != 0) {
            set_guess(d.rs1[i - 2], false);
        }
        if (d.rs2[i - 2] != 0) {
            set_guess(d.rs2[i - 2], false);
        }
    }
}

fn provisional_32bit() void {
    guess = .{ .is32 = 1, .lastbranch = 1 };
    for (0..d.slen) |i| {
        guess_after_branch(i);
        if (d.bt[i] != 0) {
            guess_entry(i);
        }
        var slot = i;
        if (is_jump(d.itype[i])) {
            slot = i + 1;
            guess.lastbranch = guess.is32;
        }
        guess_result(i, slot);
        guess.is32 = guess.is32 | 1;
        p32[i] = guess.is32;

        if (i > 0 and (d.itype[i - 1] == d.UJUMP or d.itype[i - 1] == d.RJUMP or (a.source[i - 1] >> 16) == 0x1000)) {
            if (d.rt1[i - 1] == 31) {
                guess.is32 = 1;
            } else if (i + 1 < d.slen) {
                guess.is32 = 0x3FFFFFFFF;
            }
        }
    }
}

fn drop_zero_and_constants() void {
    for (0..HOST_REGS) |hr| {
        if (current.regmap[hr] == 0) {
            current.regmap[hr] = -1;
        }
    }
    current.isconst = 0;
}

fn narrow_compared_with_zero(i: usize) void {
    if ((d.opcode[i - 2] & 0x2f) != 0x05) {
        return;
    }
    if (d.rs1[i - 2] != 0 and d.rs2[i - 2] != 0) {
        return;
    }
    const registers = [2]u8{ d.rs1[i - 2], d.rs2[i - 2] };
    for (registers) |register| {
        if (register != 0) {
            current.is32 = current.is32 | bit(register);
            if (a.get_reg(&current.regmap, @as(i32, register) | 64)) |hr| {
                current.regmap[hr] = -1;
            }
        }
    }
}

fn promote_at_target(i: usize) void {
    var temp = current.is32;
    const target = address_of(i);
    for (0..i) |j| {
        if (d.ba[j] == target) {
            temp = temp & branch_regs[j].is32;
        }
    }
    for (i..d.slen) |j| {
        if (d.ba[j] == target) {
            temp = temp & p32[j];
        }
    }
    if (temp == current.is32) {
        return;
    }
    if (delay_pending) {
        for (0..HOST_REGS) |hr| {
            const r: i32 = current.regmap[hr];
            if (r > 0 and r < 64) {
                const dirty = (current.dirty >> @as(u6, @intCast(hr))) & 1;
                if ((dirty & ((current.is32 & ~temp) >> @as(u6, @intCast(r)))) != 0) {
                    temp = temp | bit(r);
                }
            }
        }
    }
    current.is32 = temp;
}

fn without(i: usize) u64 {
    return ~(bit(d.rs1[i]) | bit(d.rs2[i]));
}

fn without_upper(i: usize) u64 {
    return ~(bit(d.us1[i]) | bit(d.us2[i]));
}

fn keep_dependencies(uu: u64, i: usize) u64 {
    if (!test_bit(uu, d.rt1[i])) {
        return uu & ~(bit(d.dep1[i]) | bit(d.dep2[i]));
    }
    return uu;
}

fn unneeded_here(i: usize) void {
    if (!is_jump(d.itype[i])) {
        if (i + 1 < d.slen) {
            current.u = liveness.unneeded_reg[i + 1] & without(i);
            current.uu = liveness.unneeded_reg_upper[i + 1] & without_upper(i);
            current.uu = keep_dependencies(current.uu, i);
            current.u = current.u | 1;
            current.uu = current.uu | 1;
        } else {
            current.u = 1;
            current.uu = 1;
        }
        return;
    }
    if (i + 1 >= d.slen) {
        @panic("branch without delay slot error");
    }
    current.u = liveness.branch_unneeded_reg[i] & without(i + 1);
    current.uu = liveness.branch_unneeded_reg_upper[i] & without_upper(i + 1);
    current.uu = keep_dependencies(current.uu, i + 1);
    current.u = current.u & without(i);
    current.uu = current.uu & without_upper(i);
    current.u = current.u | 1;
    current.uu = current.uu | 1;
}

fn unneeded_in_slot(i: usize) void {
    var u: u64 = 0;
    var uu: u64 = 0;
    if (i > 0) {
        u = liveness.branch_unneeded_reg[i - 1];
        uu = liveness.branch_unneeded_reg_upper[i - 1];
    }
    if (i + 1 < d.slen) {
        u = u & liveness.unneeded_reg[i + 1];
        uu = uu & liveness.unneeded_reg_upper[i + 1];
    }
    current.u = u;
    current.uu = uu;
    current.u = current.u & without(i);
    current.uu = current.uu & without_upper(i);
    current.uu = keep_dependencies(current.uu, i);
    current.u = current.u | 1;
    current.uu = current.uu | 1;
}

fn slot_alloc(i: usize) void {
    delay_pending = false;
    unneeded_in_slot(i);
    var temp = current;
    temp.wasdirty = temp.dirty;
    temp.was32 = temp.is32;
    a.delayslot_alloc(&temp, i);
    a.regs[i].regmap = temp.regmap;
    a.regs[i].wasdirty = temp.wasdirty;
    a.regs[i].was32 = temp.was32;
    a.regs[i].dirty = temp.dirty;
    a.regs[i].is32 = temp.is32;
    a.regs[i].isconst = 0;
    a.regs[i].wasconst = 0;
    current.isconst = 0;
    for (0..HOST_REGS) |hr| {
        const r: i32 = temp.regmap[hr];
        if (r < 0) {
            a.regs[i].regmap_entry[hr] = if (i == 0 and hr == HOST_CCREG) @intCast(CCREG) else -1;
            continue;
        }
        if (r != regmap_pre[i][hr]) {
            a.regs[i].regmap_entry[hr] = -1;
            continue;
        }
        var dead = false;
        if (r < 64) {
            dead = test_bit(current.u, r);
        } else {
            dead = test_bit(current.uu, r & 63);
        }
        if (dead) {
            a.regs[i].regmap_entry[hr] = -1;
            a.regs[i].regmap[hr] = -1;
            if (i == 0 or d.ooo[i - 1] == 0) {
                current.regmap[hr] = -1;
            }
        } else {
            a.regs[i].regmap_entry[hr] = @intCast(r);
        }
    }
}

fn forget_constants(i: usize) void {
    current.isconst = 0;
    current.wasconst = 0;
    a.regs[i].wasconst = 0;
}

fn count_cycles() void {
    a.alloc_cc(&current);
    a.dirty_reg(&current, CCREG);
}

fn alloc_one(i: usize, register: i32) void {
    a.alloc_reg(&current, i, register);
}

fn alloc_upper(i: usize, register: i32) void {
    a.alloc_reg64(&current, i, register);
}

fn early_slot(i: usize) void {
    d.ooo[i] = 1;
    a.delayslot_alloc(&current, i + 1);
}

fn jump_alloc(i: usize) void {
    a.clear_const(&current, d.rt1[i]);
    count_cycles();
    if (d.rt1[i] == 31) {
        alloc_one(i, 31);
        a.dirty_reg(&current, 31);
    }
    early_slot(i);
}

fn register_jump_alloc(i: usize) void {
    const rs = d.rs1[i];
    const rt = d.rt1[i];
    a.clear_const(&current, rs);
    a.clear_const(&current, rt);
    count_cycles();
    if (!overwritten(rs, i + 1) or rs == 0) {
        alloc_one(i, rs);
        if (rt != 0) {
            alloc_one(i, rt);
            a.dirty_reg(&current, rt);
        }
        if (rs == 31) {
            alloc_one(i, a.RHASH);
        }
        a.delayslot_alloc(&current, i + 1);
    } else {
        forget_constants(i);
        a.delayslot_alloc(&current, i + 1);
        current.isconst = 0;
        alloc_one(i, a.RTEMP);
    }
    d.ooo[i] = 1;
}

fn pair_is_wide(rs: u8, rt: u8) bool {
    return !(test_bit(current.is32, rs) and test_bit(current.is32, rt));
}

fn compare_pair(i: usize) void {
    const rs = d.rs1[i];
    const rt = d.rs2[i];
    if (rs != 0) {
        alloc_one(i, rs);
    }
    if (rt != 0) {
        alloc_one(i, rt);
    }
    if (pair_is_wide(rs, rt)) {
        if (rs != 0) {
            alloc_upper(i, rs);
        }
        if (rt != 0) {
            alloc_upper(i, rt);
        }
    }
}

fn compare_one(i: usize) void {
    const rs = d.rs1[i];
    alloc_one(i, rs);
    if (!test_bit(current.is32, rs)) {
        alloc_upper(i, rs);
    }
}

fn likely_alloc(i: usize, pair: bool) void {
    forget_constants(i);
    count_cycles();
    alloc_one(i, d.rs1[i]);
    if (pair) {
        alloc_one(i, d.rs2[i]);
        if (pair_is_wide(d.rs1[i], d.rs2[i])) {
            alloc_upper(i, d.rs1[i]);
            alloc_upper(i, d.rs2[i]);
        }
    } else if (!test_bit(current.is32, d.rs1[i])) {
        alloc_upper(i, d.rs1[i]);
    }
}

fn zero_test_alloc(i: usize) void {
    const rs = d.rs1[i];
    if (rs != 0 and overwritten(rs, i + 1)) {
        forget_constants(i);
        alloc_one(i, rs);
        if (!test_bit(current.is32, rs)) {
            alloc_upper(i, rs);
        }
    } else if (slot_runs_early(i)) {
        early_slot(i);
    }
}

fn conditional_alloc(i: usize) void {
    const rs = d.rs1[i];
    const rt = d.rs2[i];
    const kind = d.opcode[i] & 0x3E;
    a.clear_const(&current, rs);
    a.clear_const(&current, rt);
    if (kind == 4) {
        count_cycles();
        compare_pair(i);
        if ((rs != 0 and overwritten(rs, i + 1)) or (rt != 0 and overwritten(rt, i + 1))) {
            forget_constants(i);
            compare_pair(i);
        } else if (slot_runs_early(i)) {
            early_slot(i);
        }
    } else if (kind == 6) {
        count_cycles();
        compare_one(i);
        zero_test_alloc(i);
    } else if (kind == 0x14) {
        likely_alloc(i, true);
    } else if (kind == 0x16) {
        likely_alloc(i, false);
    }
}

fn sign_branch_alloc(i: usize) void {
    a.clear_const(&current, d.rs1[i]);
    a.clear_const(&current, d.rt1[i]);
    if ((d.opcode2[i] & 0x0E) == 0x0) {
        count_cycles();
        compare_one(i);
        if (d.rt1[i] == 31) {
            alloc_one(i, 31);
            a.dirty_reg(&current, 31);
        }
        zero_test_alloc(i);
    } else if ((d.opcode2[i] & 0x1E) == 0x2) {
        likely_alloc(i, false);
    }
}

fn float_branch_alloc(i: usize) void {
    forget_constants(i);
    count_cycles();
    if (d.likely[i] == 0) {
        alloc_one(i, FSREG);
        alloc_one(i, CSREG);
        if (d.itype[i + 1] == d.FCOMP) {
            count_cycles();
            alloc_one(i, CSREG);
            alloc_one(i, FSREG);
        } else if (slot_runs_early(i)) {
            early_slot(i);
            alloc_one(i + 1, CSREG);
        }
    } else {
        alloc_one(i, CSREG);
        alloc_one(i, FSREG);
    }
    current.isconst = 0;
}

fn keep_dirty(i: usize) void {
    for (0..HOST_REGS) |hr| {
        const r = current.regmap[hr];
        if (r >= 0 and r == regmap_pre[i][hr]) {
            const shift: u6 = @intCast(hr);
            if (((a.regs[i].wasdirty >> shift) & 1) != 0) {
                current.dirty = current.dirty | (@as(u64, 1) << shift);
            }
        }
    }
}

fn drop_narrow_uppers(i: usize) void {
    current.uu = current.uu | (current.is32 & (bit(d.rt1[i]) | bit(d.rt2[i])));
    if (!is_jump(d.itype[i])) {
        current.uu = current.uu & without_upper(i);
        current.uu = keep_dependencies(current.uu, i);
    } else {
        current.uu = current.uu | (current.is32 & (bit(d.rt1[i + 1]) | bit(d.rt2[i + 1])));
        current.uu = current.uu & without_upper(i + 1);
        current.uu = keep_dependencies(current.uu, i + 1);
        current.uu = current.uu & without_upper(i);
    }
    current.uu = current.uu | 1;
}

fn entry_regmap(i: usize) void {
    for (0..HOST_REGS) |hr| {
        const r: i32 = current.regmap[hr];
        if (r < 0) {
            a.regs[i].regmap_entry[hr] = if (regmap_pre[i][hr] == CCREG) @intCast(CCREG) else -1;
            continue;
        }
        if (r != regmap_pre[i][hr]) {
            const old = a.get_reg(&regmap_pre[i], r);
            if (old == null or (r & 63) >= a.TEMPREG) {
                a.regs[i].regmap_entry[hr] = -1;
            } else {
                a.regs[i].regmap_entry[hr] = @intCast(r);
                if (((a.regs[i].wasdirty >> @as(u6, @intCast(old.?))) & 1) != 0) {
                    a.dirty_reg(&current, r & 63);
                }
            }
            continue;
        }
        if (r == 0) {
            a.regs[i].regmap_entry[hr] = 0;
            continue;
        }
        var dead = false;
        if (r < 64) {
            dead = test_bit(current.u, r);
        } else {
            dead = test_bit(current.uu, r & 63);
        }
        if (dead) {
            a.regs[i].regmap_entry[hr] = -1;
            current.regmap[hr] = -1;
        } else {
            a.regs[i].regmap_entry[hr] = @intCast(r);
        }
    }
}

fn first_cycle_alloc(i: usize) void {
    switch (d.itype[i]) {
        d.UJUMP => jump_alloc(i),
        d.RJUMP => register_jump_alloc(i),
        d.CJUMP => conditional_alloc(i),
        d.SJUMP => sign_branch_alloc(i),
        d.FJUMP => float_branch_alloc(i),
        else => a.instruction_alloc(&current, i),
    }
    if (is_jump(d.itype[i])) {
        delay_pending = true;
    }
    keep_dirty(i);
    drop_narrow_uppers(i);
    entry_regmap(i);
    a.regs[i].regmap = current.regmap;
}

fn branch_state(n: usize) void {
    branch_regs[n] = current;
    branch_regs[n].isconst = 0;
    branch_regs[n].wasconst = 0;
    branch_regs[n].u = liveness.branch_unneeded_reg[n] & without(n);
    branch_regs[n].uu = liveness.branch_unneeded_reg_upper[n] & without_upper(n);
    a.alloc_cc(&branch_regs[n]);
    a.dirty_reg(&branch_regs[n], CCREG);
}

fn link_register(n: usize, register: u8) void {
    a.alloc_reg(&branch_regs[n], n, register);
    a.dirty_reg(&branch_regs[n], register);
    branch_regs[n].is32 = branch_regs[n].is32 | bit(register);
}

fn settle_branch(n: usize) void {
    branch_regs[n].regmap_entry = branch_regs[n].regmap;
    constmap[n + 1] = constmap[n];
}

fn after_jump(i: usize) void {
    const n = i - 1;
    branch_state(n);
    if (d.rt1[n] == 31) {
        link_register(n, 31);
    }
    settle_branch(n);
}

fn after_register_jump(i: usize) void {
    const n = i - 1;
    branch_state(n);
    a.alloc_reg(&branch_regs[n], n, d.rs1[n]);
    if (d.rt1[n] != 0) {
        link_register(n, d.rt1[n]);
    }
    if (d.rs1[n] == 31) {
        a.alloc_reg(&branch_regs[n], n, a.RHASH);
    }
    settle_branch(n);
}

fn slot_after_test(i: usize) void {
    current.u = liveness.branch_unneeded_reg[i - 1] & without(i);
    current.uu = liveness.branch_unneeded_reg_upper[i - 1] & without_upper(i);
    current.uu = keep_dependencies(current.uu, i);
    current.u = current.u | 1;
    current.uu = current.uu | 1;
    a.delayslot_alloc(&current, i);
    current.isconst = 0;
}

fn copy_branch(n: usize) void {
    branch_regs[n] = current;
    branch_regs[n].isconst = 0;
    branch_regs[n].wasconst = 0;
    branch_regs[n].regmap_entry = current.regmap;
    constmap[n + 1] = constmap[n];
}

fn after_equality(i: usize) void {
    const n = i - 1;
    const rs = d.rs1[n];
    const rt = d.rs2[n];
    count_cycles();
    if ((rs != 0 and overwritten(rs, i)) or (rt != 0 and overwritten(rt, i))) {
        slot_after_test(i);
    } else {
        current.u = liveness.branch_unneeded_reg[n] & without(n);
        current.uu = liveness.branch_unneeded_reg_upper[n] & without_upper(n);
        compare_pair(n);
    }
    copy_branch(n);
}

fn after_zero_test(i: usize) void {
    const n = i - 1;
    count_cycles();
    if (overwritten(d.rs1[n], i)) {
        slot_after_test(i);
    } else {
        current.u = liveness.branch_unneeded_reg[n] & ~bit(d.rs1[n]);
        current.uu = liveness.branch_unneeded_reg_upper[n] & ~bit(d.us1[n]);
        compare_one(n);
    }
    copy_branch(n);
}

fn after_likely(i: usize) void {
    const n = i - 1;
    branch_regs[n] = current;
    branch_regs[n].u = (liveness.branch_unneeded_reg[n] & ~(bit(d.rs1[i]) | bit(d.rs2[i]) | bit(d.rt1[i]) | bit(d.rt2[i]))) | 1;
    branch_regs[n].uu = (liveness.branch_unneeded_reg_upper[n] & ~(bit(d.us1[i]) | bit(d.us2[i]) | bit(d.rt1[i]) | bit(d.rt2[i]))) | 1;
    if (!test_bit(branch_regs[n].uu, d.rt1[i])) {
        branch_regs[n].uu = branch_regs[n].uu & (~(bit(d.dep1[i]) | bit(d.dep2[i])) | 1);
    }
    a.alloc_cc(&branch_regs[n]);
    a.dirty_reg(&branch_regs[n], CCREG);
    a.delayslot_alloc(&branch_regs[n], i);
    branch_regs[n].isconst = 0;
    alloc_one(i, CCREG);
    a.dirty_reg(&current, CCREG);
    branch_regs[n].regmap_entry = branch_regs[n].regmap;
}

fn after_float(i: usize) void {
    const n = i - 1;
    if (d.likely[n] != 0) {
        after_likely(i);
        return;
    }
    count_cycles();
    if (d.itype[i] == d.FCOMP) {
        a.delayslot_alloc(&current, i);
        current.isconst = 0;
    } else {
        current.u = liveness.branch_unneeded_reg[n] & ~bit(d.rs1[n]);
        current.uu = liveness.branch_unneeded_reg_upper[n] & ~bit(d.us1[n]);
        alloc_one(n, FSREG);
    }
    branch_regs[n] = current;
    branch_regs[n].regmap_entry = current.regmap;
}

fn after_conditional(i: usize) void {
    const kind = d.opcode[i - 1] & 0x3E;
    if (kind == 4) {
        after_equality(i);
    } else if (kind == 6) {
        after_zero_test(i);
    } else if (kind == 0x14 or kind == 0x16) {
        after_likely(i);
    }
}

fn after_sign_branch(i: usize) void {
    const n = i - 1;
    if ((d.opcode2[n] & 0x0E) == 0) {
        after_zero_test(i);
    } else if ((d.opcode2[n] & 0x1E) == 2) {
        after_likely(i);
    }
    if ((d.opcode2[n] & 0x10) != 0) {
        link_register(n, 31);
    }
}

fn restart_registers(i: usize, is32: u64) void {
    current.is32 = is32;
    current.dirty = 0;
    a.clear_all_regs(&current.regmap);
    alloc_one(i, CCREG);
    a.dirty_reg(&current, CCREG);
}

fn match_caller(i: usize) void {
    restart_registers(i, 0x3FFFFFFFF);
    const target = address_of(i) +% 4;
    var found = false;
    for (0..i) |step| {
        const j = i - 1 - step;
        if (d.ba[j] != target) {
            continue;
        }
        if (!found) {
            found = true;
            current.regmap = branch_regs[j].regmap;
            current.is32 = branch_regs[j].is32;
            current.dirty = branch_regs[j].dirty;
        }
        for (0..HOST_REGS) |hr| {
            if (current.regmap[hr] != branch_regs[j].regmap[hr]) {
                current.regmap[hr] = -1;
            }
            current.is32 = current.is32 & branch_regs[j].is32;
            current.dirty = current.dirty & branch_regs[j].dirty;
        }
    }
}

fn branch_post_alloc(i: usize) void {
    current.was32 = current.is32;
    current.wasdirty = current.dirty;
    switch (d.itype[i - 1]) {
        d.UJUMP => after_jump(i),
        d.RJUMP => after_register_jump(i),
        d.CJUMP => after_conditional(i),
        d.SJUMP => after_sign_branch(i),
        d.FJUMP => after_float(i),
        else => {},
    }
    if (d.itype[i - 1] == d.UJUMP or d.itype[i - 1] == d.RJUMP or (a.source[i - 1] >> 16) == 0x1000) {
        if (d.rt1[i - 1] == 31) {
            restart_registers(i, 1);
        } else if (i + 1 < d.slen) {
            match_caller(i);
        }
    }
}

fn finish(i: usize) void {
    a.ccadj[i] = cycles;
    if (i > 0 and (is_jump(d.itype[i - 1]) or d.itype[i] == d.SYSCALL)) {
        cycles = 0;
    } else {
        cycles = cycles + 1;
    }
    a.flush_dirty_uppers(&current);
    if (is_ds[i] == 0) {
        a.regs[i].is32 = current.is32;
        a.regs[i].dirty = current.dirty;
        a.regs[i].isconst = current.isconst;
        constmap[i] = current.constmap;
    }
    for (0..HOST_REGS) |hr| {
        if (hr != a.EXCLUDED and a.regs[i].regmap[hr] >= 0 and regmap_pre[i][hr] != a.regs[i].regmap[hr]) {
            a.regs[i].wasconst = a.regs[i].wasconst & ~(@as(u32, 1) << @as(u5, @intCast(hr)));
        }
    }
    if (current.regmap[a.HOST_BTREG] == a.BTREG) {
        current.regmap[a.HOST_BTREG] = -1;
    }
}

pub fn allocate(start: u32, source: [*]const u32, delay_slot_entry: bool) void {
    a.start = start;
    a.source = source;
    current = empty;
    current.is32 = 1;
    current.u = liveness.unneeded_reg[0];
    current.uu = liveness.unneeded_reg_upper[0];
    a.clear_all_regs(&current.regmap);
    alloc_one(0, CCREG);
    a.dirty_reg(&current, CCREG);
    var ds = false;
    cycles = 0;

    provisional_32bit();

    if (delay_slot_entry) {
        cycles = -1;
        d.bt[1] = 1;
        ds = true;
        liveness.unneeded_reg[0] = 1;
        liveness.unneeded_reg_upper[0] = 1;
        current.regmap[a.HOST_BTREG] = a.BTREG;
    }
    delay_pending = ds;

    for (0..d.slen) |i| {
        if (d.bt[i] != 0) {
            drop_zero_and_constants();
        }
        regmap_pre[i] = current.regmap;
        if (i > 1) {
            narrow_compared_with_zero(i);
        }
        if (d.bt[i] != 0) {
            promote_at_target(i);
        }
        a.regs[i].wasconst = current.isconst;
        a.regs[i].was32 = current.is32;
        a.regs[i].wasdirty = current.dirty;
        unneeded_here(i);
        is_ds[i] = @intFromBool(delay_pending);
        if (delay_pending) {
            slot_alloc(i);
        } else {
            first_cycle_alloc(i);
        }
        if (i > 0) {
            branch_post_alloc(i);
        }
        finish(i);
    }
}
