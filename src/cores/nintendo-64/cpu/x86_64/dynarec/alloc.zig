const d = @import("decode.zig");
const liveness = @import("liveness.zig");

pub const HOST_REGS: usize = 8;
pub const EAX: usize = 0;
pub const EDX: usize = 2;
pub const EXCLUDED: usize = 4;
pub const HOST_CCREG: usize = 3;
pub const HOST_BTREG: usize = 5;

pub const INVCP: i32 = 37;
pub const TEMPREG: i32 = 40;
pub const FTEMP: i32 = 40;
pub const TLREG: i32 = 42;
pub const RHASH: i32 = 43;
pub const RHTBL: i32 = 44;
pub const RTEMP: i32 = 45;
pub const MAXREG: i32 = 45;
pub const BTREG: i32 = 50;

const HIREG: i32 = d.HIREG;
const LOREG: i32 = d.LOREG;
const FSREG: i32 = d.FSREG;
const CSREG: i32 = d.CSREG;
const CCREG: i32 = d.CCREG;

pub const RegStat = struct {
    regmap_entry: [HOST_REGS]i8,
    regmap: [HOST_REGS]i8,
    was32: u64,
    is32: u64,
    wasdirty: u64,
    dirty: u64,
    u: u64,
    uu: u64,
    wasconst: u32,
    isconst: u32,
    constmap: [HOST_REGS]u64,
};

pub var regs: [d.MAXBLOCK]RegStat = undefined;
pub var ccadj: [d.MAXBLOCK]i32 = undefined;
pub var using_tlb: bool = false;
pub var start: u32 = 0;
pub var source: [*]const u32 = undefined;

pub fn bit(register: i32) u64 {
    return @as(u64, 1) << @as(u6, @intCast(register));
}

pub fn test_bit(mask: u64, register: i32) bool {
    return ((mask >> @as(u6, @intCast(register))) & 1) != 0;
}

fn host_bit(hr: usize) u32 {
    return @as(u32, 1) << @as(u5, @intCast(hr));
}

pub fn is_jump(kind: u8) bool {
    return kind == d.UJUMP or kind == d.RJUMP or kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP;
}

pub fn clear_all_regs(regmap: *[HOST_REGS]i8) void {
    regmap.* = @splat(-1);
}

pub fn get_reg(regmap: *const [HOST_REGS]i8, r: i32) ?usize {
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and regmap[hr] == r) {
            return hr;
        }
    }
    return null;
}

pub fn dirty_reg(cur: *RegStat, reg: i32) void {
    if (reg == 0) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        if ((@as(i32, cur.regmap[hr]) & 63) == reg) {
            cur.dirty = cur.dirty | (@as(u64, 1) << @as(u6, @intCast(hr)));
        }
    }
}

pub fn flush_dirty_uppers(cur: *RegStat) void {
    for (0..HOST_REGS) |hr| {
        if (((cur.dirty >> @as(u6, @intCast(hr))) & 1) != 0) {
            const reg: i32 = cur.regmap[hr];
            if (reg >= 64 and test_bit(cur.is32, reg & 63)) {
                cur.regmap[hr] = -1;
            }
        }
    }
}

fn set_const(cur: *RegStat, reg: i32, value: u64) void {
    if (reg == 0) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        if (cur.regmap[hr] == reg) {
            cur.isconst = cur.isconst | host_bit(hr);
            cur.constmap[hr] = value;
        } else if ((@as(i32, cur.regmap[hr]) ^ 64) == reg) {
            cur.isconst = cur.isconst | host_bit(hr);
            cur.constmap[hr] = value >> 32;
        }
    }
}

pub fn clear_const(cur: *RegStat, reg: i32) void {
    if (reg == 0) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        if ((@as(i32, cur.regmap[hr]) & 63) == reg) {
            cur.isconst = cur.isconst & ~host_bit(hr);
        }
    }
}

fn is_const(cur: *const RegStat, reg: i32) bool {
    if (reg < 0) {
        return false;
    }
    if (reg == 0) {
        return true;
    }
    for (0..HOST_REGS) |hr| {
        if ((@as(i32, cur.regmap[hr]) & 63) == reg) {
            return (cur.isconst & host_bit(hr)) != 0;
        }
    }
    return false;
}

fn get_const(cur: *const RegStat, reg: i32) u64 {
    if (reg == 0) {
        return 0;
    }
    for (0..HOST_REGS) |hr| {
        if (cur.regmap[hr] == reg) {
            return cur.constmap[hr];
        }
    }
    @panic("unknown constant error");
}

fn window(i: usize) i32 {
    const slen: i32 = @intCast(d.slen);
    const at: i32 = @intCast(i);
    var j: i32 = 0;
    for (0..9) |_| {
        if (at + j >= slen) {
            return slen - at - 1;
        }
        const k: usize = @intCast(at + j);
        if (d.itype[k] == d.UJUMP or d.itype[k] == d.RJUMP or (source[k] >> 16) == 0x1000) {
            return j + 1;
        }
        j = j + 1;
    }
    return j;
}

const Soonest = [64]u8;

fn mark(hsn: *Soonest, register: u8, j: i32) void {
    if (register != 0) {
        hsn[register] = @intCast(j);
    }
}

fn lower(hsn: *Soonest, register: u8, limit: i32) void {
    if (register != 0 and hsn[register] > limit) {
        hsn[register] = @intCast(limit);
    }
}

fn in_block(address: u32) bool {
    return address >= start and address < start +% @as(u32, @intCast(d.slen)) *% 4;
}

fn follow_branch(hsn: *Soonest, i: usize, b: i32) void {
    const address = d.ba[i + @as(usize, @intCast(b))];
    if (!in_block(address)) {
        return;
    }
    const t: i32 = @intCast((address -% start) >> 2);
    const slen: i32 = @intCast(d.slen);
    var last: i32 = 7 - b;
    if (t + last >= slen) {
        last = slen - t - 1;
    }
    for (0..10) |offset| {
        const j = last - @as(i32, @intCast(offset));
        if (j < 0) {
            break;
        }
        const k: usize = @intCast(t + j);
        lower(hsn, d.rs1[k], j + b + 2);
        lower(hsn, d.rs2[k], j + b + 2);
    }
}

fn least_soon_needed(hsn: *Soonest, i: usize) void {
    var b: i32 = -1;
    const last = window(i);
    for (0..10) |offset| {
        const j = last - @as(i32, @intCast(offset));
        if (j < 0) {
            break;
        }
        const k = i + @as(usize, @intCast(j));
        mark(hsn, d.rs1[k], j);
        mark(hsn, d.rs2[k], j);
        mark(hsn, d.rt1[k], j);
        mark(hsn, d.rt2[k], j);
        if (d.itype[k] == d.STORE or d.itype[k] == d.STORELR) {
            hsn[d.rs1[k]] = @intCast(j);
            hsn[d.rs2[k]] = @intCast(j);
        }
        if (d.itype[k] == d.STORE or d.itype[k] == d.STORELR or (d.opcode[k] & 0x3b) == 0x39) {
            hsn[@intCast(INVCP)] = @intCast(j);
        }
        if (d.itype[k] == d.UJUMP or d.itype[k] == d.CJUMP or d.itype[k] == d.SJUMP or d.itype[k] == d.FJUMP) {
            hsn[d.CCREG] = @intCast(j);
            b = j;
        }
    }
    if (b >= 0) {
        follow_branch(hsn, i, b);
    }
    if (i > 0 and is_jump(d.itype[i - 1])) {
        lower(hsn, d.rs1[i - 1], 1);
        lower(hsn, d.rs2[i - 1], 1);
        hsn[d.CCREG] = 1;
        hsn[@intCast(RHASH)] = 1;
        hsn[@intCast(RHTBL)] = 1;
    }
    if (d.itype[i] == d.C1LS or d.itype[i] == d.LOADLR or d.opcode[i] == 0x2c or d.opcode[i] == 0x2d) {
        hsn[@intCast(FTEMP)] = 0;
    }
    if (d.itype[i] == d.LOAD or d.itype[i] == d.LOADLR or d.itype[i] == d.STORE or d.itype[i] == d.STORELR or d.itype[i] == d.C1LS) {
        hsn[@intCast(TLREG)] = 0;
    }
    if (d.itype[i] == d.UJUMP or d.itype[i] == d.RJUMP) {
        hsn[@intCast(RHASH)] = 0;
        hsn[@intCast(RHTBL)] = 0;
    }
}

fn needed_again(r: u8, i: usize) bool {
    const slen: i32 = @intCast(d.slen);
    const at: i32 = @intCast(i);
    var rn: i32 = 10;
    if (i > 0 and (d.itype[i - 1] == d.UJUMP or d.itype[i - 1] == d.RJUMP or (source[i - 1] >> 16) == 0x1000)) {
        if (d.ba[i - 1] < start or d.ba[i - 1] > start +% @as(u32, @intCast(d.slen)) *% 4 -% 4) {
            return false;
        }
    }
    var j: i32 = 0;
    for (0..9) |_| {
        if (at + j >= slen) {
            j = slen - at - 1;
            break;
        }
        const k: usize = @intCast(at + j);
        if (d.itype[k] == d.UJUMP or d.itype[k] == d.RJUMP or (source[k] >> 16) == 0x1000) {
            j = j + 1;
            break;
        }
        if (d.itype[k] == d.SYSCALL or (source[k] & 0xfc00003f) == 0x0d) {
            break;
        }
        j = j + 1;
    }
    const last = j;
    for (0..10) |offset| {
        const n = last - @as(i32, @intCast(offset));
        if (n < 1) {
            break;
        }
        const k: usize = @intCast(at + n);
        if (d.rs1[k] == r) {
            rn = n;
        }
        if (d.rs2[k] == r) {
            rn = n;
        }
        if (test_bit(liveness.unneeded_reg[k], r)) {
            rn = 10;
        }
    }
    return rn < 10;
}

fn loop_reg(i: usize, r: i32, hr: usize) usize {
    const at: i32 = @intCast(i);
    const j = window(i);
    var k: i32 = 0;
    if (i > 0) {
        const previous = d.itype[i - 1];
        if (previous == d.UJUMP or previous == d.CJUMP or previous == d.SJUMP or previous == d.FJUMP) {
            k = k - 1;
        }
    }
    for (0..11) |_| {
        if (k >= j) {
            break;
        }
        const n: usize = @intCast(at + k);
        if (r < 64 and test_bit(liveness.unneeded_reg[n], r)) {
            return hr;
        }
        if (r > 64 and test_bit(liveness.unneeded_reg_upper[n], r & 63)) {
            return hr;
        }
        const kind = d.itype[n];
        if (kind == d.UJUMP or kind == d.CJUMP or kind == d.SJUMP or kind == d.FJUMP) {
            if (d.ba[n] >= start and d.ba[n] < start +% @as(u32, @intCast(i)) *% 4) {
                const t: usize = (d.ba[n] -% start) >> 2;
                if (get_reg(&regs[t].regmap_entry, r)) |found| {
                    return found;
                }
            }
        }
        k = k + 1;
    }
    return hr;
}

fn assign(cur: *RegStat, hr: usize, value: i32) void {
    cur.regmap[hr] = @intCast(value);
    cur.dirty = cur.dirty & ~(@as(u64, 1) << @as(u6, @intCast(hr)));
    cur.isconst = cur.isconst & ~host_bit(hr);
}

fn unneeded(cur: *const RegStat, r: i32) bool {
    if (r < 64) {
        return test_bit(cur.u, r);
    }
    return test_bit(cur.uu, r & 63);
}

fn unneeded_before(i: usize, r: i32) bool {
    if (i == 0) {
        return true;
    }
    if (r < 64) {
        return test_bit(liveness.unneeded_reg[i - 1], r);
    }
    return test_bit(liveness.unneeded_reg_upper[i - 1], r & 63);
}

fn take_preferred(cur: *RegStat, preferred: usize, value: i32) bool {
    if (cur.regmap[preferred] == -1) {
        assign(cur, preferred, value);
        return true;
    }
    const r: i32 = cur.regmap[preferred];
    if (r >= 0 and unneeded(cur, r)) {
        assign(cur, preferred, value);
        return true;
    }
    return false;
}

fn take_free_range(cur: *RegStat, first: usize, end: usize, value: i32) bool {
    for (first..end) |hr| {
        if (cur.regmap[hr] == -1) {
            assign(cur, hr, value);
            return true;
        }
    }
    return false;
}

fn used_by_previous(i: usize, r: i32) bool {
    return r == d.rs1[i - 1] or r == d.rs2[i - 1] or r == d.rt1[i - 1] or r == d.rt2[i - 1];
}

fn take_free(cur: *RegStat, i: usize, value: i32) bool {
    if (i > 0) {
        for (0..HOST_REGS) |hr| {
            if (hr != EXCLUDED and cur.regmap[hr] == -1 and !used_by_previous(i, regs[i - 1].regmap[hr])) {
                assign(cur, hr, value);
                return true;
            }
        }
    }
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and cur.regmap[hr] == -1) {
            assign(cur, hr, value);
            return true;
        }
    }
    return false;
}

fn soonest_table(i: usize) Soonest {
    var hsn: Soonest = @splat(10);
    least_soon_needed(&hsn, i);
    if (i > 0) {
        if (d.bt[i] != 0 and hsn[d.CCREG] > 2) {
            hsn[d.CCREG] = 2;
        }
        if (i > 1 and hsn[d.CCREG] > 2 and is_jump(d.itype[i - 2])) {
            hsn[d.CCREG] = 2;
        }
    }
    return hsn;
}

fn evict_matching(cur: *RegStat, wanted: i32, value: i32, hsn: *const Soonest, guard: ?i32) bool {
    for (0..HOST_REGS) |hr| {
        var allowed = true;
        if (guard) |j| {
            allowed = hr != HOST_CCREG or j < hsn[d.CCREG];
        }
        if (allowed and cur.regmap[hr] == wanted) {
            assign(cur, hr, value);
            return true;
        }
    }
    return false;
}

fn evict_any(cur: *RegStat, value: i32, hsn: *const Soonest) bool {
    for (0..11) |step| {
        const j: u8 = @intCast(10 - step);
        var r: i32 = 1;
        for (0..MAXREG) |_| {
            if (hsn[@intCast(r)] == j) {
                if (evict_matching(cur, r + 64, value, hsn, null)) {
                    return true;
                }
                if (evict_matching(cur, r, value, hsn, null)) {
                    return true;
                }
            }
            r = r + 1;
        }
    }
    return false;
}

fn evict(cur: *RegStat, i: usize, preferred: usize, value: i32) void {
    const hsn = soonest_table(i);
    if (i > 0) {
        for (0..8) |step| {
            const j: i32 = 10 - @as(i32, @intCast(step));
            const held: i32 = @as(i32, cur.regmap[preferred]) & 63;
            if (hsn[@intCast(held)] == j) {
                for (0..HOST_REGS) |hr| {
                    if ((@as(i32, cur.regmap[hr]) & 63) == held) {
                        cur.regmap[hr] = -1;
                        cur.dirty = cur.dirty & ~(@as(u64, 1) << @as(u6, @intCast(hr)));
                        cur.isconst = cur.isconst & ~host_bit(hr);
                    }
                }
                cur.regmap[preferred] = @intCast(value);
                return;
            }
            var r: i32 = 1;
            for (0..MAXREG) |_| {
                if (hsn[@intCast(r)] == j and !used_by_previous(i, r)) {
                    if (evict_matching(cur, r + 64, value, &hsn, j)) {
                        return;
                    }
                    if (evict_matching(cur, r, value, &hsn, j)) {
                        return;
                    }
                }
                r = r + 1;
            }
        }
    }
    if (!evict_any(cur, value, &hsn)) {
        @panic("register allocation error");
    }
}

pub fn alloc_reg(cur: *RegStat, i: usize, reg: i32) void {
    const base: i32 = (reg & 3) + @as(i32, @intFromBool(reg > 28)) * 4 - @as(i32, @intFromBool(reg == 32)) + (@as(i32, HOST_CCREG) - 4) * @as(i32, @intFromBool(reg == 36)) - @as(i32, @intFromBool(reg == 40)) - @as(i32, @intFromBool(reg == 44));

    if (test_bit(cur.u, reg)) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        if (cur.regmap[hr] == reg) {
            return;
        }
    }
    const preferred = loop_reg(i, reg, @intCast(base));

    if (take_preferred(cur, preferred, reg)) {
        return;
    }
    if (take_free_range(cur, 0, 4, reg)) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        const r: i32 = cur.regmap[hr];
        if (r >= 0 and unneeded(cur, r) and unneeded_before(i, r)) {
            cur.regmap[hr] = -1;
            break;
        }
    }
    if (take_free(cur, i, reg)) {
        return;
    }
    evict(cur, i, preferred, reg);
}

pub fn alloc_reg64(cur: *RegStat, i: usize, reg: i32) void {
    const base: i32 = 5 + @rem(reg, 3);

    alloc_reg(cur, i, reg);

    if (test_bit(cur.uu, reg)) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        if (cur.regmap[hr] == reg + 64) {
            return;
        }
    }
    const preferred = loop_reg(i, reg, @intCast(base));

    if (take_preferred(cur, preferred, reg | 64)) {
        return;
    }
    if (take_free_range(cur, 5, 8, reg | 64)) {
        return;
    }
    for (0..HOST_REGS) |step| {
        const hr = HOST_REGS - 1 - step;
        const r: i32 = cur.regmap[hr];
        if (r >= 0 and unneeded(cur, r)) {
            cur.regmap[hr] = -1;
            break;
        }
    }
    if (take_free(cur, i, reg | 64)) {
        return;
    }
    evict(cur, i, preferred, reg | 64);
}

pub fn alloc_reg_temp(cur: *RegStat, i: usize, reg: i32) void {
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and cur.regmap[hr] == reg) {
            return;
        }
    }
    for (0..HOST_REGS) |step| {
        const hr = HOST_REGS - 1 - step;
        if (hr != EXCLUDED and cur.regmap[hr] == -1) {
            assign(cur, hr, reg);
            return;
        }
    }
    for (0..HOST_REGS) |step| {
        const hr = HOST_REGS - 1 - step;
        const r: i32 = cur.regmap[hr];
        if (r >= 0 and unneeded(cur, r) and unneeded_before(i, r)) {
            assign(cur, hr, reg);
            return;
        }
    }
    const hsn = soonest_table(i);
    if (i > 0) {
        for (0..8) |step| {
            const j: i32 = 10 - @as(i32, @intCast(step));
            var r: i32 = 1;
            for (0..MAXREG) |_| {
                if (hsn[@intCast(r)] == j and !used_by_previous(i, r)) {
                    if (evict_matching(cur, r + 64, reg, &hsn, 2)) {
                        return;
                    }
                    if (evict_matching(cur, r, reg, &hsn, 2)) {
                        return;
                    }
                }
                r = r + 1;
            }
        }
    }
    if (!evict_any(cur, reg, &hsn)) {
        @panic("temporary register allocation error");
    }
}

fn alloc_x64_reg(cur: *RegStat, reg: i32, hr: usize) void {
    var dirty: u64 = 0;
    for (0..HOST_REGS) |n| {
        if (n != EXCLUDED and cur.regmap[n] == reg) {
            dirty = (cur.dirty >> @as(u6, @intCast(n))) & 1;
            cur.regmap[n] = -1;
        }
    }
    assign(cur, hr, reg);
    cur.dirty = cur.dirty | (dirty << @as(u6, @intCast(hr)));
}

pub fn alloc_cc(cur: *RegStat) void {
    alloc_x64_reg(cur, CCREG, HOST_CCREG);
}

fn alloc_all(cur: *RegStat, i: usize) void {
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const r: i32 = @as(i32, cur.regmap[hr]) & 63;
        if (r != d.rs1[i] and r != d.rs2[i] and r != d.rt1[i] and r != d.rt2[i]) {
            cur.regmap[hr] = -1;
            cur.dirty = cur.dirty & ~(@as(u64, 1) << @as(u6, @intCast(hr)));
        }
        if ((@as(i32, cur.regmap[hr]) & 63) == 0) {
            cur.regmap[hr] = -1;
            cur.dirty = cur.dirty & ~(@as(u64, 1) << @as(u6, @intCast(hr)));
        }
    }
}

fn set_32(cur: *RegStat, reg: i32) void {
    cur.is32 = cur.is32 | bit(reg);
}

fn set_64(cur: *RegStat, reg: i32) void {
    cur.is32 = cur.is32 & ~bit(reg);
}

fn mov_alloc(cur: *RegStat, i: usize) void {
    if (!test_bit(cur.is32, d.rs1[i])) {
        alloc_reg64(cur, i, d.rt1[i]);
        set_64(cur, d.rt1[i]);
    } else {
        alloc_reg(cur, i, d.rt1[i]);
        set_32(cur, d.rt1[i]);
    }
    clear_const(cur, d.rs1[i]);
    clear_const(cur, d.rt1[i]);
    dirty_reg(cur, d.rt1[i]);
}

fn shiftimm_alloc(cur: *RegStat, i: usize) void {
    const rs = d.rs1[i];
    const rt = d.rt1[i];
    const op2 = d.opcode2[i];
    clear_const(cur, rs);
    clear_const(cur, rt);
    if (rt == 0) {
        return;
    }
    if (op2 <= 0x3) {
        if (rs != 0 and needed_again(rs, i)) {
            alloc_reg(cur, i, rs);
        } else {
            d.lt1[i] = rs;
        }
        alloc_reg(cur, i, rt);
        set_32(cur, rt);
        dirty_reg(cur, rt);
    }
    if (op2 >= 0x38 and op2 <= 0x3b) {
        if (rs != 0) {
            alloc_reg64(cur, i, rs);
        }
        alloc_reg64(cur, i, rt);
        set_64(cur, rt);
        dirty_reg(cur, rt);
    }
    if (op2 == 0x3c) {
        if (rs != 0) {
            alloc_reg(cur, i, rs);
        }
        alloc_reg64(cur, i, rt);
        set_64(cur, rt);
        dirty_reg(cur, rt);
    }
    if (op2 == 0x3e) {
        alloc_reg64(cur, i, rs);
        if (d.imm[i] == 32) {
            alloc_reg64(cur, i, rt);
            set_64(cur, rt);
        } else {
            alloc_reg(cur, i, rt);
            set_32(cur, rt);
        }
        dirty_reg(cur, rt);
    }
    if (op2 == 0x3f) {
        alloc_reg64(cur, i, rs);
        alloc_reg(cur, i, rt);
        set_32(cur, rt);
        dirty_reg(cur, rt);
    }
}

fn temporary(cur: *RegStat, i: usize) void {
    alloc_reg_temp(cur, i, -1);
    d.minimum_free_regs[i] = 1;
}

fn shift_alloc(cur: *RegStat, i: usize) void {
    const rs = d.rs1[i];
    const amount = d.rs2[i];
    const rt = d.rt1[i];
    if (rt == 0) {
        return;
    }
    if (d.opcode2[i] <= 0x07) {
        if (rs != 0) {
            alloc_reg(cur, i, rs);
        }
        if (amount != 0) {
            alloc_reg(cur, i, amount);
        }
        alloc_reg(cur, i, rt);
        if (rt == amount) {
            temporary(cur, i);
        }
        set_32(cur, rt);
    } else {
        if (rs != 0) {
            alloc_reg64(cur, i, rs);
        }
        if (amount != 0) {
            alloc_reg(cur, i, amount);
        }
        alloc_reg64(cur, i, rt);
        set_64(cur, rt);
        if (d.opcode2[i] == 0x16 or d.opcode2[i] == 0x17) {
            temporary(cur, i);
        }
    }
    clear_const(cur, rs);
    clear_const(cur, amount);
    clear_const(cur, rt);
    dirty_reg(cur, rt);
}

fn both_32(cur: *const RegStat, a: u8, b: u8) bool {
    return test_bit(cur.is32, a) and test_bit(cur.is32, b);
}

fn alloc_sources(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    if (a != 0 and b != 0) {
        alloc_reg(cur, i, a);
        alloc_reg(cur, i, b);
    } else {
        if (a != 0 and needed_again(a, i)) {
            alloc_reg(cur, i, a);
        }
        if (b != 0 and needed_again(b, i)) {
            alloc_reg(cur, i, b);
        }
    }
}

fn logic_alloc(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    const rt = d.rt1[i];
    alloc_sources(cur, i);
    alloc_reg(cur, i, rt);
    if (!both_32(cur, a, b)) {
        if (!test_bit(cur.uu, rt)) {
            alloc_reg64(cur, i, rt);
        }
        if (get_reg(&cur.regmap, @as(i32, rt) | 64) != null) {
            if (a != 0 and b != 0) {
                alloc_reg64(cur, i, a);
                alloc_reg64(cur, i, b);
            }
        }
        set_64(cur, rt);
    } else {
        set_32(cur, rt);
    }
}

fn upper_needed(cur: *const RegStat, rt: u8) bool {
    return !test_bit(cur.uu, rt) or get_reg(&cur.regmap, @as(i32, rt) | 64) != null;
}

fn double_move_alloc(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    const rt = d.rt1[i];
    alloc_reg(cur, i, rt);
    if (!upper_needed(cur, rt)) {
        return;
    }
    if (a != 0 and !test_bit(cur.is32, a)) {
        if (get_reg(&cur.regmap, a) != null) {
            alloc_reg64(cur, i, a);
        }
        alloc_reg64(cur, i, rt);
    } else if (b != 0 and !test_bit(cur.is32, b)) {
        if (get_reg(&cur.regmap, b) != null) {
            alloc_reg64(cur, i, b);
        }
        alloc_reg64(cur, i, rt);
    }
    if (d.opcode2[i] >= 0x2e and b != 0) {
        if (get_reg(&cur.regmap, b) != null) {
            alloc_reg64(cur, i, b);
        }
        alloc_reg64(cur, i, rt);
    }
}

fn double_alloc(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    const rt = d.rt1[i];
    if (a != 0 and b != 0) {
        if (upper_needed(cur, rt)) {
            alloc_reg64(cur, i, a);
            alloc_reg64(cur, i, b);
            alloc_reg64(cur, i, rt);
        } else {
            alloc_reg(cur, i, a);
            alloc_reg(cur, i, b);
            alloc_reg(cur, i, rt);
        }
        set_64(cur, rt);
        return;
    }
    double_move_alloc(cur, i);
    if (a != 0) {
        set_64(cur, rt);
        if (test_bit(cur.is32, a)) {
            set_32(cur, rt);
        }
    } else if (b != 0) {
        set_64(cur, rt);
        if (test_bit(cur.is32, b)) {
            set_32(cur, rt);
        }
    } else {
        set_32(cur, rt);
    }
}

fn alu_alloc(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    const rt = d.rt1[i];
    const op2 = d.opcode2[i];
    if (op2 >= 0x20 and op2 <= 0x23) {
        if (rt != 0) {
            alloc_sources(cur, i);
            alloc_reg(cur, i, rt);
        }
        set_32(cur, rt);
    }
    if (op2 == 0x2a or op2 == 0x2b) {
        if (rt != 0) {
            if (!both_32(cur, a, b)) {
                alloc_reg64(cur, i, a);
                alloc_reg64(cur, i, b);
                alloc_reg(cur, i, rt);
            } else {
                alloc_reg(cur, i, a);
                alloc_reg(cur, i, b);
                alloc_reg(cur, i, rt);
            }
        }
        set_32(cur, rt);
    }
    if (op2 >= 0x24 and op2 <= 0x27 and rt != 0) {
        logic_alloc(cur, i);
    }
    if (op2 >= 0x2c and op2 <= 0x2f and rt != 0) {
        double_alloc(cur, i);
    }
    clear_const(cur, a);
    clear_const(cur, b);
    clear_const(cur, rt);
    dirty_reg(cur, rt);
}

fn low_word(value: u64) i32 {
    return @bitCast(@as(u32, @truncate(value)));
}

fn extend(value: i32) u64 {
    return @bitCast(@as(i64, value));
}

fn immediate_alloc(cur: *RegStat, i: usize) void {
    const rs = d.rs1[i];
    const rt = d.rt1[i];
    const op = d.opcode[i];
    if (op == 0x18 or op == 0x19) {
        set_64(cur, rt);
        if (upper_needed(cur, rt)) {
            alloc_reg64(cur, i, rt);
            alloc_reg64(cur, i, rs);
        }
        clear_const(cur, rs);
        clear_const(cur, rt);
    } else if (op == 0x0a or op == 0x0b) {
        if (!test_bit(cur.is32, rs)) {
            alloc_reg64(cur, i, rs);
        }
        set_32(cur, rt);
        clear_const(cur, rs);
        clear_const(cur, rt);
    } else if (op >= 0x0c and op <= 0x0e) {
        if (!test_bit(cur.is32, rs) and op > 0x0c) {
            if (rs != rt) {
                if (needed_again(rs, i)) {
                    alloc_reg64(cur, i, rs);
                }
                alloc_reg64(cur, i, rt);
                set_64(cur, rt);
            }
        } else {
            set_32(cur, rt);
        }
        if (is_const(cur, rs)) {
            const v = low_word(get_const(cur, rs));
            if (op == 0x0c) {
                set_const(cur, rt, extend(v & d.imm[i]));
            }
            if (op == 0x0d) {
                set_const(cur, rt, extend(v | d.imm[i]));
            }
            if (op == 0x0e) {
                set_const(cur, rt, extend(v ^ d.imm[i]));
            }
        } else {
            clear_const(cur, rt);
        }
    } else if (op == 0x08 or op == 0x09) {
        if (is_const(cur, rs)) {
            const v = low_word(get_const(cur, rs));
            set_const(cur, rt, extend(v +% d.imm[i]));
        } else {
            clear_const(cur, rt);
        }
        set_32(cur, rt);
    } else {
        const half: i16 = @truncate(d.imm[i]);
        set_const(cur, rt, @bitCast(@as(i64, half) << 16));
        set_32(cur, rt);
    }
    dirty_reg(cur, rt);
}

fn imm16_alloc(cur: *RegStat, i: usize) void {
    const rs = d.rs1[i];
    if (rs != 0 and needed_again(rs, i)) {
        alloc_reg(cur, i, rs);
    } else {
        d.lt1[i] = rs;
    }
    if (d.rt1[i] != 0) {
        alloc_reg(cur, i, d.rt1[i]);
    }
    immediate_alloc(cur, i);
}

fn load_temporaries(cur: *RegStat, i: usize) void {
    if (using_tlb) {
        alloc_reg(cur, i, TLREG);
    }
    temporary(cur, i);
}

fn load_alloc(cur: *RegStat, i: usize) void {
    const rs = d.rs1[i];
    const rt = d.rt1[i];
    const op = d.opcode[i];
    clear_const(cur, rt);
    if (rs == 0) {
        cur.u = cur.u & ~@as(u64, 1);
    }
    if (needed_again(rs, i)) {
        alloc_reg(cur, i, rs);
    }
    if (rt != 0 and !test_bit(cur.u, rt)) {
        alloc_reg(cur, i, rt);
        if (op == 0x27 or op == 0x37 or op == 0x1A or op == 0x1B) {
            set_64(cur, rt);
            if (op == 0x27) {
                cur.uu = cur.uu & ~bit(rt);
            }
            alloc_reg64(cur, i, rt);
        } else {
            set_32(cur, rt);
        }
        dirty_reg(cur, rt);
        if (op == 0x22 or op == 0x26) {
            alloc_reg(cur, i, FTEMP);
        } else if (op == 0x1A or op == 0x1B) {
            alloc_reg64(cur, i, FTEMP);
        }
    } else {
        if (op == 0x22 or op == 0x26) {
            alloc_reg(cur, i, FTEMP);
        }
        if (op == 0x1A or op == 0x1B) {
            alloc_reg64(cur, i, FTEMP);
        }
    }
    load_temporaries(cur, i);
}

fn store_alloc(cur: *RegStat, i: usize) void {
    const value = d.rs2[i];
    const op = d.opcode[i];
    clear_const(cur, value);
    if (value == 0) {
        cur.u = cur.u & ~@as(u64, 1);
    }
    if (needed_again(d.rs1[i], i)) {
        alloc_reg(cur, i, d.rs1[i]);
    }
    alloc_reg(cur, i, value);
    if (op == 0x2c or op == 0x2d or op == 0x3f) {
        alloc_reg64(cur, i, value);
        if (value != 0) {
            alloc_reg(cur, i, FTEMP);
        }
    }
    if (using_tlb) {
        alloc_reg(cur, i, TLREG);
    } else {
        alloc_reg(cur, i, INVCP);
    }
    if (op == 0x2c or op == 0x2d) {
        alloc_reg(cur, i, FTEMP);
    }
    temporary(cur, i);
}

fn c1ls_alloc(cur: *RegStat, i: usize) void {
    const op = d.opcode[i];
    clear_const(cur, d.rt1[i]);
    if (needed_again(d.rs1[i], i)) {
        alloc_reg(cur, i, d.rs1[i]);
    }
    alloc_reg(cur, i, CSREG);
    alloc_reg(cur, i, FTEMP);
    if (op == 0x35 or op == 0x3d) {
        alloc_reg64(cur, i, FTEMP);
    }
    if (using_tlb) {
        alloc_reg(cur, i, TLREG);
    } else if ((op & 0x3b) == 0x39) {
        alloc_reg(cur, i, INVCP);
    }
    temporary(cur, i);
}

fn multdiv_alloc(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    clear_const(cur, a);
    clear_const(cur, b);
    if (a != 0 and b != 0) {
        if ((d.opcode2[i] & 4) == 0) {
            cur.u = cur.u & ~bit(HIREG);
            cur.u = cur.u & ~bit(LOREG);
            alloc_x64_reg(cur, HIREG, EDX);
            alloc_x64_reg(cur, LOREG, EAX);
            alloc_reg(cur, i, a);
            alloc_reg(cur, i, b);
            set_32(cur, HIREG);
            set_32(cur, LOREG);
        } else {
            if (test_bit(cur.u, LOREG) or test_bit(cur.uu, LOREG)) {
                alloc_reg64(cur, i, HIREG);
            } else {
                alloc_reg(cur, i, HIREG);
            }
            alloc_reg64(cur, i, LOREG);
            alloc_reg64(cur, i, a);
            alloc_reg64(cur, i, b);
            set_64(cur, HIREG);
            set_64(cur, LOREG);
        }
    } else {
        alloc_reg(cur, i, HIREG);
        alloc_reg(cur, i, LOREG);
        set_32(cur, HIREG);
        set_32(cur, LOREG);
    }
    dirty_reg(cur, HIREG);
    dirty_reg(cur, LOREG);
}

fn cop0_alloc(cur: *RegStat, i: usize) void {
    if (d.opcode2[i] == 0) {
        const rt = d.rt1[i];
        if (rt != 0) {
            clear_const(cur, rt);
            alloc_reg(cur, i, rt);
            set_32(cur, rt);
            dirty_reg(cur, rt);
        }
    } else if (d.opcode2[i] == 4) {
        const rs = d.rs1[i];
        if (rs != 0) {
            clear_const(cur, rs);
            alloc_reg(cur, i, rs);
        } else {
            cur.u = cur.u & ~@as(u64, 1);
            alloc_reg(cur, i, 0);
        }
    } else if ((source[i] & 0x3f) == 0x18) {
        alloc_all(cur, i);
        d.minimum_free_regs[i] = HOST_REGS;
    }
}

fn cop1_alloc(cur: *RegStat, i: usize) void {
    const op2 = d.opcode2[i];
    alloc_reg(cur, i, CSREG);
    if (op2 < 3) {
        const rt = d.rt1[i];
        clear_const(cur, rt);
        if (op2 == 1) {
            alloc_reg64(cur, i, rt);
            set_64(cur, rt);
        } else {
            alloc_reg(cur, i, rt);
            set_32(cur, rt);
        }
        dirty_reg(cur, rt);
        alloc_reg_temp(cur, i, -1);
    } else if (op2 > 3) {
        const rs = d.rs1[i];
        if (rs != 0) {
            clear_const(cur, rs);
            if (op2 == 5) {
                alloc_reg64(cur, i, rs);
            } else {
                alloc_reg(cur, i, rs);
            }
            alloc_reg_temp(cur, i, -1);
        } else {
            cur.u = cur.u & ~@as(u64, 1);
            alloc_reg(cur, i, 0);
            alloc_reg_temp(cur, i, -1);
        }
    }
    d.minimum_free_regs[i] = 1;
}

fn float_alloc(cur: *RegStat, i: usize) void {
    alloc_reg(cur, i, CSREG);
    temporary(cur, i);
}

fn fcomp_alloc(cur: *RegStat, i: usize) void {
    alloc_reg(cur, i, CSREG);
    alloc_reg(cur, i, FSREG);
    dirty_reg(cur, FSREG);
    temporary(cur, i);
}

fn syscall_alloc(cur: *RegStat, i: usize) void {
    alloc_cc(cur);
    dirty_reg(cur, CCREG);
    alloc_all(cur, i);
    d.minimum_free_regs[i] = HOST_REGS;
    cur.isconst = 0;
}

pub fn plain_alloc(cur: *RegStat, i: usize) void {
    switch (d.itype[i]) {
        d.IMM16 => imm16_alloc(cur, i),
        d.LOAD, d.LOADLR => load_alloc(cur, i),
        d.STORE, d.STORELR => store_alloc(cur, i),
        d.ALU => alu_alloc(cur, i),
        d.SHIFT => shift_alloc(cur, i),
        d.MULTDIV => multdiv_alloc(cur, i),
        d.SHIFTIMM => shiftimm_alloc(cur, i),
        d.MOV => mov_alloc(cur, i),
        d.COP0 => cop0_alloc(cur, i),
        d.COP1 => cop1_alloc(cur, i),
        d.C1LS => c1ls_alloc(cur, i),
        d.FCONV, d.FLOAT => float_alloc(cur, i),
        d.FCOMP => fcomp_alloc(cur, i),
        else => {},
    }
}

pub fn delayslot_alloc(cur: *RegStat, i: usize) void {
    switch (d.itype[i]) {
        d.UJUMP, d.CJUMP, d.SJUMP, d.RJUMP, d.FJUMP, d.SYSCALL, d.SPAN => {
            d.stop_after_jal = true;
            if (i > 0) {
                ccadj[i - 1] = ccadj[i - 1] + 1;
            }
        },
        else => plain_alloc(cur, i),
    }
}

fn pagespan_alloc(cur: *RegStat, i: usize) void {
    const a = d.rs1[i];
    const b = d.rs2[i];
    const op = d.opcode[i];
    cur.isconst = 0;
    cur.wasconst = 0;
    regs[i].wasconst = 0;
    d.minimum_free_regs[i] = HOST_REGS;
    alloc_all(cur, i);
    alloc_cc(cur);
    dirty_reg(cur, CCREG);
    if (op == 3) {
        alloc_reg(cur, i, 31);
        dirty_reg(cur, 31);
    }
    if (op == 0 and (d.opcode2[i] & 0x3E) == 8) {
        alloc_reg(cur, i, a);
        if (d.rt1[i] != 0) {
            alloc_reg(cur, i, d.rt1[i]);
            dirty_reg(cur, d.rt1[i]);
        }
    }
    if ((op & 0x2E) == 4) {
        if (a != 0) {
            alloc_reg(cur, i, a);
        }
        if (b != 0) {
            alloc_reg(cur, i, b);
        }
        if (!both_32(cur, a, b)) {
            if (a != 0) {
                alloc_reg64(cur, i, a);
            }
            if (b != 0) {
                alloc_reg64(cur, i, b);
            }
        }
    } else if ((op & 0x2E) == 6) {
        if (a != 0) {
            alloc_reg(cur, i, a);
        }
        if (!test_bit(cur.is32, a) and a != 0) {
            alloc_reg64(cur, i, a);
        }
    } else if (op == 0x11) {
        alloc_reg(cur, i, FSREG);
        alloc_reg(cur, i, CSREG);
    }
}

pub fn instruction_alloc(cur: *RegStat, i: usize) void {
    switch (d.itype[i]) {
        d.SYSCALL => syscall_alloc(cur, i),
        d.SPAN => pagespan_alloc(cur, i),
        else => plain_alloc(cur, i),
    }
}
