const memory = @import("memory.zig");

pub const MODE_REG: usize = 0;
pub const CONFIG_REG: usize = 1;
pub const CURRENT_LOAD_REG: usize = 2;
pub const SELECT_REG: usize = 3;
pub const REFRESH_REG: usize = 4;
pub const LATENCY_REG: usize = 5;
pub const ERROR_REG: usize = 6;
pub const WERROR_REG: usize = 7;
pub const REGS_COUNT: usize = 8;

pub var regs: [REGS_COUNT]u32 = @splat(0);

fn reg_of(address: u32) usize {
    return (address & 0x1F) >> 2;
}

pub fn ram_address(address: u32) u32 {
    if ((address >> 20) == 0x3F) {
        return (address & 0x3FF) | (((address >> 10) & 0x1FF) << 11) | (((address >> 10) & 0x1FF) << 20);
    }

    return (address & 0x7FF) | (((address >> 11) & 0x1FF) << 11) | (((address >> 20) & 0x3F) << 20);
}

pub fn address_to_id_field(address: u32, swap_field: u8) u16 {
    const swap: u32 = swap_field;
    return @truncate((swap & ((address >> 11) & 0x1FF)) | (~swap & ((address >> 20) & 0x1FF)));
}

pub fn poweron() void {
    regs = @splat(0);
}

pub fn read_regs(address: u32) u32 {
    return regs[reg_of(address)];
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    memory.masked_write(&regs[reg_of(address)], value, mask);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &regs });
}
