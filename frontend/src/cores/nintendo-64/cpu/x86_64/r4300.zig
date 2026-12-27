const tlb = @import("tlb.zig");
const state = @import("state.zig");
const blocks = @import("blocks.zig");
const alloc = @import("alloc.zig");
const runtime = @import("runtime.zig");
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
    frame_ready: *const fn () bool,
    sp_word: *const fn (u32) u32,
    rdram: []u32,
    rom: []const u8,
};

fn bus_read_word(_: u32) u32 {
    return 0;
}

fn bus_write_word(_: u32, _: u32, _: u32) void {}

fn bus_interrupt_pending() bool {
    return false;
}

fn bus_frame_ready() bool {
    return true;
}

pub var bus: Bus = .{
    .read_word = bus_read_word,
    .write_word = bus_write_word,
    .interrupt_pending = bus_interrupt_pending,
    .frame_ready = bus_frame_ready,
    .sp_word = bus_read_word,
    .rdram = &.{},
    .rom = &.{},
};

pub const regs = &state.hot.regs;
pub const hi = &state.hot.hi;
pub const lo = &state.hot.lo;
pub const pc: *u32 = @ptrCast(&state.hot.pcaddr);
pub const cp0_regs = &state.hot.cp0_regs;
pub const cp0_latch = &state.hot.cp0_latch;
pub const cycle_count = &state.hot.cycle_count;
pub var delay_slot: u32 = 0;
pub var next_interrupt: u32 = 0;
pub var count_per_op: u32 = 2;

pub fn poweron() void {
    regs.* = @splat(0);
    hi.* = 0;
    lo.* = 0;
    pc.* = 0;
    delay_slot = 0;
    state.hot.stop = 0;
    state.hot.pending_exception = 0;
    state.hot.cp2_latch = 0;
    cp0_latch.* = 0;
    state.count_per_op = count_per_op;
    cp1.poweron();

    cp0_regs.* = @splat(0);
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
    cycle_count.* = 0;

    interrupt.init();
    tlb.poweron();
    runtime.poweron();
}

pub fn start(address: u32) void {
    pc.* = address;
    state.hot.stop = 0;
}

pub fn run() void {
    runtime.run();
}

pub fn stopped() bool {
    return state.hot.stop != 0;
}

pub fn generic_jump_to(address: u32) void {
    pc.* = address;
    state.hot.pending_exception = 1;
}

pub fn invalidate(address: u32, size: usize) void {
    if (size != 0) {
        blocks.invalidate_range(address, size);
    }
}

fn invalidate_alias(address: u32, size: usize) void {
    invalidate(address, size);
    invalidate(address ^ 0x20000000, size);
}

pub fn low32(value: i64) u32 {
    return @truncate(@as(u64, @bitCast(value)));
}

pub fn se32(value: u32) i64 {
    return @as(i32, @bitCast(value));
}

pub fn next() void {
    pc.* = pc.* +% 4;
}

pub fn cp0_update_count() void {
    cp0_regs[CP0_COUNT_REG] = next_interrupt +% @as(u32, @bitCast(cycle_count.*));
}

pub fn cop1_unusable() void {
    cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_CPU | CP0_CAUSE_CE1;
    exception_general();
}

pub fn syscall() void {
    cp0_regs[CP0_CAUSE_REG] = CP0_CAUSE_EXCCODE_SYS;
    exception_general();
}

fn in_delay_slot() bool {
    return delay_slot == 1 or delay_slot == 3;
}

pub fn tlb_refill_exception(address: u32, access: u32) void {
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
        cp0_regs[CP0_EPC_REG] = if (access != 2) pc.* else address;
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

}

pub fn exception_general() void {
    cp0_update_count();
    cp0_regs[CP0_STATUS_REG] = cp0_regs[CP0_STATUS_REG] | CP0_STATUS_EXL;
    cp0_regs[CP0_EPC_REG] = pc.*;

    if (in_delay_slot()) {
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] | CP0_CAUSE_BD;
        cp0_regs[CP0_EPC_REG] = cp0_regs[CP0_EPC_REG] -% 4;
    } else {
        cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_BD;
    }

    generic_jump_to(0x80000180);
}

fn drop_pages(first: u32, last: u32) void {
    for (first >> 12..(last >> 12) + 1) |page| {
        if (page < 0x80000 or page > 0xBFFFF) {
            blocks.invalidate_block(@intCast(page));
            state.hot.memory_map[page] = ~@as(usize, 0);
        }
    }
}

fn map_pages(first: u32, last: u32) void {
    const rdram = @intFromPtr(bus.rdram.ptr);
    for (first >> 12..(last >> 12) + 1) |page| {
        if (page < 0x80000 or page > 0xBFFFF) {
            const read = tlb.lut_read[page];
            const physical: usize = (read & 0xFFFFF000) -% 0x80000000;
            if (read != 0 and physical < bus.rdram.len * 4) {
                var map = (rdram +% physical -% (page << 12)) >> 2;
                if (tlb.lut_write[page] == 0 or state.invalid_code[page] == 0) {
                    map = map | blocks.WRITE_PROTECT;
                }
                state.hot.memory_map[page] = map;
                alloc.using_tlb = true;
            } else {
                state.hot.memory_map[page] = ~@as(usize, 0);
            }
        }
    }
}

fn virtual_to_physical(address: u32, access: u32) u32 {
    const physical = tlb.lookup(address, access == 1);

    if (physical != 0) {
        return physical;
    }

    tlb_refill_exception(address, access);
    return 0;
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
        invalidate(address, 4);
        physical = virtual_to_physical(physical, 1);

        if (physical == 0) {
            return false;
        }
    }

    invalidate_alias(physical, 4);
    bus.write_word(physical & 0x1FFFFFFC, value, mask);
    return true;
}

pub fn write_aligned_dword(address: u32, value: u64, mask: u64) bool {
    var physical = address;

    if ((physical & 0xC0000000) != 0x80000000) {
        invalidate(address, 8);
        physical = virtual_to_physical(physical, 1);

        if (physical == 0) {
            return false;
        }
    }

    invalidate_alias(physical, 8);
    physical = physical & 0x1FFFFFFC;

    bus.write_word(physical, @truncate(value >> 32), @truncate(mask >> 32));
    bus.write_word(physical +% 4, @truncate(value), @truncate(mask));
    return true;
}

fn tlb_write(index: usize) void {
    if (index >= tlb.ENTRY_COUNT) {
        return;
    }

    const entry = &tlb.entries[index];

    if (pc.* >= entry.start_even and pc.* < entry.end_even and entry.v_even != 0) {
        return;
    }

    if (pc.* >= entry.start_odd and pc.* < entry.end_odd and entry.v_odd != 0) {
        return;
    }

    drop_pages(entry.start_even, entry.end_even);
    drop_pages(entry.start_odd, entry.end_odd);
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
    map_pages(entry.start_even, entry.end_even);
    map_pages(entry.start_odd, entry.end_odd);
}

pub fn update_random() void {
    cp0_update_count();

    if (cp0_regs[CP0_WIRED_REG] >= 32) {
        cp0_regs[CP0_RANDOM_REG] = (cp0_regs[CP0_COUNT_REG] / count_per_op) % 64;
    } else {
        cp0_regs[CP0_RANDOM_REG] = ((cp0_regs[CP0_COUNT_REG] / count_per_op) % (32 - cp0_regs[CP0_WIRED_REG])) + cp0_regs[CP0_WIRED_REG];
    }
}

pub fn tlbp() void {
    cp0_regs[CP0_INDEX_REG] = cp0_regs[CP0_INDEX_REG] | 0x80000000;

    for (0..tlb.ENTRY_COUNT) |index| {
        const entry = &tlb.entries[index];
        const entry_hi = cp0_regs[CP0_ENTRYHI_REG];

        if ((entry.vpn2 & ~entry.mask) == (((entry_hi & 0xFFFFE000) >> 13) & ~entry.mask) and (entry.g != 0 or entry.asid == (entry_hi & 0xFF))) {
            cp0_regs[CP0_INDEX_REG] = @intCast(index);
            break;
        }
    }
}

pub fn tlbr() void {
    const index = cp0_regs[CP0_INDEX_REG] & 0x3F;

    if (index < tlb.ENTRY_COUNT) {
        const entry = &tlb.entries[index];

        cp0_regs[CP0_PAGEMASK_REG] = entry.mask << 13;
        cp0_regs[CP0_ENTRYHI_REG] = (entry.vpn2 << 13) | entry.asid;
        cp0_regs[CP0_ENTRYLO0_REG] = (entry.pfn_even << 6) | (entry.c_even << 3) | (entry.d_even << 2) | (entry.v_even << 1) | entry.g;
        cp0_regs[CP0_ENTRYLO1_REG] = (entry.pfn_odd << 6) | (entry.c_odd << 3) | (entry.d_odd << 2) | (entry.v_odd << 1) | entry.g;
    }
}

pub fn tlbwi() void {
    const index = cp0_regs[CP0_INDEX_REG] & 0x3F;

    if (index < tlb.ENTRY_COUNT) {
        tlb_write(index);
    }
}

pub fn tlbwr() void {
    update_random();
    tlb_write(cp0_regs[CP0_RANDOM_REG]);
}

pub fn mfc0(register: u32) i64 {
    switch (register) {
        CP0_RANDOM_REG => {
            update_random();
            return se32(cp0_regs[register]);
        },
        CP0_COUNT_REG => {
            cp0_update_count();
            return se32(cp0_regs[register]);
        },
        CP0_UNUSED_7, CP0_UNUSED_21, CP0_UNUSED_22, CP0_UNUSED_23, CP0_UNUSED_24, CP0_UNUSED_25, CP0_UNUSED_31 => {
            return @bitCast(cp0_latch.*);
        },
        else => {
            return se32(cp0_regs[register & 31]);
        },
    }
}

pub fn eret() void {
    cp0_update_count();

    if ((cp0_regs[CP0_STATUS_REG] & CP0_STATUS_ERL) != 0) {
        state.hot.stop = 1;
    } else {
        cp0_regs[CP0_STATUS_REG] = cp0_regs[CP0_STATUS_REG] & ~CP0_STATUS_EXL;
        pc.* = cp0_regs[CP0_EPC_REG];
    }

    delay_slot = 0;
    interrupt.check_interrupt(CP0_CAUSE_IP2, bus.interrupt_pending());
    state.hot.pending_exception = 0;

    if (cycle_count.* >= 0) {
        interrupt.gen_interrupt();
    }
}

pub fn mtc0(register: u32, source: i64) void {
    var value = low32(source);

    cp0_latch.* = @bitCast(se32(value));

    switch (register) {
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

            if (cycle_count.* >= 0) {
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
            cycle_count.* = cycle_count.* +% @as(i32, @intCast(count_per_op));
            interrupt.add_event_count(interrupt.COMPARE_INT, value);
            cp0_regs[CP0_COUNT_REG] = cp0_regs[CP0_COUNT_REG] -% count_per_op;
            cycle_count.* = @bitCast(cp0_regs[CP0_COUNT_REG] -% interrupt.first_count());
            cp0_regs[CP0_COMPARE_REG] = value;
            cp0_regs[CP0_CAUSE_REG] = cp0_regs[CP0_CAUSE_REG] & ~CP0_CAUSE_IP7;
        },
        CP0_STATUS_REG => {
            value = value & ~@as(u32, 0x080000);
            if ((value & CP0_STATUS_FR) != (cp0_regs[CP0_STATUS_REG] & CP0_STATUS_FR)) {
                cp1.set_fr(value);
            }

            cp0_regs[CP0_STATUS_REG] = value;
            next();
            cp0_update_count();
            interrupt.check_interrupt(CP0_CAUSE_IP2, bus.interrupt_pending());

            if (cycle_count.* >= 0) {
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

    lo.* = @bitCast(result1 | (result2 << 32));
    hi.* = @bitCast((result3 & 0xFFFFFFFF) | (result4 << 32));
}

pub fn multiply_dword(a: i64, b: i64) void {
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
        hi.* = ~hi.*;

        if (lo.* == 0) {
            hi.* = hi.* +% 1;
        } else {
            lo.* = ~lo.* +% 1;
        }
    }
}

pub fn multiply_dword_unsigned(a: i64, b: i64) void {
    multiply_dword_unsigned_parts(@bitCast(a), @bitCast(b));
}

pub fn divide_dword(a: i64, b: i64) void {
    if (b != 0) {
        if (a == -9223372036854775808 and b == -1) {
            lo.* = a;
            hi.* = 0;
        } else {
            lo.* = @divTrunc(a, b);
            hi.* = @rem(a, b);
        }
    } else {
        if (a < 0) {
            lo.* = 1;
        } else {
            lo.* = -1;
        }

        hi.* = a;
    }
}

pub fn divide_dword_unsigned(signed_a: i64, signed_b: i64) void {
    const a: u64 = @bitCast(signed_a);
    const b: u64 = @bitCast(signed_b);

    if (b != 0) {
        lo.* = @bitCast(a / b);
        hi.* = @bitCast(a % b);
    } else {
        lo.* = -1;
        hi.* = signed_a;
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ regs, hi, lo, cp0_regs, cp0_latch, cycle_count, pc, &delay_slot, &next_interrupt, &count_per_op });
    stream.fields(.{ &state.hot.cp1_fcr0, &state.hot.cp1_fcr31, &state.hot.cp2_latch, &state.count_per_op, &state.count_per_op_denom_pot });
    interrupt.serialize(stream);
    tlb.serialize(stream);
    cp1.serialize(stream);
    if (stream.mode == .load) {
        cp1.set_fr(cp0_regs[CP0_STATUS_REG]);
        state.hot.stop = 0;
        runtime.rebuild();
    }
}
