const tlb = @import("tlb.zig");
pub const interrupt = @import("interrupt.zig");
pub const cp1 = @import("cp1.zig");

pub const CP0_STATUS_IE: u32 = 0x00000001;
pub const CP0_STATUS_EXL: u32 = 0x00000002;
pub const CP0_STATUS_ERL: u32 = 0x00000004;
pub const CP0_STATUS_FR: u32 = 0x04000000;
pub const CP0_STATUS_CU1: u32 = 0x20000000;
pub const CP0_STATUS_CU2: u32 = 0x40000000;

pub const CP0_CAUSE_EXCCODE_MOD: u32 = 1 << 2;
pub const CP0_CAUSE_EXCCODE_TLBL: u32 = 2 << 2;
pub const CP0_CAUSE_EXCCODE_TLBS: u32 = 3 << 2;
pub const CP0_CAUSE_EXCCODE_SYS: u32 = 8 << 2;
pub const CP0_CAUSE_EXCCODE_BP: u32 = 9 << 2;
pub const CP0_CAUSE_EXCCODE_RI: u32 = 10 << 2;
pub const CP0_CAUSE_EXCCODE_CPU: u32 = 11 << 2;
pub const CP0_CAUSE_EXCCODE_TR: u32 = 13 << 2;
pub const CP0_CAUSE_EXCCODE_FPE: u32 = 15 << 2;
pub const CP0_CAUSE_EXCCODE_MASK: u32 = 0x1F << 2;

pub const CP0_CAUSE_IP0: u32 = 0x00000100;
pub const CP0_CAUSE_IP1: u32 = 0x00000200;
pub const CP0_CAUSE_IP2: u32 = 0x00000400;
pub const CP0_CAUSE_IP4: u32 = 0x00001000;
pub const CP0_CAUSE_IP7: u32 = 0x00008000;
pub const CP0_CAUSE_CE1: u32 = 0x10000000;
pub const CP0_CAUSE_CE2: u32 = 0x20000000;
pub const CP0_CAUSE_BD: u32 = 0x80000000;

pub const CP0_INDEX_REG: usize = 0;
pub const CP0_RANDOM_REG: usize = 1;
pub const CP0_ENTRYLO0_REG: usize = 2;
pub const CP0_ENTRYLO1_REG: usize = 3;
pub const CP0_CONTEXT_REG: usize = 4;
pub const CP0_PAGEMASK_REG: usize = 5;
pub const CP0_WIRED_REG: usize = 6;
pub const CP0_UNUSED_7: usize = 7;
pub const CP0_BADVADDR_REG: usize = 8;
pub const CP0_COUNT_REG: usize = 9;
pub const CP0_ENTRYHI_REG: usize = 10;
pub const CP0_COMPARE_REG: usize = 11;
pub const CP0_STATUS_REG: usize = 12;
pub const CP0_CAUSE_REG: usize = 13;
pub const CP0_EPC_REG: usize = 14;
pub const CP0_PREVID_REG: usize = 15;
pub const CP0_CONFIG_REG: usize = 16;
pub const CP0_LLADDR_REG: usize = 17;
pub const CP0_WATCHLO_REG: usize = 18;
pub const CP0_WATCHHI_REG: usize = 19;
pub const CP0_XCONTEXT_REG: usize = 20;
pub const CP0_UNUSED_21: usize = 21;
pub const CP0_UNUSED_22: usize = 22;
pub const CP0_UNUSED_23: usize = 23;
pub const CP0_UNUSED_24: usize = 24;
pub const CP0_UNUSED_25: usize = 25;
pub const CP0_PARITYERR_REG: usize = 26;
pub const CP0_CACHEERR_REG: usize = 27;
pub const CP0_TAGLO_REG: usize = 28;
pub const CP0_TAGHI_REG: usize = 29;
pub const CP0_ERROREPC_REG: usize = 30;
pub const CP0_UNUSED_31: usize = 31;
pub const CP0_REGS_COUNT: usize = 32;

pub const Bus = struct {
    read_word: *const fn (u32) u32,
    write_word: *const fn (u32, u32, u32) void,
    interrupt_pending: *const fn () bool,
};

fn bus_read_word(_: u32) u32 {
    return 0;
}

fn bus_write_word(_: u32, _: u32, _: u32) void {}

fn bus_interrupt_pending() bool {
    return false;
}

pub var bus: Bus = .{
    .read_word = bus_read_word,
    .write_word = bus_write_word,
    .interrupt_pending = bus_interrupt_pending,
};

pub var regs: [32]i64 = @splat(0);
pub var hi: i64 = 0;
pub var lo: i64 = 0;
pub var llbit: bool = false;
pub var pc: u32 = 0;
pub var delay_slot: u32 = 0;
pub var skip_jump: u32 = 0;
pub var stop: bool = false;
pub var start_address: u32 = 0;

pub var cp0_regs: [CP0_REGS_COUNT]u32 = @splat(0);
pub var cp0_latch: u64 = 0;
pub var cp2_latch: u64 = 0;
pub var next_interrupt: u32 = 0;
pub var cycle_count: i32 = 0;
pub var last_addr: u32 = 0;
pub var count_per_op: u32 = 2;

pub fn poweron() void {
    regs = @splat(0);
    hi = 0;
    lo = 0;
    llbit = false;
    pc = 0;
    delay_slot = 0;
    skip_jump = 0;
    stop = false;
    cp2_latch = 0;
    cp1.poweron();

    cp0_regs = @splat(0);
    cp0_regs[CP0_RANDOM_REG] = 31;
    cp0_regs[CP0_STATUS_REG] = 0x34000000;
    cp0_regs[CP0_CONFIG_REG] = 0x6E463;
    cp0_regs[CP0_PREVID_REG] = 0xB10;
    cp0_regs[CP0_COUNT_REG] = 0x5000;
    cp0_regs[CP0_CAUSE_REG] = 0x5C;
    cp0_regs[CP0_CONTEXT_REG] = 0x7FFFF0;
    cp0_regs[CP0_EPC_REG] = 0xFFFFFFFF;
    cp0_regs[CP0_BADVADDR_REG] = 0xFFFFFFFF;
    cp0_regs[CP0_ERROREPC_REG] = 0xFFFFFFFF;

    next_interrupt = 0;
    cycle_count = 0;
    last_addr = 0xBFC00000;

    interrupt.init();
    tlb.poweron();
}

pub fn start(address: u32) void {
    start_address = address;
    pc = address;
    last_addr = address;
    stop = false;
}

pub fn run(steps: usize) void {
    for (0..steps) |_| {
        if (stop) {
            break;
        }

        interpret_opcode();
    }
}

pub fn generic_jump_to(address: u32) void {
    pc = address;
}

pub fn low32(value: i64) u32 {
    return @truncate(@as(u64, @bitCast(value)));
}

pub fn se32(value: u32) i64 {
    return @as(i32, @bitCast(value));
}

fn se16(value: u32) i64 {
    return @as(i16, @bitCast(@as(u16, @truncate(value))));
}

fn se8(value: u32) i64 {
    return @as(i8, @bitCast(@as(u8, @truncate(value))));
}

fn simm(op: u32) i64 {
    return @as(i16, @bitCast(@as(u16, @truncate(op))));
}

pub fn simm32(op: u32) u32 {
    return @bitCast(@as(i32, @as(i16, @bitCast(@as(u16, @truncate(op))))));
}

fn rs_of(op: u32) usize {
    return (op >> 21) & 0x1F;
}

fn rt_of(op: u32) usize {
    return (op >> 16) & 0x1F;
}

fn rd_of(op: u32) usize {
    return (op >> 11) & 0x1F;
}

fn sa_of(op: u32) u6 {
    return @truncate(op >> 6);
}

fn rs_u64(op: u32) u64 {
    return @bitCast(regs[rs_of(op)]);
}

fn rt_u64(op: u32) u64 {
    return @bitCast(regs[rt_of(op)]);
}

fn shift_variable_32(op: u32) u5 {
    return @truncate(low32(regs[rs_of(op)]));
}

fn shift_variable_64(op: u32) u6 {
    return @truncate(low32(regs[rs_of(op)]));
}

pub fn next() void {
    pc = pc +% 4;
}

fn set(index: usize, value: i64) void {
    if (index != 0) {
        regs[index] = value;
    }
}

fn bshift(address: u32) u5 {
    return @truncate(((address & 3) ^ 3) << 3);
}

fn hshift(address: u32) u5 {
    return @truncate(((address & 2) ^ 2) << 3);
}

fn bits_below_32(count: u32) u32 {
    return (@as(u32, 1) << @as(u5, @truncate(count))) -% 1;
}

fn bits_below_64(count: u32) u64 {
    return (@as(u64, 1) << @as(u6, @truncate(count))) -% 1;
}

fn load_store_address(op: u32) u32 {
    return low32(regs[rs_of(op)]) +% simm32(op);
}

pub fn cp0_update_count() void {
    const count = ((pc -% last_addr) >> 2) *% count_per_op;
    cp0_regs[CP0_COUNT_REG] = cp0_regs[CP0_COUNT_REG] +% count;
    cycle_count = cycle_count +% @as(i32, @bitCast(count));
    last_addr = pc;
}

pub fn check_cop1_unusable() bool {
    if ((cp0_regs[CP0_STATUS_REG] & CP0_STATUS_CU1) == 0) {
        cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_CPU | CP0_CAUSE_CE1;
        exception_general();
        return true;
    }

    return false;
}

pub fn check_cop2_unusable() bool {
    if ((cp0_regs[CP0_STATUS_REG] & CP0_STATUS_CU2) == 0) {
        cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_CPU | CP0_CAUSE_CE2;
        exception_general();
        return true;
    }

    return false;
}

fn exception_epilog() void {
    if (delay_slot != 0) {
        skip_jump = pc;
        next_interrupt = 0;
        cycle_count = 0;
    }
}

fn in_delay_slot() bool {
    return delay_slot == 1 or delay_slot == 3;
}

fn tlb_refill_exception(address: u32, access: u32) void {
    if (access != 2) {
        cp0_update_count();
    }

    if (access == 1) {
        cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_TLBS;
    } else {
        cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_TLBL;
    }

    cp0_regs[CP0_BADVADDR_REG] = address;
    cp0_regs[CP0_CONTEXT_REG] = (cp0_regs[CP0_CONTEXT_REG] & 0xFF80000F) | ((address >> 9) & 0x007FFFF0);
    cp0_regs[CP0_ENTRYHI_REG] = address & 0xFFFFE000;

    if ((cp0_regs[CP0_STATUS_REG] & CP0_STATUS_EXL) != 0) {
        generic_jump_to(0x80000180);

        if (in_delay_slot()) {
            cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] | CP0_CAUSE_BD;
        } else {
            cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_BD;
        }
    } else {
        cp0_regs[CP0_EPC_REG] = pc;
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_BD;
        cp0_regs[CP0_STATUS_REG] = cp0_regs[CP0_STATUS_REG] | CP0_STATUS_EXL;

        var usual_handler = address >= 0x80000000 and address < 0xC0000000;

        for (0..tlb.ENTRY_COUNT) |index| {
            const entry = &tlb.entries[index];

            if (address >= entry.start_even and address <= entry.end_even) {
                usual_handler = true;
            }

            if (address >= entry.start_odd and address <= entry.end_odd) {
                usual_handler = true;
            }
        }

        if (usual_handler) {
            generic_jump_to(0x80000180);
        } else {
            generic_jump_to(0x80000000);
        }
    }

    if (in_delay_slot()) {
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] | CP0_CAUSE_BD;
        cp0_regs[CP0_EPC_REG] = cp0_regs[CP0_EPC_REG] -% 4;
    } else {
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_BD;
    }

    if (access != 2) {
        cp0_regs[CP0_EPC_REG] = cp0_regs[CP0_EPC_REG] -% 4;
    }

    last_addr = pc;
    exception_epilog();
}

pub fn exception_general() void {
    cp0_update_count();
    cp0_regs[CP0_STATUS_REG] = cp0_regs[CP0_STATUS_REG] | CP0_STATUS_EXL;
    cp0_regs[CP0_EPC_REG] = pc;

    if (in_delay_slot()) {
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] | CP0_CAUSE_BD;
        cp0_regs[CP0_EPC_REG] = cp0_regs[CP0_EPC_REG] -% 4;
    } else {
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_BD;
    }

    generic_jump_to(0x80000180);
    last_addr = pc;
    exception_epilog();
}

fn virtual_to_physical(address: u32, access: u32) u32 {
    const physical = tlb.lookup(address, access == 1);

    if (physical != 0) {
        return physical;
    }

    tlb_refill_exception(address, access);
    return 0;
}

fn fetch(address: u32) ?u32 {
    var physical = address;

    if ((physical & 0xC0000000) != 0x80000000) {
        physical = virtual_to_physical(physical, 2);

        if (physical == 0) {
            return null;
        }
    }

    return bus.read_word(physical & 0x1FFFFFFC);
}

pub fn read_aligned_word(address: u32) ?u32 {
    var physical = address;

    if ((physical & 0xC0000000) != 0x80000000) {
        physical = virtual_to_physical(physical, 0);

        if (physical == 0) {
            return null;
        }
    }

    return bus.read_word(physical & 0x1FFFFFFC);
}

pub fn read_aligned_dword(address: u32) ?u64 {
    var physical = address;

    if ((physical & 0xC0000000) != 0x80000000) {
        physical = virtual_to_physical(physical, 0);

        if (physical == 0) {
            return null;
        }
    }

    physical = physical & 0x1FFFFFFC;

    const high = bus.read_word(physical);
    const low = bus.read_word(physical +% 4);

    return (@as(u64, high) << 32) | low;
}

pub fn write_aligned_word(address: u32, value: u32, mask: u32) bool {
    var physical = address;

    if ((physical & 0xC0000000) != 0x80000000) {
        physical = virtual_to_physical(physical, 1);

        if (physical == 0) {
            return false;
        }
    }

    bus.write_word(physical & 0x1FFFFFFC, value, mask);
    return true;
}

pub fn write_aligned_dword(address: u32, value: u64, mask: u64) bool {
    var physical = address;

    if ((physical & 0xC0000000) != 0x80000000) {
        physical = virtual_to_physical(physical, 1);

        if (physical == 0) {
            return false;
        }
    }

    physical = physical & 0x1FFFFFFC;

    bus.write_word(physical, @truncate(value >> 32), @truncate(mask >> 32));
    bus.write_word(physical +% 4, @truncate(value), @truncate(mask));
    return true;
}

fn is_relative_idle(op: u32) bool {
    if (simm(op) != -1) {
        return false;
    }

    if (fetch(pc +% 4)) |word| {
        return word == 0;
    }

    return false;
}

fn is_absolute_idle(op: u32) bool {
    const masked = pc & 0x0FFFFFFF;

    if ((op & 0x3FFFFFF) != (masked >> 2)) {
        return false;
    }

    if (masked == 0x0FFFFFFC) {
        return false;
    }

    if (fetch(pc +% 4)) |word| {
        return word == 0;
    }

    return false;
}

fn jump(destination: u32, take: bool, link: usize, likely: bool, cop1: bool, idle: bool) void {
    if (cop1 and check_cop1_unusable()) {
        return;
    }

    if (idle and take) {
        cp0_update_count();

        if (cycle_count < 0) {
            cp0_regs[CP0_COUNT_REG] = cp0_regs[CP0_COUNT_REG] -% @as(u32, @bitCast(cycle_count));
            cycle_count = 0;
        }
    }

    if (link != 0) {
        regs[link] = se32(pc +% 8);
    }

    if (!likely or take) {
        pc = pc +% 4;
        delay_slot = 1;
        interpret_opcode();
        cp0_update_count();
        delay_slot = 0;

        if (take and skip_jump == 0) {
            pc = destination;
        }
    } else {
        pc = pc +% 8;
        cp0_update_count();
    }

    last_addr = pc;

    if (cycle_count >= 0) {
        interrupt.gen_interrupt();
    }
}

pub fn branch(op: u32, take: bool, link: usize, likely: bool, cop1: bool) void {
    const destination = pc +% ((simm32(op) +% 1) *% 4);
    jump(destination, take, link, likely, cop1, is_relative_idle(op));
}

fn jump_absolute(op: u32, link: usize) void {
    const destination = ((op & 0x3FFFFFF) << 2) | ((pc +% 4) & 0xF0000000);
    jump(destination, true, link, false, false, is_absolute_idle(op));
}

fn jump_register(op: u32, link: usize) void {
    jump(low32(regs[rs_of(op)]), true, link, false, false, false);
}

fn nop() void {
    next();
}

pub fn reserved() void {
    cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_RI;
    exception_general();
}

fn reserved_cop2() void {
    if (check_cop2_unusable()) {
        return;
    }

    cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_RI | CP0_CAUSE_CE2;
    exception_general();
}

fn trap(condition: bool) void {
    if (condition) {
        cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_TR;
        exception_general();
    } else {
        next();
    }
}

fn load_byte(op: u32, signed: bool) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    if (read_aligned_word(address)) |value| {
        const byte = value >> bshift(address);

        if (signed) {
            regs[rt_of(op)] = se8(byte);
        } else {
            regs[rt_of(op)] = byte & 0xFF;
        }
    }
}

fn load_half(op: u32, signed: bool) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    if (read_aligned_word(address)) |value| {
        const half = value >> hshift(address);

        if (signed) {
            regs[rt_of(op)] = se16(half);
        } else {
            regs[rt_of(op)] = half & 0xFFFF;
        }
    }
}

fn load_word(op: u32, signed: bool, link: bool) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    if (read_aligned_word(address)) |value| {
        if (link) {
            llbit = true;
        }

        if (signed) {
            regs[rt_of(op)] = se32(value);
        } else {
            regs[rt_of(op)] = value;
        }
    }
}

fn load_word_left(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    const n = address & 3;
    const shift: u5 = @truncate(8 * n);
    const mask = bits_below_32(8 * n);

    if (read_aligned_word(address)) |value| {
        regs[rt_of(op)] = se32((low32(regs[rt_of(op)]) & mask) | (value << shift));
    }
}

fn load_word_right(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    const n = address & 3;
    const shift: u5 = @truncate(8 * (3 - n));
    var mask: u32 = 0;

    if (n != 3) {
        mask = ~bits_below_32(8 * (n + 1));
    }

    if (read_aligned_word(address)) |value| {
        regs[rt_of(op)] = se32((low32(regs[rt_of(op)]) & mask) | (value >> shift));
    }
}

fn load_dword(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    if (read_aligned_dword(address)) |value| {
        regs[rt_of(op)] = @bitCast(value);
    }
}

fn load_dword_left(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    const n = address & 7;
    const shift: u6 = @truncate(8 * n);
    const mask = bits_below_64(8 * n);

    if (read_aligned_dword(address & ~@as(u32, 7))) |value| {
        regs[rt_of(op)] = @bitCast((rt_u64(op) & mask) | (value << shift));
    }
}

fn load_dword_right(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    const n = address & 7;
    const shift: u6 = @truncate(8 * (7 - n));
    var mask: u64 = 0;

    if (n != 7) {
        mask = ~bits_below_64(8 * (n + 1));
    }

    if (read_aligned_dword(address & ~@as(u32, 7))) |value| {
        regs[rt_of(op)] = @bitCast((rt_u64(op) & mask) | (value >> shift));
    }
}

fn store_byte(op: u32) void {
    const address = load_store_address(op);
    next();

    const shift = bshift(address);
    _ = write_aligned_word(address, low32(regs[rt_of(op)]) << shift, @as(u32, 0xFF) << shift);
}

fn store_half(op: u32) void {
    const address = load_store_address(op);
    next();

    const shift = hshift(address);
    _ = write_aligned_word(address, low32(regs[rt_of(op)]) << shift, @as(u32, 0xFFFF) << shift);
}

fn store_conditional(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const address = load_store_address(op);
    next();

    if (llbit) {
        if (write_aligned_word(address, low32(regs[rt_of(op)]), 0xFFFFFFFF)) {
            llbit = false;
            regs[rt_of(op)] = 1;
        }
    } else {
        regs[rt_of(op)] = 0;
    }
}

fn store_word(op: u32) void {
    const address = load_store_address(op);
    next();
    _ = write_aligned_word(address, low32(regs[rt_of(op)]), 0xFFFFFFFF);
}

fn store_word_left(op: u32) void {
    const address = load_store_address(op);
    next();

    const n = address & 3;
    const shift: u5 = @truncate(8 * n);
    var mask: u32 = 0xFFFFFFFF;

    if (n != 0) {
        mask = bits_below_32(8 * (4 - n));
    }

    _ = write_aligned_word(address & ~@as(u32, 3), low32(regs[rt_of(op)]) >> shift, mask);
}

fn store_word_right(op: u32) void {
    const address = load_store_address(op);
    next();

    const n = address & 3;
    const shift: u5 = @truncate(8 * (3 - n));
    const mask = ~bits_below_32(8 * (3 - n));

    _ = write_aligned_word(address & ~@as(u32, 3), low32(regs[rt_of(op)]) << shift, mask);
}

fn store_dword(op: u32) void {
    const address = load_store_address(op);
    next();
    _ = write_aligned_dword(address, rt_u64(op), 0xFFFFFFFFFFFFFFFF);
}

fn store_dword_left(op: u32) void {
    const address = load_store_address(op);
    next();

    const n = address & 7;
    const shift: u6 = @truncate(8 * n);
    var mask: u64 = 0xFFFFFFFFFFFFFFFF;

    if (n != 0) {
        mask = bits_below_64(8 * (8 - n));
    }

    _ = write_aligned_dword(address & ~@as(u32, 7), rt_u64(op) >> shift, mask);
}

fn store_dword_right(op: u32) void {
    const address = load_store_address(op);
    next();

    const n = address & 7;
    const shift: u6 = @truncate(8 * (7 - n));
    const mask = ~bits_below_64(8 * (7 - n));

    _ = write_aligned_dword(address & ~@as(u32, 7), rt_u64(op) << shift, mask);
}

fn multiply(op: u32) void {
    const a: i32 = @bitCast(low32(regs[rs_of(op)]));
    const b: i32 = @bitCast(low32(regs[rt_of(op)]));
    const product = @as(i64, a) * @as(i64, b);

    hi = product >> 32;
    lo = se32(@truncate(@as(u64, @bitCast(product))));
    next();
}

fn multiply_unsigned(op: u32) void {
    const a: u64 = low32(regs[rs_of(op)]);
    const b: u64 = low32(regs[rt_of(op)]);
    const product = a * b;

    hi = se32(@truncate(product >> 32));
    lo = se32(@truncate(product));
    next();
}

fn multiply_dword_unsigned_parts(a: u64, b: u64) void {
    const op1 = a & 0xFFFFFFFF;
    const op2 = (a >> 32) & 0xFFFFFFFF;
    const op3 = b & 0xFFFFFFFF;
    const op4 = (b >> 32) & 0xFFFFFFFF;

    const temp1 = op1 * op3;
    const temp2 = (temp1 >> 32) +% op1 * op4;
    const temp3 = op2 * op3;
    const temp4 = (temp3 >> 32) +% op2 * op4;

    const result1 = temp1 & 0xFFFFFFFF;
    const result2 = temp2 +% (temp3 & 0xFFFFFFFF);
    const result3 = (result2 >> 32) +% temp4;
    const result4 = result3 >> 32;

    lo = @bitCast(result1 | (result2 << 32));
    hi = @bitCast((result3 & 0xFFFFFFFF) | (result4 << 32));
}

fn multiply_dword(op: u32) void {
    const a = regs[rs_of(op)];
    const b = regs[rt_of(op)];
    var negative = false;
    var op_a: u64 = @bitCast(a);
    var op_b: u64 = @bitCast(b);

    if (a < 0) {
        op_a = 0 -% op_a;
        negative = !negative;
    }

    if (b < 0) {
        op_b = 0 -% op_b;
        negative = !negative;
    }

    multiply_dword_unsigned_parts(op_a, op_b);

    if (negative) {
        hi = ~hi;

        if (lo == 0) {
            hi = hi +% 1;
        } else {
            lo = ~lo +% 1;
        }
    }

    next();
}

fn multiply_dword_unsigned(op: u32) void {
    multiply_dword_unsigned_parts(rs_u64(op), rt_u64(op));
    next();
}

fn divide(op: u32) void {
    const a: i32 = @bitCast(low32(regs[rs_of(op)]));
    const b: i32 = @bitCast(low32(regs[rt_of(op)]));

    if (b != 0) {
        if (a == -2147483648 and b == -1) {
            lo = a;
            hi = 0;
        } else {
            lo = @divTrunc(a, b);
            hi = @rem(a, b);
        }
    } else {
        if (a < 0) {
            lo = 1;
        } else {
            lo = -1;
        }

        hi = a;
    }

    next();
}

fn divide_unsigned(op: u32) void {
    const a = low32(regs[rs_of(op)]);
    const b = low32(regs[rt_of(op)]);

    if (b != 0) {
        lo = se32(a / b);
        hi = se32(a % b);
    } else {
        lo = -1;
        hi = se32(a);
    }

    next();
}

fn divide_dword(op: u32) void {
    const a = regs[rs_of(op)];
    const b = regs[rt_of(op)];

    if (b != 0) {
        if (a == -9223372036854775808 and b == -1) {
            lo = a;
            hi = 0;
        } else {
            lo = @divTrunc(a, b);
            hi = @rem(a, b);
        }
    } else {
        if (a < 0) {
            lo = 1;
        } else {
            lo = -1;
        }

        hi = a;
    }

    next();
}

fn divide_dword_unsigned(op: u32) void {
    const a = rs_u64(op);
    const b = rt_u64(op);

    if (b != 0) {
        lo = @bitCast(a / b);
        hi = @bitCast(a % b);
    } else {
        lo = -1;
        hi = @bitCast(a);
    }

    next();
}

fn special(op: u32) void {
    const rd = rd_of(op);
    const rs = rs_of(op);
    const rt = rt_of(op);
    const sa: u5 = @truncate(sa_of(op));
    const rs_value = regs[rs];
    const rt_value = regs[rt];

    switch (op & 0x3F) {
        0 => {
            set(rd, se32(low32(rt_value) << sa));
            next();
        },
        2 => {
            set(rd, se32(low32(rt_value) >> sa));
            next();
        },
        3 => {
            set(rd, se32(low32(rt_value >> sa)));
            next();
        },
        4 => {
            set(rd, se32(low32(rt_value) << shift_variable_32(op)));
            next();
        },
        6 => {
            set(rd, se32(low32(rt_value) >> shift_variable_32(op)));
            next();
        },
        7 => {
            set(rd, se32(low32(rt_value >> shift_variable_32(op))));
            next();
        },
        8 => jump_register(op, 0),
        9 => jump_register(op, rd),
        12 => {
            cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_SYS;
            exception_general();
        },
        13 => {
            cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_BP;
            exception_general();
        },
        15 => next(),
        16 => {
            set(rd, hi);
            next();
        },
        17 => {
            hi = rs_value;
            next();
        },
        18 => {
            set(rd, lo);
            next();
        },
        19 => {
            lo = rs_value;
            next();
        },
        20 => {
            set(rd, @bitCast(rt_u64(op) << shift_variable_64(op)));
            next();
        },
        22 => {
            set(rd, @bitCast(rt_u64(op) >> shift_variable_64(op)));
            next();
        },
        23 => {
            set(rd, rt_value >> shift_variable_64(op));
            next();
        },
        24 => multiply(op),
        25 => multiply_unsigned(op),
        26 => divide(op),
        27 => divide_unsigned(op),
        28 => multiply_dword(op),
        29 => multiply_dword_unsigned(op),
        30 => divide_dword(op),
        31 => divide_dword_unsigned(op),
        32, 33 => {
            set(rd, se32(low32(rs_value) +% low32(rt_value)));
            next();
        },
        34, 35 => {
            set(rd, se32(low32(rs_value) -% low32(rt_value)));
            next();
        },
        36 => {
            set(rd, rs_value & rt_value);
            next();
        },
        37 => {
            set(rd, rs_value | rt_value);
            next();
        },
        38 => {
            set(rd, rs_value ^ rt_value);
            next();
        },
        39 => {
            set(rd, ~(rs_value | rt_value));
            next();
        },
        42 => {
            set(rd, @intFromBool(rs_value < rt_value));
            next();
        },
        43 => {
            set(rd, @intFromBool(rs_u64(op) < rt_u64(op)));
            next();
        },
        44, 45 => {
            set(rd, rs_value +% rt_value);
            next();
        },
        46, 47 => {
            set(rd, rs_value -% rt_value);
            next();
        },
        48 => trap(rs_value >= rt_value),
        49 => trap(rs_u64(op) >= rt_u64(op)),
        50 => trap(rs_value < rt_value),
        51 => trap(rs_u64(op) < rt_u64(op)),
        52 => trap(rs_value == rt_value),
        54 => trap(rs_value != rt_value),
        56 => {
            set(rd, @bitCast(rt_u64(op) << sa_of(op)));
            next();
        },
        58 => {
            set(rd, @bitCast(rt_u64(op) >> sa_of(op)));
            next();
        },
        59 => {
            set(rd, rt_value >> sa_of(op));
            next();
        },
        60 => {
            set(rd, @bitCast(rt_u64(op) << (32 + @as(u6, sa))));
            next();
        },
        62 => {
            set(rd, @bitCast(rt_u64(op) >> (32 + @as(u6, sa))));
            next();
        },
        63 => {
            set(rd, rt_value >> (32 + @as(u6, sa)));
            next();
        },
        else => reserved(),
    }
}

fn regimm(op: u32) void {
    const value = regs[rs_of(op)];

    switch (rt_of(op)) {
        0 => branch(op, value < 0, 0, false, false),
        1 => branch(op, value >= 0, 0, false, false),
        2 => branch(op, value < 0, 0, true, false),
        3 => branch(op, value >= 0, 0, true, false),
        8 => trap(value >= simm(op)),
        9 => trap(rs_u64(op) >= @as(u64, @bitCast(simm(op)))),
        10 => trap(value < simm(op)),
        11 => trap(rs_u64(op) < @as(u64, @bitCast(simm(op)))),
        12 => trap(value == simm(op)),
        14 => trap(value != simm(op)),
        16 => branch(op, value < 0, 31, false, false),
        17 => branch(op, value >= 0, 31, false, false),
        18 => branch(op, value < 0, 31, true, false),
        19 => branch(op, value >= 0, 31, true, false),
        else => reserved(),
    }
}

fn tlb_write(index: usize) void {
    if (index >= tlb.ENTRY_COUNT) {
        return;
    }

    const entry = &tlb.entries[index];

    if (pc >= entry.start_even and pc < entry.end_even and entry.v_even != 0) {
        return;
    }

    if (pc >= entry.start_odd and pc < entry.end_odd and entry.v_odd != 0) {
        return;
    }

    tlb.unmap(index);

    const lo0 = cp0_regs[CP0_ENTRYLO0_REG];
    const lo1 = cp0_regs[CP0_ENTRYLO1_REG];
    const entry_hi = cp0_regs[CP0_ENTRYHI_REG];

    entry.g = lo0 & lo1 & 1;
    entry.pfn_even = (lo0 & 0x3FFFFFC0) >> 6;
    entry.pfn_odd = (lo1 & 0x3FFFFFC0) >> 6;
    entry.c_even = (lo0 & 0x38) >> 3;
    entry.c_odd = (lo1 & 0x38) >> 3;
    entry.d_even = (lo0 & 0x4) >> 2;
    entry.d_odd = (lo1 & 0x4) >> 2;
    entry.v_even = (lo0 & 0x2) >> 1;
    entry.v_odd = (lo1 & 0x2) >> 1;
    entry.asid = entry_hi & 0xFF;
    entry.vpn2 = (entry_hi & 0xFFFFE000) >> 13;
    entry.mask = (cp0_regs[CP0_PAGEMASK_REG] & 0x1FFE000) >> 13;
    entry.start_even = entry.vpn2 << 13;
    entry.end_even = entry.start_even +% (entry.mask << 12) +% 0xFFF;
    entry.phys_even = entry.pfn_even << 12;
    entry.start_odd = entry.end_even +% 1;
    entry.end_odd = entry.start_odd +% (entry.mask << 12) +% 0xFFF;
    entry.phys_odd = entry.pfn_odd << 12;

    tlb.map(index);
}

fn update_random() void {
    cp0_update_count();

    if (cp0_regs[CP0_WIRED_REG] >= 32) {
        cp0_regs[CP0_RANDOM_REG] = (cp0_regs[CP0_COUNT_REG] / count_per_op) % 64;
    } else {
        cp0_regs[CP0_RANDOM_REG] = ((cp0_regs[CP0_COUNT_REG] / count_per_op) % (32 - cp0_regs[CP0_WIRED_REG])) + cp0_regs[CP0_WIRED_REG];
    }
}

fn tlbp() void {
    cp0_regs[CP0_INDEX_REG] = cp0_regs[CP0_INDEX_REG] | 0x80000000;

    for (0..tlb.ENTRY_COUNT) |index| {
        const entry = &tlb.entries[index];
        const entry_hi = cp0_regs[CP0_ENTRYHI_REG];

        if ((entry.vpn2 & ~entry.mask) == (((entry_hi & 0xFFFFE000) >> 13) & ~entry.mask) and (entry.g != 0 or entry.asid == (entry_hi & 0xFF))) {
            cp0_regs[CP0_INDEX_REG] = @intCast(index);
            break;
        }
    }

    next();
}

fn tlbr() void {
    const index = cp0_regs[CP0_INDEX_REG] & 0x3F;

    if (index < tlb.ENTRY_COUNT) {
        const entry = &tlb.entries[index];

        cp0_regs[CP0_PAGEMASK_REG] = entry.mask << 13;
        cp0_regs[CP0_ENTRYHI_REG] = (entry.vpn2 << 13) | entry.asid;
        cp0_regs[CP0_ENTRYLO0_REG] = (entry.pfn_even << 6) | (entry.c_even << 3) | (entry.d_even << 2) | (entry.v_even << 1) | entry.g;
        cp0_regs[CP0_ENTRYLO1_REG] = (entry.pfn_odd << 6) | (entry.c_odd << 3) | (entry.d_odd << 2) | (entry.v_odd << 1) | entry.g;
    }

    next();
}

fn tlbwi() void {
    const index = cp0_regs[CP0_INDEX_REG] & 0x3F;

    if (index < tlb.ENTRY_COUNT) {
        tlb_write(index);
    }

    next();
}

fn tlbwr() void {
    update_random();
    tlb_write(cp0_regs[CP0_RANDOM_REG]);
    next();
}

fn eret() void {
    cp0_update_count();

    if ((cp0_regs[CP0_STATUS_REG] & 0x4) != 0) {
        stop = true;
    } else {
        cp0_regs[CP0_STATUS_REG] = cp0_regs[CP0_STATUS_REG] & ~CP0_STATUS_EXL;
        generic_jump_to(cp0_regs[CP0_EPC_REG]);
    }

    llbit = false;
    interrupt.check_interrupt(CP0_CAUSE_IP2, bus.interrupt_pending());
    last_addr = pc;

    if (cycle_count >= 0) {
        interrupt.gen_interrupt();
    }
}

fn mfc0(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const register = rd_of(op);

    switch (register) {
        CP0_RANDOM_REG => {
            update_random();
            regs[rt_of(op)] = se32(cp0_regs[register]);
        },
        CP0_COUNT_REG => {
            cp0_update_count();
            regs[rt_of(op)] = se32(cp0_regs[register]);
        },
        CP0_UNUSED_7, CP0_UNUSED_21, CP0_UNUSED_22, CP0_UNUSED_23, CP0_UNUSED_24, CP0_UNUSED_25, CP0_UNUSED_31 => {
            regs[rt_of(op)] = @bitCast(cp0_latch);
        },
        else => {
            regs[rt_of(op)] = se32(cp0_regs[register]);
        },
    }

    next();
}

fn dmfc0(op: u32) void {
    if (rt_of(op) == 0) {
        next();
        return;
    }

    const register = rd_of(op);

    switch (register) {
        CP0_RANDOM_REG => {
            update_random();
            regs[rt_of(op)] = cp0_regs[register];
        },
        CP0_COUNT_REG => {
            cp0_update_count();
            regs[rt_of(op)] = cp0_regs[register];
        },
        CP0_EPC_REG => {
            regs[rt_of(op)] = se32(cp0_regs[register]);
        },
        CP0_UNUSED_7, CP0_UNUSED_21, CP0_UNUSED_22, CP0_UNUSED_23, CP0_UNUSED_24, CP0_UNUSED_25, CP0_UNUSED_31 => {
            regs[rt_of(op)] = @bitCast(cp0_latch);
        },
        else => {
            regs[rt_of(op)] = cp0_regs[register];
        },
    }

    next();
}

fn mtc0(op: u32) void {
    const rt = rt_of(op);
    var value = low32(regs[rt]);

    cp0_latch = @bitCast(se32(value));

    switch (rd_of(op)) {
        CP0_INDEX_REG => {
            cp0_regs[CP0_INDEX_REG] = value & 0x8000003F;
        },
        CP0_RANDOM_REG => {},
        CP0_ENTRYLO0_REG => {
            cp0_regs[CP0_ENTRYLO0_REG] = value & 0x3FFFFFFF;
        },
        CP0_ENTRYLO1_REG => {
            cp0_regs[CP0_ENTRYLO1_REG] = value & 0x3FFFFFFF;
        },
        CP0_CONTEXT_REG => {
            cp0_regs[CP0_CONTEXT_REG] = (value & 0xFF800000) | (cp0_regs[CP0_CONTEXT_REG] & 0x007FFFF0);
        },
        CP0_PAGEMASK_REG => {
            cp0_regs[CP0_PAGEMASK_REG] = value & 0x01FFE000;
        },
        CP0_WIRED_REG => {
            cp0_regs[CP0_WIRED_REG] = value & 0x0000003F;
            cp0_regs[CP0_RANDOM_REG] = 31;
        },
        CP0_BADVADDR_REG => {},
        CP0_COUNT_REG => {
            cp0_update_count();

            if (cycle_count >= 0) {
                interrupt.gen_interrupt();
            }

            interrupt.translate_event_queue(value);
        },
        CP0_ENTRYHI_REG => {
            cp0_regs[CP0_ENTRYHI_REG] = value & 0xFFFFE0FF;
        },
        CP0_COMPARE_REG => {
            cp0_update_count();
            interrupt.remove_event(interrupt.COMPARE_INT);
            cp0_regs[CP0_COUNT_REG] = cp0_regs[CP0_COUNT_REG] +% count_per_op;
            cycle_count = cycle_count +% @as(i32, @intCast(count_per_op));
            interrupt.add_event_count(interrupt.COMPARE_INT, value);
            cp0_regs[CP0_COUNT_REG] = cp0_regs[CP0_COUNT_REG] -% count_per_op;
            cycle_count = @bitCast(cp0_regs[CP0_COUNT_REG] -% interrupt.first_count());
            cp0_regs[CP0_COMPARE_REG] = value;
            cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_IP7;
        },
        CP0_STATUS_REG => {
            value = value & ~@as(u32, 0x080000);
            regs[rt] = @bitCast((@as(u64, @bitCast(regs[rt])) & 0xFFFFFFFF00000000) | value);

            if ((value & CP0_STATUS_FR) != (cp0_regs[CP0_STATUS_REG] & CP0_STATUS_FR)) {
                cp1.set_fr(value);
            }

            cp0_regs[CP0_STATUS_REG] = value;
            next();
            cp0_update_count();
            interrupt.check_interrupt(CP0_CAUSE_IP2, bus.interrupt_pending());

            if (cycle_count >= 0) {
                interrupt.gen_interrupt();
            }

            return;
        },
        CP0_CAUSE_REG => {
            cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~(CP0_CAUSE_IP0 | CP0_CAUSE_IP1);
            cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] | (value & (CP0_CAUSE_IP0 | CP0_CAUSE_IP1));
        },
        CP0_EPC_REG => {
            cp0_regs[CP0_EPC_REG] = value;
        },
        CP0_PREVID_REG => {},
        CP0_CONFIG_REG => {
            cp0_regs[CP0_CONFIG_REG] = (value & 0x0000000F) | (cp0_regs[CP0_CONFIG_REG] & 0x00008000) | (cp0_regs[CP0_CONFIG_REG] & 0x7FFFFFFF);
        },
        CP0_LLADDR_REG => {
            cp0_regs[CP0_LLADDR_REG] = value;
        },
        CP0_WATCHLO_REG => {
            cp0_regs[CP0_WATCHLO_REG] = value;
        },
        CP0_WATCHHI_REG => {
            cp0_regs[CP0_WATCHHI_REG] = value;
        },
        CP0_XCONTEXT_REG => {},
        CP0_CACHEERR_REG => {},
        CP0_PARITYERR_REG => {
            cp0_regs[CP0_PARITYERR_REG] = value & 0x000000FF;
        },
        CP0_TAGLO_REG => {
            cp0_regs[CP0_TAGLO_REG] = value & 0x0FFFFFC0;
        },
        CP0_TAGHI_REG => {
            cp0_regs[CP0_TAGHI_REG] = 0;
        },
        CP0_ERROREPC_REG => {
            cp0_regs[CP0_ERROREPC_REG] = value;
        },
        else => {},
    }

    next();
}

fn cop0(op: u32) void {
    switch ((op >> 21) & 0x1F) {
        0 => mfc0(op),
        1 => dmfc0(op),
        4, 5 => mtc0(op),
        2, 3, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 => reserved(),
        else => switch (op & 0x3F) {
            1 => tlbr(),
            2 => tlbwi(),
            6 => tlbwr(),
            8 => tlbp(),
            24 => eret(),
            else => nop(),
        },
    }
}

fn cop2(op: u32) void {
    const field = (op >> 21) & 0x1F;

    switch (field) {
        0, 1, 2 => {
            if (rt_of(op) == 0) {
                next();
                return;
            }

            if (check_cop2_unusable()) {
                return;
            }

            if (field == 1) {
                regs[rt_of(op)] = @bitCast(cp2_latch);
            } else {
                regs[rt_of(op)] = se32(@truncate(cp2_latch));
            }

            next();
        },
        4, 5, 6 => {
            if (check_cop2_unusable()) {
                return;
            }

            cp2_latch = rt_u64(op);
            next();
        },
        else => reserved_cop2(),
    }
}

fn immediate(op: u32) void {
    const rt = rt_of(op);
    const rs_value = regs[rs_of(op)];

    switch (op >> 26) {
        8, 9 => {
            set(rt, se32(low32(rs_value) +% simm32(op)));
            next();
        },
        10 => {
            set(rt, @intFromBool(rs_value < simm(op)));
            next();
        },
        11 => {
            set(rt, @intFromBool(rs_u64(op) < @as(u64, @bitCast(simm(op)))));
            next();
        },
        12 => {
            set(rt, rs_value & @as(i64, op & 0xFFFF));
            next();
        },
        13 => {
            set(rt, rs_value | @as(i64, op & 0xFFFF));
            next();
        },
        14 => {
            set(rt, rs_value ^ @as(i64, op & 0xFFFF));
            next();
        },
        15 => {
            set(rt, se32((op & 0xFFFF) << 16));
            next();
        },
        24, 25 => {
            set(rt, rs_value +% simm(op));
            next();
        },
        else => reserved(),
    }
}

fn execute(op: u32) void {
    switch (op >> 26) {
        0 => special(op),
        1 => regimm(op),
        2 => jump_absolute(op, 0),
        3 => jump_absolute(op, 31),
        4 => branch(op, regs[rs_of(op)] == regs[rt_of(op)], 0, false, false),
        5 => branch(op, regs[rs_of(op)] != regs[rt_of(op)], 0, false, false),
        6 => branch(op, regs[rs_of(op)] <= 0, 0, false, false),
        7 => branch(op, regs[rs_of(op)] > 0, 0, false, false),
        8, 9, 10, 11, 12, 13, 14, 15, 24, 25 => immediate(op),
        16 => cop0(op),
        17 => cp1.execute(op),
        18 => cop2(op),
        20 => branch(op, regs[rs_of(op)] == regs[rt_of(op)], 0, true, false),
        21 => branch(op, regs[rs_of(op)] != regs[rt_of(op)], 0, true, false),
        22 => branch(op, regs[rs_of(op)] <= 0, 0, true, false),
        23 => branch(op, regs[rs_of(op)] > 0, 0, true, false),
        26 => load_dword_left(op),
        27 => load_dword_right(op),
        32 => load_byte(op, true),
        33 => load_half(op, true),
        34 => load_word_left(op),
        35 => load_word(op, true, false),
        36 => load_byte(op, false),
        37 => load_half(op, false),
        38 => load_word_right(op),
        39 => load_word(op, false, false),
        40 => store_byte(op),
        41 => store_half(op),
        42 => store_word_left(op),
        43 => store_word(op),
        44 => store_dword_left(op),
        45 => store_dword_right(op),
        46 => store_word_right(op),
        47 => next(),
        48 => load_word(op, true, true),
        49, 53, 57, 61 => cp1.execute_memory(op),
        52, 60 => {
            stop = true;
        },
        55 => load_dword(op),
        56 => store_conditional(op),
        63 => store_dword(op),
        else => reserved(),
    }
}

pub fn interpret_opcode() void {
    if (fetch(pc)) |op| {
        execute(op);
    }
}
