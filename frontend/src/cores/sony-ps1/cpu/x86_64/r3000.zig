const bus = @import("../../bus.zig");
const events = @import("../../events.zig");
const gte = @import("gte.zig");

const EXCEPTION_INT: u32 = 0;
const EXCEPTION_ADEL: u32 = 4;
const EXCEPTION_ADES: u32 = 5;
const EXCEPTION_SYSCALL: u32 = 8;
const EXCEPTION_BP: u32 = 9;
const EXCEPTION_RI: u32 = 10;
const EXCEPTION_COPU: u32 = 11;
const EXCEPTION_OV: u32 = 12;

const BPC = 3;
const BDA = 5;
const TAR = 6;
const DCIC = 7;
const BADA = 8;
const BDAM = 9;
const BPCM = 11;
const SR = 12;
const CAUSE = 13;
const EPC = 14;
const PRID = 15;

const BIU_ICACHE: u32 = 0x800;
const NO_LOAD: u32 = 0x22;

const address_mask = [8]u32{ 0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff, 0x7fffffff, 0x1fffffff, 0xffffffff, 0xffffffff };

pub var gpr: [35]u32 = @splat(0);
var lo: u32 = 0;
var hi: u32 = 0;
pub var pc: u32 = 0;
var new_pc: u32 = 0;
var delay_slot: u32 = 0;
var ld_which: u32 = NO_LOAD;
var ld_value: u32 = 0;
var ld_absorb: u32 = 0;
var read_absorb: [35]u8 = @splat(0);
var absorb_which: u32 = 0;
var read_fudge: u32 = 0;
pub var next_event_ts: i32 = 0;
var timestamp: i32 = 0;
var gte_done: i32 = 0;
var muldiv_done: i32 = 0;
var ip_cache: u32 = 0;
var halted = false;
var biu: u32 = 0;
var cp0: [32]u32 = @splat(0);
var icache_tag: [1024]u32 = @splat(0);
var icache_data: [1024]u32 = @splat(0);
pub var scratch: [1024]u8 = @splat(0);
pub var last_check_ts: i32 = 0;

fn recalc_interrupt() void {
    ip_cache = 0;
    if ((cp0[SR] & cp0[CAUSE] & 0xff00) != 0 and cp0[SR] & 1 != 0) {
        ip_cache = 0x80;
    }
    if (halted) {
        ip_cache = 0x80;
    }
}

pub fn power() void {
    gpr = @splat(0);
    cp0 = @splat(0);
    lo = 0;
    hi = 0;
    gte_done = 0;
    muldiv_done = 0;
    pc = 0xbfc00000;
    new_pc = pc +% 4;
    delay_slot = 0;
    ld_which = NO_LOAD;
    ld_value = 0;
    ld_absorb = 0;
    read_absorb = @splat(0);
    absorb_which = 0;
    read_fudge = 0;
    halted = false;
    next_event_ts = 0;
    last_check_ts = 0;
    cp0[SR] = (1 << 22) | (1 << 21);
    cp0[PRID] = 0x2;
    recalc_interrupt();
    biu = 0;
    scratch = @splat(0);
    for (0..1024) |i| {
        icache_tag[i] = 0x2 | 0x1;
        icache_data[i] = 0;
    }
    gte.power();
}

pub fn set_biu(value: u32) void {
    const old = biu;
    biu = value & ~@as(u32, 0x440);
    if ((biu ^ old) & BIU_ICACHE != 0) {
        for (&icache_tag) |*tag| {
            tag.* = if (biu & BIU_ICACHE != 0) tag.* & ~@as(u32, 1) else tag.* | 1;
        }
    }
}

pub fn get_biu() u32 {
    return biu;
}

pub fn assert_irq(which: u5, asserted: bool) void {
    const bit = @as(u32, 1) << (10 + which);
    cp0[CAUSE] = cp0[CAUSE] & ~bit;
    if (asserted) {
        cp0[CAUSE] = cp0[CAUSE] | bit;
    }
    recalc_interrupt();
}

pub fn set_halt(status: bool) void {
    halted = status;
    recalc_interrupt();
}

fn exception(code: u32, at: u32, next: u32, instr: u32) u32 {
    var handler: u32 = 0x80000080;
    if (cp0[SR] & (1 << 22) != 0) {
        handler = 0xbfc00180;
    }
    cp0[EPC] = at;
    if (delay_slot & 2 != 0) {
        cp0[EPC] = cp0[EPC] -% 4;
        cp0[TAR] = next;
    }
    cp0[SR] = (cp0[SR] & ~@as(u32, 0x3f)) | ((cp0[SR] << 2) & 0x3f);
    cp0[CAUSE] = cp0[CAUSE] & 0x0000ff00;
    cp0[CAUSE] = cp0[CAUSE] | (code << 2) | (delay_slot << 30) | ((instr << 2) & (0x3 << 28));
    recalc_interrupt();
    delay_slot = 0;
    return handler;
}

fn raise(code: u32, instr: u32) void {
    new_pc = exception(code, pc, new_pc, instr);
}

fn address_error(code: u32, address: u32, instr: u32) void {
    cp0[BADA] = address;
    raise(code, instr);
}

fn fetch(address: u32) u32 {
    const slot = (address & 0xffc) >> 2;
    if (icache_tag[slot] == address) {
        return icache_data[slot];
    }
    read_absorb[absorb_which] = 0;
    absorb_which = 0;
    if (address >= 0xa0000000 or biu & BIU_ICACHE == 0) {
        timestamp = timestamp + 4;
        return bus.code(address);
    }
    const line = (address & 0xff0) >> 2;
    const base = address & 0xfffffff0;
    for (0..4) |i| {
        icache_tag[line + i] = base | @as(u32, @intCast(i * 4)) | 0x2;
    }
    timestamp = timestamp + 3;
    for ((address & 0xc) >> 2..4) |i| {
        const offset: u32 = @intCast(i * 4);
        timestamp = timestamp + 1;
        icache_tag[line + i] = icache_tag[line + i] & ~@as(u32, 0x2);
        icache_data[line + i] = bus.code(base + offset);
    }
    return icache_data[slot];
}

fn scratch_read(address: u32, count: u32) u32 {
    var value: u32 = 0;
    for (0..count) |i| {
        value = value | (@as(u32, scratch[(address + i) & 0x3ff]) << @intCast(i * 8));
    }
    return value;
}

fn scratch_write(address: u32, value: u32, count: u32) void {
    for (0..count) |i| {
        scratch[(address + i) & 0x3ff] = @truncate(value >> @intCast(i * 8));
    }
}

fn load(address: u32, size: u32, coprocessor: bool) u32 {
    read_absorb[absorb_which] = 0;
    absorb_which = 0;
    const physical = address & address_mask[address >> 29];
    if (physical >= 0x1f800000 and physical <= 0x1f8003ff) {
        ld_absorb = 0;
        return scratch_read(physical, size);
    }
    timestamp = timestamp + @as(i32, @intCast((read_fudge >> 4) & 2));
    var after = timestamp;
    const value = bus.read(&after, physical, size);
    after = after + @as(i32, if (coprocessor) 1 else 2);
    ld_absorb = @intCast(after - timestamp);
    timestamp = after;
    return value;
}

fn isolated_write(address: u32, value: u32) void {
    if (biu & BIU_ICACHE == 0) {
        return;
    }
    if (biu & 0x7 != 0) {
        var valid: u32 = 0;
        if (biu & 0x4 != 0) {
            valid = (value << @intCast((address & 3) * 8)) & 0x0f;
        }
        const line = (address & 0xff0) >> 2;
        for (0..4) |i| {
            const missing: u32 = if (valid & (@as(u32, 1) << @intCast(i)) != 0) 0 else 2;
            icache_tag[line + i] = missing | (address & 0xfffffff0) | @as(u32, @intCast(i << 2));
        }
    } else {
        icache_data[(address & 0xffc) >> 2] = value << @intCast((address & 3) * 8);
    }
}

fn store(address: u32, value: u32, size: u32) void {
    if (cp0[SR] & 0x10000 == 0) {
        const physical = address & address_mask[address >> 29];
        if (physical >= 0x1f800000 and physical <= 0x1f8003ff) {
            scratch_write(physical, value, size);
            return;
        }
        bus.write(timestamp, physical, value, size);
        return;
    }
    isolated_write(address, value);
    if (biu & 0x081 == 0x080) {
        scratch_write(address, value, size);
    }
}

fn commit_load() void {
    gpr[ld_which] = ld_value;
    read_absorb[ld_which] = @truncate(ld_absorb);
    read_fudge = ld_which;
    absorb_which = absorb_which | (ld_which & 0x1f);
    ld_which = NO_LOAD;
}

fn depend(first: u32, second: u32, third: u32) void {
    const back = read_absorb[0];
    read_absorb[first] = 0;
    read_absorb[second] = 0;
    read_absorb[third] = 0;
    read_absorb[0] = back;
}

fn delayed(register: u32) void {
    if (ld_which == register) {
        ld_which = 0;
    }
    commit_load();
    ld_which = register;
}

fn branch(taken: bool, offset: u32, mask: u32, link: u32) void {
    pc = new_pc;
    new_pc = new_pc +% 4;
    delay_slot = 2;
    gpr[link] = new_pc;
    if (taken) {
        new_pc = ((new_pc -% 4) & mask) +% offset;
        delay_slot = 3;
    }
}

fn jump(taken: bool, offset: u32, mask: u32) void {
    pc = new_pc;
    new_pc = new_pc +% 4;
    delay_slot = 2;
    if (taken) {
        new_pc = ((new_pc -% 4) & mask) +% offset;
        delay_slot = 3;
    }
}

fn wait_muldiv() void {
    if (timestamp >= muldiv_done) {
        return;
    }
    if (timestamp == muldiv_done - 1) {
        muldiv_done = muldiv_done - 1;
        return;
    }
    for (0..4096) |_| {
        if (read_absorb[absorb_which] != 0) {
            read_absorb[absorb_which] = read_absorb[absorb_which] - 1;
        }
        timestamp = timestamp + 1;
        if (timestamp >= muldiv_done) {
            break;
        }
    }
}

fn wait_gte() void {
    if (timestamp < gte_done) {
        timestamp = gte_done;
    }
}

fn multiply_cycles(value: u32) i32 {
    const zeros: u32 = @clz(value | 0x400);
    if (zeros < 12) {
        return 14;
    }
    if (zeros < 21) {
        return 10;
    }
    return 7;
}

fn signed(value: u32) i32 {
    return @bitCast(value);
}

fn coprocessor_usable(number: u32) bool {
    return cp0[SR] & (@as(u32, 1) << @intCast(28 + number)) != 0;
}

fn special(instr: u32) bool {
    const rs = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    const rd = (instr >> 11) & 0x1f;
    const amount: u5 = @truncate(instr >> 6);
    const s = gpr[rs];
    const t = gpr[rt];
    const funct = instr & 0x3f;
    switch (funct) {
        0x00, 0x02, 0x03 => {
            depend(rt, rd, rd);
            const result: u32 = switch (funct) {
                0x00 => t << amount,
                0x02 => t >> amount,
                else => @bitCast(signed(t) >> amount),
            };
            commit_load();
            gpr[rd] = result;
        },
        0x04, 0x06, 0x07, 0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2a, 0x2b => {
            depend(rs, rt, rd);
            const shift: u5 = @truncate(s);
            const result: u32 = switch (funct) {
                0x04 => t << shift,
                0x06 => t >> shift,
                0x07 => @bitCast(signed(t) >> shift),
                0x21 => s +% t,
                0x23 => s -% t,
                0x24 => s & t,
                0x25 => s | t,
                0x26 => s ^ t,
                0x27 => ~(s | t),
                0x2a => @intFromBool(signed(s) < signed(t)),
                else => @intFromBool(s < t),
            };
            commit_load();
            gpr[rd] = result;
        },
        0x20, 0x22 => {
            depend(rs, rt, rd);
            const result = if (funct == 0x20) s +% t else s -% t;
            const same = if (funct == 0x20) ~(s ^ t) else s ^ t;
            const overflow = same & (s ^ result) & 0x80000000 != 0;
            commit_load();
            if (overflow) {
                raise(EXCEPTION_OV, instr);
            } else {
                gpr[rd] = result;
            }
        },
        0x08 => {
            depend(rs, rd, rd);
            commit_load();
            jump(true, s, 0);
            return false;
        },
        0x09 => {
            depend(rs, rd, rd);
            commit_load();
            branch(true, s, 0, rd);
            return false;
        },
        0x0c => {
            commit_load();
            raise(EXCEPTION_SYSCALL, instr);
        },
        0x0d => {
            commit_load();
            raise(EXCEPTION_BP, instr);
        },
        0x10, 0x12 => {
            depend(rd, rd, rd);
            commit_load();
            wait_muldiv();
            gpr[rd] = if (funct == 0x10) hi else lo;
        },
        0x11, 0x13 => {
            depend(rs, rs, rs);
            if (funct == 0x11) {
                hi = s;
            } else {
                lo = s;
            }
            commit_load();
        },
        0x18, 0x19 => {
            depend(rs, rt, rt);
            var product: u64 = 0;
            if (funct == 0x18) {
                product = @bitCast(@as(i64, signed(s)) * @as(i64, signed(t)));
                muldiv_done = timestamp + multiply_cycles(s ^ @as(u32, @bitCast(signed(s) >> 31)));
            } else {
                product = @as(u64, s) * @as(u64, t);
                muldiv_done = timestamp + multiply_cycles(s);
            }
            lo = @truncate(product);
            hi = @truncate(product >> 32);
            commit_load();
        },
        0x1a => {
            depend(rs, rt, rt);
            if (t == 0) {
                lo = if (s & 0x80000000 != 0) 1 else 0xffffffff;
                hi = s;
            } else if (s == 0x80000000 and t == 0xffffffff) {
                lo = 0x80000000;
                hi = 0;
            } else {
                lo = @bitCast(@divTrunc(signed(s), signed(t)));
                hi = @bitCast(@rem(signed(s), signed(t)));
            }
            muldiv_done = timestamp + 37;
            commit_load();
        },
        0x1b => {
            depend(rs, rt, rt);
            if (t == 0) {
                lo = 0xffffffff;
                hi = s;
            } else {
                lo = s / t;
                hi = s % t;
            }
            muldiv_done = timestamp + 37;
            commit_load();
        },
        else => {
            commit_load();
            raise(EXCEPTION_RI, instr);
        },
    }
    return true;
}

fn system_control(instr: u32) bool {
    const operation = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    const rd = (instr >> 11) & 0x1f;
    const value = gpr[rt];
    switch (operation) {
        0x02, 0x06 => {
            commit_load();
            raise(EXCEPTION_RI, instr);
        },
        0x00 => switch (rd) {
            0x00, 0x01, 0x02, 0x04, 0x0a => {
                commit_load();
                raise(EXCEPTION_RI, instr);
            },
            0x03, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f => {
                delayed(rt);
                ld_absorb = 0;
                ld_value = cp0[rd];
            },
            else => commit_load(),
        },
        0x04 => {
            commit_load();
            switch (rd) {
                0x00, 0x01, 0x02, 0x04, 0x0a => raise(EXCEPTION_RI, instr),
                BPC, BDA, BDAM, BPCM => cp0[rd] = value,
                DCIC => cp0[DCIC] = value & 0xff80003f,
                CAUSE => {
                    cp0[CAUSE] = (cp0[CAUSE] & ~@as(u32, 0x300)) | (value & 0x300);
                    recalc_interrupt();
                },
                SR => {
                    cp0[SR] = value & ~@as(u32, (0x3 << 26) | (0x3 << 23) | (0x3 << 6));
                    recalc_interrupt();
                },
                else => {},
            }
        },
        0x08, 0x0c => {
            commit_load();
            jump(instr & (1 << 16) == 0, immediate_of(instr) << 2, 0xffffffff);
            return false;
        },
        0x10...0x1f => {
            commit_load();
            const function = instr & 0x1f;
            if (function == 0x10) {
                cp0[SR] = (cp0[SR] & ~@as(u32, 0x0f)) | ((cp0[SR] >> 2) & 0x0f);
                recalc_interrupt();
            } else if (function == 0x01 or function == 0x02 or function == 0x06 or function == 0x08) {
                raise(EXCEPTION_RI, instr);
            }
        },
        else => commit_load(),
    }
    return true;
}

fn geometry(instr: u32) bool {
    const operation = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    const rd = (instr >> 11) & 0x1f;
    const value = gpr[rt];
    if (!coprocessor_usable(2)) {
        commit_load();
        raise(EXCEPTION_COPU, instr);
        return true;
    }
    switch (operation) {
        0x00, 0x02 => {
            if (ld_which == rt) {
                ld_which = 0;
            }
            commit_load();
            if (timestamp < gte_done) {
                ld_absorb = @intCast(gte_done - timestamp);
                timestamp = gte_done;
            } else {
                ld_absorb = 0;
            }
            ld_which = rt;
            ld_value = if (operation == 0x00) gte.read_data(rd) else gte.read_control(rd);
        },
        0x04 => {
            commit_load();
            wait_gte();
            gte.write_data(rd, value);
        },
        0x06 => {
            commit_load();
            wait_gte();
            gte.write_control(rd, value);
        },
        0x08, 0x0c => {
            commit_load();
            jump(instr & (1 << 16) == 0, immediate_of(instr) << 2, 0xffffffff);
            return false;
        },
        0x10...0x1f => {
            commit_load();
            wait_gte();
            gte_done = timestamp + gte.instruction(instr);
        },
        else => commit_load(),
    }
    return true;
}

fn immediate_of(instr: u32) u32 {
    const half: i16 = @bitCast(@as(u16, @truncate(instr)));
    return @bitCast(@as(i32, half));
}

fn load_left(instr: u32) void {
    const rs = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    depend(rs, rs, rs);
    const address = gpr[rs] +% immediate_of(instr);
    var value = gpr[rt];
    if (ld_which == rt) {
        value = ld_value;
        read_fudge = 0;
    } else {
        commit_load();
    }
    ld_which = rt;
    const count: u32 = (address & 3) + 1;
    const shift: u5 = @intCast((4 - count) * 8);
    const keep: u32 = if (count == 4) 0 else @as(u32, 0xffffffff) >> @intCast(count * 8);
    ld_value = (value & keep) | (load(address & ~@as(u32, 3), count, false) << shift);
}

fn load_right(instr: u32) void {
    const rs = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    depend(rs, rs, rs);
    const address = gpr[rs] +% immediate_of(instr);
    var value = gpr[rt];
    if (ld_which == rt) {
        value = ld_value;
        read_fudge = 0;
    } else {
        commit_load();
    }
    ld_which = rt;
    const count: u32 = 4 - (address & 3);
    const keep: u32 = if (count == 4) 0 else @as(u32, 0xffffffff) << @intCast(count * 8);
    ld_value = (value & keep) | load(address, count, false);
}

fn immediate_group(opcode: u32, instr: u32) bool {
    const rs = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    const immediate = immediate_of(instr);
    const unsigned = instr & 0xffff;
    const s = gpr[rs];
    switch (opcode) {
        0x08 => {
            depend(rs, rt, rt);
            const result = s +% immediate;
            const overflow = ~(s ^ immediate) & (s ^ result) & 0x80000000 != 0;
            commit_load();
            if (overflow) {
                raise(EXCEPTION_OV, instr);
            } else {
                gpr[rt] = result;
            }
        },
        0x09...0x0e => {
            depend(rs, rt, rt);
            const result: u32 = switch (opcode) {
                0x09 => s +% immediate,
                0x0a => @intFromBool(signed(s) < signed(immediate)),
                0x0b => @intFromBool(s < immediate),
                0x0c => s & unsigned,
                0x0d => s | unsigned,
                else => s ^ unsigned,
            };
            commit_load();
            gpr[rt] = result;
        },
        0x0f => {
            depend(rt, rt, rt);
            commit_load();
            gpr[rt] = unsigned << 16;
        },
        else => {
            commit_load();
            raise(EXCEPTION_RI, instr);
        },
    }
    return true;
}

fn memory_group(opcode: u32, instr: u32) void {
    const rs = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    const address = gpr[rs] +% immediate_of(instr);
    switch (opcode) {
        0x20, 0x24 => {
            depend(rs, rs, rs);
            delayed(rt);
            const value = load(address, 1, false);
            ld_value = if (opcode == 0x20) @bitCast(@as(i32, @as(i8, @bitCast(@as(u8, @truncate(value)))))) else value & 0xff;
        },
        0x21, 0x25 => {
            depend(rs, rs, rs);
            if (address & 1 != 0) {
                commit_load();
                address_error(EXCEPTION_ADEL, address, instr);
            } else {
                delayed(rt);
                const value = load(address, 2, false);
                ld_value = if (opcode == 0x21) immediate_of(value) else value & 0xffff;
            }
        },
        0x23 => {
            depend(rs, rs, rs);
            if (address & 3 != 0) {
                commit_load();
                address_error(EXCEPTION_ADEL, address, instr);
            } else {
                delayed(rt);
                ld_value = load(address, 4, false);
            }
        },
        0x22 => load_left(instr),
        0x26 => load_right(instr),
        0x28 => {
            depend(rs, rt, rt);
            store(address, gpr[rt], 1);
            commit_load();
        },
        0x29 => {
            depend(rs, rt, rt);
            if (address & 1 != 0) {
                address_error(EXCEPTION_ADES, address, instr);
            } else {
                store(address, gpr[rt], 2);
            }
            commit_load();
        },
        0x2b => {
            depend(rs, rt, rt);
            if (address & 3 != 0) {
                address_error(EXCEPTION_ADES, address, instr);
            } else {
                store(address, gpr[rt], 4);
            }
            commit_load();
        },
        0x2a => {
            depend(rs, rt, rt);
            const count: u32 = (address & 3) + 1;
            store(address & ~@as(u32, 3), gpr[rt] >> @intCast((4 - count) * 8), count);
            commit_load();
        },
        0x2e => {
            depend(rs, rt, rt);
            store(address, gpr[rt], 4 - (address & 3));
            commit_load();
        },
        else => {
            commit_load();
            raise(EXCEPTION_RI, instr);
        },
    }
}

fn coprocessor_memory(opcode: u32, instr: u32) void {
    const rs = (instr >> 21) & 0x1f;
    const rt = (instr >> 16) & 0x1f;
    const address = gpr[rs] +% immediate_of(instr);
    const number = opcode & 3;
    const is_load = opcode < 0x38;
    if (opcode == 0x3a) {
        if (!coprocessor_usable(2)) {
            raise(EXCEPTION_COPU, instr);
        } else if (address & 3 != 0) {
            address_error(EXCEPTION_ADES, address, instr);
        } else {
            wait_gte();
            store(address, gte.read_data(rt), 4);
        }
        commit_load();
        return;
    }
    commit_load();
    if (!coprocessor_usable(number)) {
        raise(EXCEPTION_COPU, instr);
    } else if (address & 3 != 0) {
        address_error(if (is_load) EXCEPTION_ADEL else EXCEPTION_ADES, address, instr);
    } else if (opcode == 0x32) {
        wait_gte();
        gte.write_data(rt, load(address, 4, true));
    } else if (is_load) {
        _ = load(address, 4, true);
    }
}

fn execute(instr: u32) bool {
    const opcode = instr >> 26;
    switch (opcode) {
        0x00 => return special(instr),
        0x01 => {
            const rs = (instr >> 21) & 0x1f;
            const kind = (instr >> 16) & 0x1f;
            const taken = signed(gpr[rs] ^ (kind << 31)) < 0;
            const link: u32 = if (kind & 0x1e == 0x10) 31 else 0;
            depend(rs, link, link);
            commit_load();
            branch(taken, immediate_of(instr) << 2, 0xffffffff, link);
            return false;
        },
        0x02 => {
            commit_load();
            jump(true, (instr & 0x03ffffff) << 2, 0xf0000000);
            return false;
        },
        0x03 => {
            depend(31, 31, 31);
            commit_load();
            branch(true, (instr & 0x03ffffff) << 2, 0xf0000000, 31);
            return false;
        },
        0x04...0x07 => {
            const rs = (instr >> 21) & 0x1f;
            const rt = (instr >> 16) & 0x1f;
            depend(rs, if (opcode < 6) rt else rs, rs);
            const taken = switch (opcode) {
                0x04 => gpr[rs] == gpr[rt],
                0x05 => gpr[rs] != gpr[rt],
                0x06 => signed(gpr[rs]) <= 0,
                else => signed(gpr[rs]) > 0,
            };
            commit_load();
            jump(taken, immediate_of(instr) << 2, 0xffffffff);
            return false;
        },
        0x08...0x0f => return immediate_group(opcode, instr),
        0x10 => return system_control(instr),
        0x12 => return geometry(instr),
        0x11, 0x13 => {
            commit_load();
            if (!coprocessor_usable(opcode & 3)) {
                raise(EXCEPTION_COPU, instr);
            } else {
                const operation = (instr >> 21) & 0x1f;
                if (operation == 0x08 or operation == 0x0c) {
                    jump(instr & (1 << 16) == 0, immediate_of(instr) << 2, 0xffffffff);
                    return false;
                }
            }
        },
        0x20...0x2f => memory_group(opcode, instr),
        0x30...0x33, 0x38...0x3b => coprocessor_memory(opcode, instr),
        else => {
            commit_load();
            raise(EXCEPTION_RI, instr);
        },
    }
    return true;
}

fn step() void {
    last_check_ts = timestamp;
    gpr[0] = 0;
    var advance = true;
    if (pc & 3 != 0) {
        cp0[BADA] = pc;
        new_pc = exception(EXCEPTION_ADEL, pc, new_pc, 0);
    } else {
        const instr = fetch(pc);
        if (read_absorb[absorb_which] != 0) {
            read_absorb[absorb_which] = read_absorb[absorb_which] - 1;
        } else {
            timestamp = timestamp + 1;
        }
        if (ip_cache == 0 or instr >> 26 == 0x12) {
            advance = execute(instr);
        } else if (halted) {
            if (timestamp < next_event_ts and icache_tag[(pc & 0xffc) >> 2] == pc) {
                read_absorb[absorb_which] = 0;
                last_check_ts = next_event_ts - 1;
                timestamp = next_event_ts;
            }
            advance = false;
        } else {
            commit_load();
            new_pc = exception(EXCEPTION_INT, pc, new_pc, instr);
        }
    }
    if (advance) {
        pc = new_pc;
        new_pc = new_pc +% 4;
        delay_slot = 0;
    }
}

pub fn run(timestamp_in: i32) i32 {
    timestamp = timestamp_in;
    gte_done = gte_done + timestamp;
    muldiv_done = muldiv_done + timestamp;
    if (@as(i64, gte_done) - timestamp > 256) {
        gte_done = timestamp;
    }
    if (@as(i64, muldiv_done) - timestamp > 256) {
        muldiv_done = timestamp;
    }
    for (0..1 << 24) |_| {
        for (0..1 << 24) |_| {
            if (timestamp >= next_event_ts) {
                break;
            }
            step();
        }
        if (!events.handle(timestamp)) {
            break;
        }
    }
    if (gte_done > 0) {
        gte_done = gte_done - timestamp;
    }
    if (muldiv_done > 0) {
        muldiv_done = muldiv_done - timestamp;
    }
    return timestamp;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &gpr,
        &lo,
        &hi,
        &pc,
        &new_pc,
        &delay_slot,
        &ld_which,
        &ld_value,
        &ld_absorb,
        &read_absorb,
        &absorb_which,
        &read_fudge,
        &next_event_ts,
        &timestamp,
        &gte_done,
        &muldiv_done,
        &ip_cache,
        &halted,
        &biu,
        &cp0,
        &icache_tag,
        &icache_data,
        &scratch,
        &last_check_ts,
    });
}
