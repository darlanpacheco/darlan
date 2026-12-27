const memory = @import("memory.zig");
const ri = @import("ri.zig");

pub const CONFIG_REG: usize = 0;
pub const DEVICE_ID_REG: usize = 1;
pub const DELAY_REG: usize = 2;
pub const MODE_REG: usize = 3;
pub const REF_INTERVAL_REG: usize = 4;
pub const REF_ROW_REG: usize = 5;
pub const RAS_INTERVAL_REG: usize = 6;
pub const MIN_INTERVAL_REG: usize = 7;
pub const ADDR_SELECT_REG: usize = 8;
pub const DEVICE_MANUF_REG: usize = 9;
pub const REGS_COUNT: usize = 10;

pub const MODULES_MAX: usize = 8;
pub const DRAM_SIZE: u32 = 0x800000;

const BROADCAST_ADDRESS_MASK: u32 = 0x00080000;
const MODE_CE_MASK: u32 = 0x80000000;

pub var dram: [DRAM_SIZE / 4]u32 = @splat(0);
var regs: [MODULES_MAX][REGS_COUNT]u32 = @splat(@splat(0));
var corrupted: bool = false;

fn modules_count() usize {
    return DRAM_SIZE / 0x200000;
}

fn reg_of(address: u32) usize {
    return (address & 0x3FF) >> 2;
}

fn dram_index(address: u32) usize {
    return (address & 0xFFFFFF) >> 2;
}

fn cc_value(mode: u32) u32 {
    return ((mode & 0x00000040) >> 6) | ((mode & 0x00004000) >> 13) | ((mode & 0x00400000) >> 20) | ((mode & 0x00000080) >> 4) | ((mode & 0x00008000) >> 11) | ((mode & 0x00800000) >> 18);
}

fn id_field_value(device_id: u32) u16 {
    return @truncate((((device_id >> 26) & 0x3F) << 0) | (((device_id >> 23) & 0x01) << 6) | (((device_id >> 8) & 0xFF) << 7) | (((device_id >> 7) & 0x01) << 15));
}

fn swap_field_value(address_select: u32) u8 {
    return @truncate((((address_select >> 25) & 0x7F) << 0) | (((address_select >> 15) & 0x01) << 7));
}

fn get_module(address: u32) usize {
    for (0..modules_count()) |module| {
        const field = ri.address_to_id_field(ri.ram_address(address), swap_field_value(regs[module][ADDR_SELECT_REG]));

        if (field == id_field_value(regs[module][DEVICE_ID_REG])) {
            return module;
        }
    }

    return MODULES_MAX;
}

fn is_corrupting(mode_register: u32) bool {
    const mode = mode_register ^ 0xC0C0C0C0;
    return (mode & MODE_CE_MASK) != 0 and cc_value(mode) == 0;
}

pub fn poweron() void {
    regs = @splat(@splat(0));
    @memset(&dram, 0);
    corrupted = false;

    for (0..modules_count()) |module| {
        regs[module][CONFIG_REG] = 0xB5190010;
        regs[module][DEVICE_ID_REG] = 0x00000000;
        regs[module][DELAY_REG] = 0x230B0223;
        regs[module][MODE_REG] = 0xC4C0C0C0;
        regs[module][REF_ROW_REG] = 0x00000000;
        regs[module][MIN_INTERVAL_REG] = 0x0040C0E0;
        regs[module][ADDR_SELECT_REG] = 0x00000000;
        regs[module][DEVICE_MANUF_REG] = 0x00000500;
    }
}

pub fn read_regs(address: u32) u32 {
    if ((address & BROADCAST_ADDRESS_MASK) != 0) {
        return 0;
    }

    const module = get_module(address);

    if (module == MODULES_MAX) {
        return 0;
    }

    const reg = reg_of(address);
    var value: u32 = 0;

    if (reg < REGS_COUNT) {
        value = regs[module][reg];
    }

    if (reg == MODE_REG) {
        value = value ^ 0xC0C0C0C0;
    }

    return value;
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    const reg = reg_of(address);

    if (reg >= REGS_COUNT) {
        return;
    }

    if ((address & BROADCAST_ADDRESS_MASK) != 0) {
        for (0..modules_count()) |module| {
            memory.masked_write(&regs[module][reg], value, mask);
        }
    } else {
        const module = get_module(address);

        if (module != MODULES_MAX) {
            memory.masked_write(&regs[module][reg], value, mask);
        }
    }

    if (reg == MODE_REG) {
        var any = false;

        for (0..modules_count()) |module| {
            if (is_corrupting(regs[module][MODE_REG])) {
                any = true;
            }
        }

        corrupted = any;
    }
}

pub fn read_byte(address: u32) u8 {
    const shift: u5 = @truncate((3 - (address & 3)) * 8);
    return @truncate(dram[dram_index(address)] >> shift);
}

pub fn write_byte(address: u32, value: u8) void {
    const shift: u5 = @truncate((3 - (address & 3)) * 8);
    const index = dram_index(address);
    dram[index] = (dram[index] & ~(@as(u32, 0xFF) << shift)) | (@as(u32, value) << shift);
}

pub fn read_dram(address: u32) u32 {
    if (corrupted) {
        const module = get_module(address);

        if (module == MODULES_MAX) {
            return 0;
        }

        if (is_corrupting(regs[module][MODE_REG])) {
            return 0;
        }
    }

    if (address < DRAM_SIZE) {
        return dram[dram_index(address)];
    }

    return 0;
}

pub fn write_dram(address: u32, value: u32, mask: u32) void {
    if (address < DRAM_SIZE) {
        memory.masked_write(&dram[dram_index(address)], value, mask);
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &dram, &regs, &corrupted });
}
