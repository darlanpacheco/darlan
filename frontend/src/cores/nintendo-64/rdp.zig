const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const mi = @import("mi.zig");
const rdram = @import("rdram.zig");
const rsp = @import("rsp.zig");

pub const DPC_START_REG: usize = 0;
pub const DPC_END_REG: usize = 1;
pub const DPC_CURRENT_REG: usize = 2;
pub const DPC_STATUS_REG: usize = 3;
pub const DPC_CLOCK_REG: usize = 4;
pub const DPC_BUFBUSY_REG: usize = 5;
pub const DPC_PIPEBUSY_REG: usize = 6;
pub const DPC_TMEM_REG: usize = 7;
pub const DPC_REGS_COUNT: usize = 8;

pub const DPS_REGS_COUNT: usize = 4;

pub const STATUS_XBUS_DMEM_DMA: u32 = 0x001;
pub const STATUS_FREEZE: u32 = 0x002;
pub const STATUS_FLUSH: u32 = 0x004;
pub const STATUS_START_GCLK: u32 = 0x008;

const CLR_XBUS_DMEM_DMA: u32 = 0x001;
const SET_XBUS_DMEM_DMA: u32 = 0x002;
const CLR_FREEZE: u32 = 0x004;
const SET_FREEZE: u32 = 0x008;
const CLR_FLUSH: u32 = 0x010;
const SET_FLUSH: u32 = 0x020;
const CLR_CLOCK_CTR: u32 = 0x200;

fn no_command(_: u32, _: []const u32) void {}

pub var execute_command: *const fn (u32, []const u32) void = no_command;

pub var dpc: [DPC_REGS_COUNT]u32 = @splat(0);
var dps: [DPS_REGS_COUNT]u32 = @splat(0);

fn dpc_reg_of(address: u32) usize {
    return (address & 0x1F) >> 2;
}

fn dps_reg_of(address: u32) usize {
    return (address & 0xF) >> 2;
}

fn update_status(write: u32) void {
    if ((write & CLR_XBUS_DMEM_DMA) != 0) {
        dpc[DPC_STATUS_REG] = dpc[DPC_STATUS_REG] & ~STATUS_XBUS_DMEM_DMA;
    }

    if ((write & SET_XBUS_DMEM_DMA) != 0) {
        dpc[DPC_STATUS_REG] = dpc[DPC_STATUS_REG] | STATUS_XBUS_DMEM_DMA;
    }

    if ((write & CLR_FREEZE) != 0) {
        dpc[DPC_STATUS_REG] = dpc[DPC_STATUS_REG] & ~STATUS_FREEZE;
    }

    if ((write & SET_FREEZE) != 0) {
        dpc[DPC_STATUS_REG] = dpc[DPC_STATUS_REG] | STATUS_FREEZE;
    }

    if ((write & CLR_FLUSH) != 0) {
        dpc[DPC_STATUS_REG] = dpc[DPC_STATUS_REG] & ~STATUS_FLUSH;
    }

    if ((write & SET_FLUSH) != 0) {
        dpc[DPC_STATUS_REG] = dpc[DPC_STATUS_REG] | STATUS_FLUSH;
    }

    if ((write & CLR_CLOCK_CTR) != 0) {
        dpc[DPC_CLOCK_REG] = 0;
    }
}

pub fn poweron() void {
    dpc = @splat(0);
    dps = @splat(0);
    dpc[DPC_STATUS_REG] = STATUS_START_GCLK;
}

pub fn read_dpc(address: u32) u32 {
    return dpc[dpc_reg_of(address)];
}

pub fn write_dpc(address: u32, value: u32, mask: u32) void {
    const reg = dpc_reg_of(address);

    switch (reg) {
        DPC_STATUS_REG => {
            update_status(value & mask);
            return;
        },
        DPC_CURRENT_REG, DPC_CLOCK_REG, DPC_BUFBUSY_REG, DPC_PIPEBUSY_REG, DPC_TMEM_REG => {
            return;
        },
        else => {},
    }

    memory.masked_write(&dpc[reg], value, mask);

    if (reg == DPC_START_REG) {
        dpc[DPC_CURRENT_REG] = dpc[DPC_START_REG];
    } else if (reg == DPC_END_REG) {
        process_list();
        mi.signal_interrupt(mi.INTR_DP);
    }
}

pub fn read_dps(address: u32) u32 {
    const reg = dps_reg_of(address);

    if (reg < DPS_REGS_COUNT) {
        return dps[reg];
    }

    return 0;
}

pub fn write_dps(address: u32, value: u32, mask: u32) void {
    const reg = dps_reg_of(address);

    if (reg < DPS_REGS_COUNT) {
        memory.masked_write(&dps[reg], value, mask);
    }
}

fn command_words(command: u32) u32 {
    return switch (command) {
        0x08 => 4,
        0x09 => 6,
        0x0A, 0x0C => 12,
        0x0B, 0x0D => 14,
        0x0E => 20,
        0x0F => 22,
        0x24, 0x25 => 2,
        else => 1,
    };
}

fn source_word(address: u32, xbus: bool) u32 {
    if (xbus) {
        return rsp.word(address & 0xFFC);
    }

    return rdram.dram[(address & 0x7FFFFC) >> 2];
}

pub fn process_list() void {
    const xbus = (dpc[DPC_STATUS_REG] & STATUS_XBUS_DMEM_DMA) != 0;
    var current = dpc[DPC_CURRENT_REG] & 0xFFFFF8;
    const end = dpc[DPC_END_REG] & 0xFFFFF8;
    var buffer: [52]u32 = undefined;

    for (0..0x100000) |_| {
        if (current >= end) {
            break;
        }

        const first = source_word(current, xbus);
        const command = (first >> 24) & 0x3F;
        const size = command_words(command) * 8;

        if (current + size > end) {
            break;
        }

        for (0..size / 4) |index| {
            buffer[index] = source_word(current + @as(u32, @intCast(index * 4)), xbus);
        }

        execute_command(command, buffer[0 .. size / 4]);

        if (command == 0x29) {
            mi.signal_interrupt(mi.INTR_DP);
        }

        current = current + size;
    }

    dpc[DPC_CURRENT_REG] = current;
}

pub fn interrupt_event() void {
    mi.raise_interrupt(mi.INTR_DP);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &dpc, &dps });
}
