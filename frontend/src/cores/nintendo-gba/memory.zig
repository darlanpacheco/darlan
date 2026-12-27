const std = @import("std");
const arm7 = @import("cpu.zig").arm7;
const gba = @import("gba.zig");
const io = @import("io.zig");
const video = @import("video.zig");
const savedata = @import("savedata.zig");
const gpio = @import("gpio.zig");
const dma = @import("dma.zig");
const bios = @import("bios_data.zig");
const timing = @import("timing.zig");

pub const REGION_BIOS: u32 = 0x0;
pub const REGION_EWRAM: u32 = 0x2;
pub const REGION_IWRAM: u32 = 0x3;
pub const REGION_IO: u32 = 0x4;
pub const REGION_PALETTE_RAM: u32 = 0x5;
pub const REGION_VRAM: u32 = 0x6;
pub const REGION_OAM: u32 = 0x7;
pub const REGION_ROM0: u32 = 0x8;
pub const REGION_ROM0_EX: u32 = 0x9;
pub const REGION_ROM1: u32 = 0xA;
pub const REGION_ROM1_EX: u32 = 0xB;
pub const REGION_ROM2: u32 = 0xC;
pub const REGION_ROM2_EX: u32 = 0xD;
pub const REGION_SRAM: u32 = 0xE;
pub const REGION_SRAM_MIRROR: u32 = 0xF;
pub const REGION_NONE: u32 = 0xFFFFFFFF;

pub const BASE_EWRAM: u32 = 0x02000000;
pub const BASE_ROM0: u32 = 0x08000000;

pub const SIZE_BIOS: u32 = 0x00004000;
pub const SIZE_EWRAM: u32 = 0x00040000;
pub const SIZE_IWRAM: u32 = 0x00008000;
pub const SIZE_PALETTE_RAM: u32 = 0x00000400;
pub const SIZE_VRAM: u32 = 0x00018000;
pub const SIZE_OAM: u32 = 0x00000400;
pub const SIZE_ROM0: u32 = 0x02000000;
pub const SIZE_SRAM: u32 = 0x00008000;
pub const SIZE_SRAM512: u32 = 0x00010000;

const OFFSET_MASK: u32 = 0x00FFFFFF;
const BASE_OFFSET: u5 = 24;

const ROM_SIZE_CLASSIC_NES: usize = 0x00100000;
const ROM_SIZE_CLASSIC_NES_MIRRORED: usize = 0x00400000;

const VSTALL_A2: u32 = 0x100;
const VSTALL_A3: u32 = 0x200;
const VSTALL_B: u32 = 0x400;

const base_waitstates = [16]i32{ 0, 0, 2, 0, 0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 0 };
const base_waitstates_32 = [16]i32{ 0, 0, 5, 0, 0, 1, 1, 0, 7, 7, 9, 9, 13, 13, 9, 0 };
const base_waitstates_sequential = [16]i32{ 0, 0, 2, 0, 0, 0, 0, 0, 2, 2, 4, 4, 8, 8, 4, 0 };
const base_waitstates_sequential_32 = [16]i32{ 0, 0, 5, 0, 0, 1, 1, 0, 5, 5, 9, 9, 17, 17, 9, 0 };
const rom_waitstates = [4]i32{ 4, 3, 2, 8 };
const rom_waitstates_sequential = [6]i32{ 2, 1, 4, 1, 8, 1 };

const deadbeef = [4]u8{ 0x10, 0xB7, 0x10, 0xE7 };

const stall_table = [32]u32{
    t4(0) | VSTALL_A3, t4(1) | VSTALL_A3, t4(2) | VSTALL_A2, t4(3) | VSTALL_A2 | VSTALL_B,
    t4(0) | VSTALL_A3, t4(1) | VSTALL_A3, t4(2) | VSTALL_A2, t4(3) | VSTALL_A2 | VSTALL_B,
    VSTALL_A3,         VSTALL_A3,         VSTALL_A2,         VSTALL_A2 | VSTALL_B,
    t8(0) | VSTALL_A3, t8(1) | VSTALL_A3, t8(2) | VSTALL_A2, t8(3) | VSTALL_A2 | VSTALL_B,
    VSTALL_A3,         VSTALL_A3,         VSTALL_A2,         VSTALL_A2 | VSTALL_B,
    t4(0) | VSTALL_A3, t4(1) | VSTALL_A3, t4(2) | VSTALL_A2, t4(3) | VSTALL_A2 | VSTALL_B,
    VSTALL_A3,         VSTALL_A3,         VSTALL_A2,         VSTALL_A2 | VSTALL_B,
    t8(0) | VSTALL_A3, t8(1) | VSTALL_A3, t8(2) | VSTALL_A2, t8(3) | VSTALL_A2 | VSTALL_B,
};

fn t4(x: u5) u32 {
    return @as(u32, 0x011) << x;
}

fn t8(x: u5) u32 {
    return @as(u32, 0x010) << x;
}

pub var wram: [SIZE_EWRAM]u8 align(4) = @splat(0);
pub var iwram: [SIZE_IWRAM]u8 align(4) = @splat(0);
pub var rom: []u8 = &.{};
pub var rom_size: u32 = 0;
pub var rom_mask: u32 = 0;

pub var waitstates_sequential_32: [256]i32 = @splat(0);
pub var waitstates_sequential_16: [256]i32 = @splat(0);
pub var waitstates_nonsequential_32: [256]i32 = @splat(0);
pub var waitstates_nonsequential_16: [256]i32 = @splat(0);

pub var active_region: u32 = REGION_NONE;
pub var prefetch: bool = false;
pub var last_prefetched_pc: u32 = 0;
pub var bios_prefetch: u32 = 0;

pub fn get_cpu_memory() arm7.Memory {
    return .{
        .load32 = &load32,
        .load16 = &load16,
        .load8 = &load8,
        .store32 = &store32,
        .store16 = &store16,
        .store8 = &store8,
        .load_multiple = &load_multiple,
        .store_multiple = &store_multiple,
        .stall = &stall,
        .set_active_region = &set_active_region,
        .active_region = &deadbeef,
        .active_mask = 0,
        .active_sequential_32 = 0,
        .active_sequential_16 = 0,
        .active_nonsequential_32 = 0,
        .active_nonsequential_16 = 0,
    };
}

pub fn start() void {
    for (0..16) |index| {
        waitstates_nonsequential_16[index] = base_waitstates[index];
        waitstates_sequential_16[index] = base_waitstates_sequential[index];
        waitstates_nonsequential_32[index] = base_waitstates_32[index];
        waitstates_sequential_32[index] = base_waitstates_sequential_32[index];
    }

    active_region = REGION_NONE;
    bios_prefetch = 0;
}

pub fn stop() void {
    if (rom.len > 0) {
        std.heap.page_allocator.free(rom);
    }

    rom = &.{};
    rom_size = 0;
    rom_mask = 0;
}

pub fn reset() void {
    if (rom.len > 0) {
        @memset(&wram, 0);
    }

    @memset(&iwram, 0);
    @memset(&io.registers, 0);

    adjust_waitstates(0);
    adjust_ewram_waitstates(0x0D00);

    active_region = REGION_NONE;
    prefetch = false;
    last_prefetched_pc = 0;

    savedata.reset();
    gpio.reset();
    dma.reset();
}

pub fn load_rom(data: []const u8) void {
    stop();

    var size = data.len;
    if (size > SIZE_ROM0) {
        size = SIZE_ROM0;
    }

    var buffer_size = size;
    if (size == ROM_SIZE_CLASSIC_NES) {
        buffer_size = ROM_SIZE_CLASSIC_NES_MIRRORED;
    } else if (@popCount(size) != 1) {
        buffer_size = SIZE_ROM0;
    }

    rom = if (std.heap.page_allocator.alloc(u8, buffer_size)) |unwrapped| unwrapped else |_| @panic("rom memory error");
    @memset(rom, 0);
    @memcpy(rom[0..size], data[0..size]);

    if (size == ROM_SIZE_CLASSIC_NES) {
        for (1..4) |mirror| {
            @memcpy(rom[mirror * size .. (mirror + 1) * size], data[0..size]);
        }
    }

    rom_size = @intCast(buffer_size);
    rom_mask = @intCast(std.math.ceilPowerOfTwoAssert(usize, buffer_size) - 1);
}

pub fn read_16(bytes: []const u8, offset: u32) u32 {
    return @as(u32, bytes[offset]) | (@as(u32, bytes[offset + 1]) << 8);
}

pub fn read_32(bytes: []const u8, offset: u32) u32 {
    return @as(u32, bytes[offset]) | (@as(u32, bytes[offset + 1]) << 8) | (@as(u32, bytes[offset + 2]) << 16) | (@as(u32, bytes[offset + 3]) << 24);
}

pub fn write_16(bytes: []u8, offset: u32, value: u32) void {
    bytes[offset] = @truncate(value);
    bytes[offset + 1] = @truncate(value >> 8);
}

pub fn write_32(bytes: []u8, offset: u32, value: u32) void {
    bytes[offset] = @truncate(value);
    bytes[offset + 1] = @truncate(value >> 8);
    bytes[offset + 2] = @truncate(value >> 16);
    bytes[offset + 3] = @truncate(value >> 24);
}

fn get_region(address: u32) u32 {
    return address >> BASE_OFFSET;
}

fn get_video_mode() u32 {
    return io.registers[io.REG_DISPCNT] & 7;
}

fn get_vram_limit() u32 {
    if (get_video_mode() >= 3) {
        return 0x00014000;
    }

    return 0x00010000;
}

fn is_vram_hole(address: u32) bool {
    return address & (SIZE_VRAM | 0x00014000) == SIZE_VRAM and get_video_mode() >= 3;
}

fn update_active_cycles(cpu: *arm7.Cpu) void {
    if (active_region == REGION_NONE) {
        return;
    }

    cpu.memory.active_sequential_32 = waitstates_sequential_32[active_region];
    cpu.memory.active_sequential_16 = waitstates_sequential_16[active_region];
    cpu.memory.active_nonsequential_32 = waitstates_nonsequential_32[active_region];
    cpu.memory.active_nonsequential_16 = waitstates_nonsequential_16[active_region];
}

fn set_active_region(cpu: *arm7.Cpu, address: u32) void {
    const new_region = get_region(address);

    last_prefetched_pc = 0;

    if (new_region == active_region) {
        if (arm7.get_flag(cpu, arm7.PSR_T)) {
            cpu.memory.active_mask = cpu.memory.active_mask | arm7.WORD_SIZE_THUMB;
        } else {
            cpu.memory.active_mask = cpu.memory.active_mask & ~@as(u32, 3);
        }
        if (new_region < REGION_ROM0 or (address & (SIZE_ROM0 - 1)) < rom_size) {
            return;
        }
    }

    if (active_region == REGION_BIOS) {
        bios_prefetch = cpu.prefetch[1];
    }

    active_region = new_region;

    switch (new_region) {
        REGION_BIOS => {
            cpu.memory.active_region = &bios.hle_bios;
            cpu.memory.active_mask = SIZE_BIOS - 1;
        },
        REGION_EWRAM => {
            cpu.memory.active_region = &wram;
            cpu.memory.active_mask = SIZE_EWRAM - 1;
        },
        REGION_IWRAM => {
            cpu.memory.active_region = &iwram;
            cpu.memory.active_mask = SIZE_IWRAM - 1;
        },
        REGION_PALETTE_RAM => {
            cpu.memory.active_region = &video.palette;
            cpu.memory.active_mask = SIZE_PALETTE_RAM - 1;
        },
        REGION_VRAM => {
            if (address & 0x10000 != 0) {
                cpu.memory.active_region = video.vram[0x10000..].ptr;
                cpu.memory.active_mask = 0x00007FFF;
            } else {
                cpu.memory.active_region = &video.vram;
                cpu.memory.active_mask = 0x0000FFFF;
            }
        },
        REGION_OAM => {
            cpu.memory.active_region = &video.oam;
            cpu.memory.active_mask = SIZE_OAM - 1;
        },
        REGION_ROM0, REGION_ROM0_EX, REGION_ROM1, REGION_ROM1_EX, REGION_ROM2, REGION_ROM2_EX => {
            if ((address & (SIZE_ROM0 - 1)) < rom_size) {
                cpu.memory.active_region = rom.ptr;
                cpu.memory.active_mask = rom_mask;
            } else {
                set_dead_region(cpu);
                return;
            }
        },
        else => {
            set_dead_region(cpu);
            return;
        },
    }

    update_active_cycles(cpu);

    if (arm7.get_flag(cpu, arm7.PSR_T)) {
        cpu.memory.active_mask = cpu.memory.active_mask & ~@as(u32, 1);
    } else {
        cpu.memory.active_mask = cpu.memory.active_mask & ~@as(u32, 3);
    }
}

fn set_dead_region(cpu: *arm7.Cpu) void {
    active_region = REGION_NONE;
    cpu.memory.active_region = &deadbeef;
    cpu.memory.active_mask = 0;
}

pub fn load_bad(cpu: *arm7.Cpu) u32 {
    var width = arm7.WORD_SIZE_ARM;
    if (cpu.execution_mode == .thumb) {
        width = arm7.WORD_SIZE_THUMB;
    }

    if (gba.performing_dma != 0 or cpu.registers[arm7.REGISTER_PC] -% gba.dma_pc == width) {
        return gba.bus;
    }

    var value = cpu.prefetch[1];

    if (cpu.execution_mode == .thumb) {
        const region = get_region(cpu.registers[arm7.REGISTER_PC]);

        if (region == REGION_BIOS or region == REGION_OAM) {
            value = (value << 16) | cpu.prefetch[0];
        } else if (region == REGION_IWRAM) {
            if (cpu.registers[arm7.REGISTER_PC] & 2 != 0) {
                value = (value << 16) | cpu.prefetch[0];
            } else {
                value = value | (cpu.prefetch[0] << 16);
            }
        } else {
            value = value | (value << 16);
        }
    }

    return value;
}

fn load_bios_32(cpu: *arm7.Cpu, address: u32) u32 {
    if (address >= SIZE_BIOS) {
        return load_bad(cpu);
    }
    if (active_region == REGION_BIOS) {
        return read_32(&bios.hle_bios, address & ~@as(u32, 3));
    }

    return bios_prefetch;
}

fn load_vram_32(address: u32, wait: *i32) u32 {
    var value: u32 = 0;

    if ((address & 0x0001FFFF) >= SIZE_VRAM) {
        if (!is_vram_hole(address)) {
            value = read_32(&video.vram, address & 0x00017FFC);
        }
    } else {
        value = read_32(&video.vram, address & 0x0001FFFC);
    }

    wait.* = wait.* + 1;

    if (video.stall_mask != 0 and (address & 0x0001FFFF) < get_vram_limit()) {
        wait.* = wait.* + stall_vram(wait.*, 1);
    }

    return value;
}

fn load_cart_32(address: u32) u32 {
    if ((address & (SIZE_ROM0 - 4)) < rom_size) {
        return read_32(rom, address & (SIZE_ROM0 - 4));
    }

    const aligned = address & ~@as(u32, 3);
    return ((aligned >> 1) & 0xFFFF) | (((aligned +% 2) >> 1) << 16);
}

fn load_sram_32(cpu: *arm7.Cpu, address: u32) u32 {
    var value = load8_counted(cpu, address, null);
    value = value | (value << 8);
    value = value | (value << 16);

    return value;
}

fn load_word(cpu: *arm7.Cpu, address: u32, waitstates: *const [256]i32, wait: *i32) u32 {
    switch (get_region(address)) {
        REGION_BIOS => return load_bios_32(cpu, address),
        REGION_EWRAM => {
            wait.* = wait.* + waitstates[REGION_EWRAM];
            return read_32(&wram, address & (SIZE_EWRAM - 4));
        },
        REGION_IWRAM => return read_32(&iwram, address & (SIZE_IWRAM - 4)),
        REGION_IO => return io.read(address & OFFSET_MASK & ~@as(u32, 3)) | (io.read((address & OFFSET_MASK & ~@as(u32, 1)) | 2) << 16),
        REGION_PALETTE_RAM => {
            wait.* = wait.* + waitstates[REGION_PALETTE_RAM];
            return read_32(&video.palette, address & (SIZE_PALETTE_RAM - 4));
        },
        REGION_VRAM => return load_vram_32(address, wait),
        REGION_OAM => return read_32(&video.oam, address & (SIZE_OAM - 4)),
        REGION_ROM0, REGION_ROM0_EX, REGION_ROM1, REGION_ROM1_EX, REGION_ROM2, REGION_ROM2_EX => {
            wait.* = wait.* + waitstates[get_region(address)];
            return load_cart_32(address);
        },
        REGION_SRAM, REGION_SRAM_MIRROR => {
            wait.* = waitstates_nonsequential_16[get_region(address)];
            return load_sram_32(cpu, address);
        },
        else => return load_bad(cpu),
    }
}

fn finish_access(cpu: *arm7.Cpu, address: u32, wait: i32, counter: ?*i32) void {
    const target = if (counter) |unwrapped| unwrapped else return;

    var total = wait;
    if (address < BASE_ROM0) {
        total = stall(cpu, total);
    }

    target.* = target.* + total;
}

// Only work RAM and the cartridge ROM read the same until an event: the rest keeps the idle loop skip off.
fn watch_load(cpu: *arm7.Cpu, address: u32) void {
    const region = address >> 24;
    const gpio_port = (address & 0x01FFFFFF) -% 0xC4 < 6;
    if (!(region == 2 or region == 3 or (region >= 8 and region <= 12 and !gpio_port))) {
        cpu.idle_busy = true;
    }
}

fn load32(cpu: *arm7.Cpu, address: u32, counter: *i32) u32 {
    watch_load(cpu, address);
    return load32_counted(cpu, address, counter);
}

pub fn load32_counted(cpu: *arm7.Cpu, address: u32, counter: ?*i32) u32 {
    var wait: i32 = 0;
    const value = load_word(cpu, address, &waitstates_nonsequential_32, &wait);

    finish_access(cpu, address, wait + 2, counter);

    return arm7.rotate_right(value, (address & 3) << 3);
}

fn load16(cpu: *arm7.Cpu, address: u32, counter: *i32) u32 {
    watch_load(cpu, address);
    return load16_counted(cpu, address, counter);
}

pub fn load16_counted(cpu: *arm7.Cpu, address: u32, counter: ?*i32) u32 {
    var value: u32 = 0;
    var wait: i32 = 0;
    const region = get_region(address);

    switch (region) {
        REGION_BIOS => {
            if (address < SIZE_BIOS) {
                if (active_region == REGION_BIOS) {
                    value = read_16(&bios.hle_bios, address & ~@as(u32, 1));
                } else {
                    value = (bios_prefetch >> @intCast((address & 2) * 8)) & 0xFFFF;
                }
            } else {
                value = (load_bad(cpu) >> @intCast((address & 2) * 8)) & 0xFFFF;
            }
        },
        REGION_EWRAM => {
            value = read_16(&wram, address & (SIZE_EWRAM - 2));
            wait = waitstates_nonsequential_16[REGION_EWRAM];
        },
        REGION_IWRAM => value = read_16(&iwram, address & (SIZE_IWRAM - 2)),
        REGION_IO => value = io.read(address & (OFFSET_MASK - 1)),
        REGION_PALETTE_RAM => value = read_16(&video.palette, address & (SIZE_PALETTE_RAM - 2)),
        REGION_VRAM => {
            if ((address & 0x0001FFFF) >= SIZE_VRAM) {
                if (!is_vram_hole(address)) {
                    value = read_16(&video.vram, address & 0x00017FFE);
                }
            } else {
                value = read_16(&video.vram, address & 0x0001FFFE);
            }
            if (!is_vram_hole(address) and video.stall_mask != 0 and (address & 0x0001FFFF) < get_vram_limit()) {
                wait = wait + stall_vram(wait, 0);
            }
        },
        REGION_OAM => value = read_16(&video.oam, address & (SIZE_OAM - 2)),
        REGION_ROM0, REGION_ROM0_EX, REGION_ROM1, REGION_ROM1_EX, REGION_ROM2 => {
            wait = waitstates_nonsequential_16[region];
            if ((address & (SIZE_ROM0 - 2)) < rom_size) {
                value = read_16(rom, address & (SIZE_ROM0 - 2));
            } else {
                value = (address >> 1) & 0xFFFF;
            }
        },
        REGION_ROM2_EX => {
            wait = waitstates_nonsequential_16[region];
            if (savedata.is_eeprom()) {
                value = savedata.read_eeprom();
            } else if ((address & (SIZE_ROM0 - 2)) < rom_size) {
                value = read_16(rom, address & (SIZE_ROM0 - 2));
            } else {
                value = (address >> 1) & 0xFFFF;
            }
        },
        REGION_SRAM, REGION_SRAM_MIRROR => {
            wait = waitstates_nonsequential_16[region];
            value = load8_counted(cpu, address, null);
            value = value | (value << 8);
        },
        else => value = (load_bad(cpu) >> @intCast((address & 2) * 8)) & 0xFFFF,
    }

    finish_access(cpu, address, wait + 2, counter);

    return arm7.rotate_right(value, (address & 1) << 3);
}

fn load8(cpu: *arm7.Cpu, address: u32, counter: *i32) u32 {
    watch_load(cpu, address);
    return load8_counted(cpu, address, counter);
}

pub fn load8_counted(cpu: *arm7.Cpu, address: u32, counter: ?*i32) u32 {
    var value: u32 = 0;
    var wait: i32 = 0;
    const region = get_region(address);

    switch (region) {
        REGION_BIOS => {
            if (address < SIZE_BIOS) {
                if (active_region == REGION_BIOS) {
                    value = bios.hle_bios[address];
                } else {
                    value = (bios_prefetch >> @intCast((address & 3) * 8)) & 0xFF;
                }
            } else {
                value = (load_bad(cpu) >> @intCast((address & 3) * 8)) & 0xFF;
            }
        },
        REGION_EWRAM => {
            value = wram[address & (SIZE_EWRAM - 1)];
            wait = waitstates_nonsequential_16[REGION_EWRAM];
        },
        REGION_IWRAM => value = iwram[address & (SIZE_IWRAM - 1)],
        REGION_IO => value = (io.read(address & 0xFFFE) >> @intCast((address & 1) << 3)) & 0xFF,
        REGION_PALETTE_RAM => value = video.palette[address & (SIZE_PALETTE_RAM - 1)],
        REGION_VRAM => {
            if ((address & 0x0001FFFF) >= SIZE_VRAM) {
                if (!is_vram_hole(address)) {
                    value = video.vram[address & 0x00017FFF];
                }
            } else {
                value = video.vram[address & 0x0001FFFF];
            }
            if (!is_vram_hole(address) and video.stall_mask != 0) {
                wait = wait + stall_vram(wait, 0);
            }
        },
        REGION_OAM => value = video.oam[address & (SIZE_OAM - 1)],
        REGION_ROM0, REGION_ROM0_EX, REGION_ROM1, REGION_ROM1_EX, REGION_ROM2, REGION_ROM2_EX => {
            wait = waitstates_nonsequential_16[region];
            if ((address & (SIZE_ROM0 - 1)) < rom_size) {
                value = rom[address & (SIZE_ROM0 - 1)];
            } else {
                value = ((address >> 1) >> @intCast((address & 1) * 8)) & 0xFF;
            }
        },
        REGION_SRAM, REGION_SRAM_MIRROR => {
            wait = waitstates_nonsequential_16[region];
            value = load_save_byte(address);
        },
        else => value = (load_bad(cpu) >> @intCast((address & 3) * 8)) & 0xFF,
    }

    finish_access(cpu, address, wait + 2, counter);

    return value;
}

fn load_save_byte(address: u32) u32 {
    if (savedata.kind == .autodetect) {
        savedata.start_sram();
    }

    if (gba.performing_dma == 1) {
        return 0;
    }

    if (savedata.kind == .sram) {
        return savedata.data[address & (SIZE_SRAM - 1)];
    }
    if (savedata.kind == .flash512 or savedata.kind == .flash1m) {
        return savedata.read_flash(address) & 0xFF;
    }
    if (savedata.kind == .sram512) {
        return savedata.data[address & (SIZE_SRAM512 - 1)];
    }

    return 0xFF;
}

fn store_palette_32(address: u32, value: u32) void {
    const offset = address & (SIZE_PALETTE_RAM - 4);

    if (read_32(&video.palette, offset) != value) {
        write_32(&video.palette, offset, value);
        video.write_palette(offset + 2, value >> 16);
        video.write_palette(offset, value & 0xFFFF);
    }
}

fn store_vram_32(address: u32, value: u32, wait: *i32) void {
    var offset: u32 = 0;
    var writes = true;

    if ((address & 0x0001FFFF) >= SIZE_VRAM) {
        writes = !is_vram_hole(address);
        offset = address & 0x00017FFC;
    } else {
        offset = address & 0x0001FFFC;
    }

    if (writes and read_32(&video.vram, offset) != value) {
        write_32(&video.vram, offset, value);
        video.write_vram(offset + 2);
        video.write_vram(offset);
    }

    wait.* = wait.* + 1;

    if (video.stall_mask != 0 and (address & 0x0001FFFF) < get_vram_limit()) {
        wait.* = wait.* + stall_vram(wait.*, 1);
    }
}

fn store_oam_32(address: u32, value: u32) void {
    const offset = address & (SIZE_OAM - 4);

    if (read_32(&video.oam, offset) != value) {
        write_32(&video.oam, offset, value);
        video.write_oam(offset >> 1);
        video.write_oam((offset >> 1) + 1);
    }
}

fn store_word(cpu: *arm7.Cpu, address: u32, value: u32, waitstates: *const [256]i32, wait: *i32, counter: ?*i32) void {
    switch (get_region(address)) {
        REGION_EWRAM => {
            write_32(&wram, address & (SIZE_EWRAM - 4), value);
            wait.* = wait.* + waitstates[REGION_EWRAM];
        },
        REGION_IWRAM => write_32(&iwram, address & (SIZE_IWRAM - 4), value),
        REGION_IO => io.write32(address & (OFFSET_MASK - 3), value),
        REGION_PALETTE_RAM => {
            store_palette_32(address, value);
            wait.* = wait.* + waitstates[REGION_PALETTE_RAM];
        },
        REGION_VRAM => store_vram_32(address, value, wait),
        REGION_OAM => store_oam_32(address, value),
        REGION_ROM0, REGION_ROM0_EX, REGION_ROM1, REGION_ROM1_EX, REGION_ROM2, REGION_ROM2_EX => {
            wait.* = wait.* + waitstates[get_region(address)];
        },
        REGION_SRAM, REGION_SRAM_MIRROR => {
            store8_counted(cpu, address, value >> @intCast(8 * (address & 3)), counter);
        },
        else => {},
    }
}

fn store32(cpu: *arm7.Cpu, address: u32, value: u32, counter: *i32) void {
    cpu.idle_busy = true;
    store32_counted(cpu, address, value, counter);
}

pub fn store32_counted(cpu: *arm7.Cpu, address: u32, value: u32, counter: ?*i32) void {
    var wait: i32 = 0;

    store_word(cpu, address, value, &waitstates_nonsequential_32, &wait, counter);

    finish_access(cpu, address, wait + 1, counter);
}

fn store16(cpu: *arm7.Cpu, address: u32, value: u32, counter: *i32) void {
    cpu.idle_busy = true;
    store16_counted(cpu, address, value & 0xFFFF, counter);
}

pub fn store16_counted(cpu: *arm7.Cpu, address: u32, value: u32, counter: ?*i32) void {
    var wait: i32 = 0;
    const region = get_region(address);

    switch (region) {
        REGION_EWRAM => {
            write_16(&wram, address & (SIZE_EWRAM - 2), value);
            wait = waitstates_nonsequential_16[REGION_EWRAM];
        },
        REGION_IWRAM => write_16(&iwram, address & (SIZE_IWRAM - 2), value),
        REGION_IO => io.write(address & (OFFSET_MASK - 1), value),
        REGION_PALETTE_RAM => {
            const offset = address & (SIZE_PALETTE_RAM - 2);
            if (read_16(&video.palette, offset) != value) {
                write_16(&video.palette, offset, value);
                video.write_palette(offset, value);
            }
        },
        REGION_VRAM => {
            var writes = true;
            var offset: u32 = 0;

            if ((address & 0x0001FFFF) >= SIZE_VRAM) {
                writes = !is_vram_hole(address);
                offset = address & 0x00017FFE;
            } else {
                offset = address & 0x0001FFFE;
            }

            if (writes) {
                if (read_16(&video.vram, offset) != value) {
                    write_16(&video.vram, offset, value);
                    video.write_vram(offset);
                }
                if (video.stall_mask != 0 and (address & 0x0001FFFF) < get_vram_limit()) {
                    wait = wait + stall_vram(wait, 0);
                }
            }
        },
        REGION_OAM => {
            const offset = address & (SIZE_OAM - 2);
            if (read_16(&video.oam, offset) != value) {
                write_16(&video.oam, offset, value);
                video.write_oam(offset >> 1);
            }
        },
        REGION_ROM0 => {
            if (gpio.is_register(address & 0xFFFFFE)) {
                if (gpio.devices & gpio.DEVICE_GPIO != 0) {
                    gpio.write(address & 0xFFFFFE, value);
                }
            }
        },
        REGION_ROM2_EX => {
            if (savedata.kind == .autodetect) {
                savedata.start_eeprom();
            }
            if (savedata.is_eeprom()) {
                savedata.write_eeprom(value, 1);
            }
        },
        REGION_SRAM, REGION_SRAM_MIRROR => {
            var byte = value;
            if (address & 1 != 0) {
                byte = value >> 8;
            }
            store8_counted(cpu, address, byte, counter);
        },
        else => {},
    }

    finish_access(cpu, address, wait + 1, counter);
}

fn store8(cpu: *arm7.Cpu, address: u32, value: u32, counter: *i32) void {
    cpu.idle_busy = true;
    store8_counted(cpu, address, value & 0xFF, counter);
}

pub fn store8_counted(cpu: *arm7.Cpu, address: u32, value: u32, counter: ?*i32) void {
    var wait: i32 = 0;
    const byte: u8 = @truncate(value);

    switch (get_region(address)) {
        REGION_EWRAM => {
            wram[address & (SIZE_EWRAM - 1)] = byte;
            wait = waitstates_nonsequential_16[REGION_EWRAM];
        },
        REGION_IWRAM => iwram[address & (SIZE_IWRAM - 1)] = byte,
        REGION_IO => io.write8(address & OFFSET_MASK, byte),
        REGION_PALETTE_RAM => {
            store16_counted(cpu, address & ~@as(u32, 1), @as(u32, byte) | (@as(u32, byte) << 8), counter);
        },
        REGION_VRAM => {
            if ((address & 0x0001FFFF) < get_vram_limit()) {
                const offset = address & 0x1FFFE;
                const doubled = @as(u32, byte) | (@as(u32, byte) << 8);
                if (read_16(&video.vram, offset) != doubled) {
                    write_16(&video.vram, offset, doubled);
                    video.write_vram(offset);
                }
                if (video.stall_mask != 0) {
                    wait = wait + stall_vram(wait, 0);
                }
            }
        },
        REGION_SRAM, REGION_SRAM_MIRROR => {
            store_save_byte(address, byte);
            wait = waitstates_nonsequential_16[REGION_SRAM];
        },
        else => {},
    }

    finish_access(cpu, address, wait + 1, counter);
}

fn store_save_byte(address: u32, value: u8) void {
    if (savedata.kind == .autodetect) {
        if (address == savedata.FLASH_BASE) {
            savedata.start_flash();
        } else {
            savedata.start_sram();
        }
    }

    if (savedata.kind == .flash512 or savedata.kind == .flash1m) {
        savedata.write_flash(address, value);
    } else if (savedata.kind == .sram) {
        savedata.data[address & (SIZE_SRAM - 1)] = value;
        savedata.mark_dirty();
    } else if (savedata.kind == .sram512) {
        savedata.data[address & (SIZE_SRAM512 - 1)] = value;
        savedata.mark_dirty();
    }
}

fn get_multiple_start(address: u32, mask: u32, direction: arm7.Direction) u32 {
    var first = address;

    if (direction == .decrement_after or direction == .decrement_before) {
        first = first -% ((@popCount(mask) << 2) -% 4);
    }
    if (direction == .increment_before) {
        first = first +% 4;
    } else if (direction == .decrement_before) {
        first = first -% 4;
    }

    return first;
}

fn get_multiple_end(address: u32, mask: u32, direction: arm7.Direction) u32 {
    var result = address;

    if (direction == .increment_before) {
        result = result -% 4;
    } else if (direction == .decrement_before) {
        result = result +% 4;
    }
    if (direction == .decrement_after or direction == .decrement_before) {
        result = result -% ((@popCount(mask) << 2) +% 4);
    }

    return result;
}

fn load_multiple(cpu: *arm7.Cpu, base: u32, mask: u32, direction: arm7.Direction, counter: *i32) u32 {
    cpu.idle_busy = true;
    var address = get_multiple_start(base, mask, direction);
    const misalign = address & 3;
    const region = get_region(address);

    if (region < REGION_SRAM) {
        address = address & 0xFFFFFFFC;
    }

    var wait = waitstates_sequential_32[region] - waitstates_nonsequential_32[region];

    if (mask == 0) {
        cpu.registers[arm7.REGISTER_PC] = load_word(cpu, address, &waitstates_sequential_32, &wait);
        wait = wait + 16;
        address = address +% 64;
    }

    for (0..16) |index| {
        if (mask & (@as(u32, 1) << @intCast(index)) != 0) {
            cpu.registers[index] = load_word(cpu, address, &waitstates_sequential_32, &wait);
            wait = wait + 1;
            address = address +% 4;
        }
    }

    finish_access(cpu, address, wait + 1, counter);

    return get_multiple_end(address, mask, direction) | misalign;
}

pub fn store_multiple(cpu: *arm7.Cpu, base: u32, mask: u32, direction: arm7.Direction, counter: *i32) u32 {
    cpu.idle_busy = true;
    var address = get_multiple_start(base, mask, direction);
    const misalign = address & 3;
    const region = get_region(address);

    if (region < REGION_SRAM) {
        address = address & 0xFFFFFFFC;
    }

    var wait = waitstates_sequential_32[region] - waitstates_nonsequential_32[region];

    if (mask == 0) {
        var width = arm7.WORD_SIZE_ARM;
        if (cpu.execution_mode == .thumb) {
            width = arm7.WORD_SIZE_THUMB;
        }
        store_word(cpu, address, cpu.registers[arm7.REGISTER_PC] +% width, &waitstates_sequential_32, &wait, counter);
        wait = wait + 16;
        address = address +% 64;
    }

    for (0..16) |index| {
        if (mask & (@as(u32, 1) << @intCast(index)) != 0) {
            var value = cpu.registers[index];
            if (index == arm7.REGISTER_PC) {
                value = value +% arm7.WORD_SIZE_ARM;
            }
            store_word(cpu, address, value, &waitstates_sequential_32, &wait, counter);
            wait = wait + 1;
            address = address +% 4;
        }
    }

    finish_access(cpu, address, wait, counter);

    return get_multiple_end(address, mask, direction) | misalign;
}

pub fn adjust_waitstates(parameters: u32) void {
    const sram = parameters & 0x0003;
    const ws0 = (parameters & 0x000C) >> 2;
    const ws0_sequential = (parameters & 0x0010) >> 4;
    const ws1 = (parameters & 0x0060) >> 5;
    const ws1_sequential = (parameters & 0x0080) >> 7;
    const ws2 = (parameters & 0x0300) >> 8;
    const ws2_sequential = (parameters & 0x0400) >> 10;

    set_region_waitstates(REGION_SRAM, rom_waitstates[sram], rom_waitstates[sram], 2 * rom_waitstates[sram] + 1, 2 * rom_waitstates[sram] + 1);

    set_rom_waitstates(REGION_ROM0, rom_waitstates[ws0], rom_waitstates_sequential[ws0_sequential]);
    set_rom_waitstates(REGION_ROM1, rom_waitstates[ws1], rom_waitstates_sequential[ws1_sequential + 2]);
    set_rom_waitstates(REGION_ROM2, rom_waitstates[ws2], rom_waitstates_sequential[ws2_sequential + 4]);

    prefetch = parameters & 0x4000 != 0;

    update_active_cycles(&gba.cpu);

    if (gba.performing_dma != 0) {
        dma.recalculate_cycles();
    }
}

fn set_region_waitstates(region: u32, nonsequential_16: i32, sequential_16: i32, nonsequential_32: i32, sequential_32: i32) void {
    waitstates_nonsequential_16[region] = nonsequential_16;
    waitstates_nonsequential_16[region + 1] = nonsequential_16;
    waitstates_sequential_16[region] = sequential_16;
    waitstates_sequential_16[region + 1] = sequential_16;
    waitstates_nonsequential_32[region] = nonsequential_32;
    waitstates_nonsequential_32[region + 1] = nonsequential_32;
    waitstates_sequential_32[region] = sequential_32;
    waitstates_sequential_32[region + 1] = sequential_32;
}

fn set_rom_waitstates(region: u32, nonsequential: i32, sequential: i32) void {
    set_region_waitstates(region, nonsequential, sequential, nonsequential + 1 + sequential, 2 * sequential + 1);
}

pub fn adjust_ewram_waitstates(parameters: u32) void {
    const wait: i32 = 15 - @as(i32, @intCast((parameters >> 8) & 0xF));

    if (wait == 0) {
        return;
    }

    waitstates_nonsequential_16[REGION_EWRAM] = wait;
    waitstates_sequential_16[REGION_EWRAM] = wait;
    waitstates_nonsequential_32[REGION_EWRAM] = 2 * wait + 1;
    waitstates_sequential_32[REGION_EWRAM] = 2 * wait + 1;

    update_active_cycles(&gba.cpu);
}

fn stall(cpu: *arm7.Cpu, wait: i32) i32 {
    if (active_region == REGION_NONE or active_region < REGION_ROM0 or !prefetch) {
        return wait;
    }

    var previous_loads: i32 = 0;
    var maximum_loads: i32 = 8;

    const distance = last_prefetched_pc -% cpu.registers[arm7.REGISTER_PC];
    if (distance < 16) {
        previous_loads = @intCast(distance >> 1);
        maximum_loads = maximum_loads - previous_loads;
    }

    const sequential = cpu.memory.active_sequential_16;
    var stall_cycles = sequential + 1;
    var loads: i32 = 1;

    for (0..8) |_| {
        if (stall_cycles >= wait or loads >= maximum_loads) {
            break;
        }

        stall_cycles = stall_cycles + sequential;
        loads = loads + 1;
    }

    const prefetched: u32 = @intCast(loads + previous_loads - 1);
    last_prefetched_pc = cpu.registers[arm7.REGISTER_PC] +% arm7.WORD_SIZE_THUMB * prefetched;

    var result = wait;
    if (stall_cycles > result) {
        result = stall_cycles;
    }

    result = result - (cpu.memory.active_nonsequential_16 - sequential);
    result = result - stall_cycles;

    return result;
}

fn stall_vram(wait: i32, extra_start: i32) i32 {
    const until = timing.get_until(&gba.timing_state, &video.event);
    const period: u32 = @as(u32, @bitCast(-until)) & 0x1F;

    var result = until;
    var extra = extra_start;

    for (0..16) |index| {
        if (stall_table[(period + @as(u32, @intCast(index))) & 0x1F] & video.stall_mask == 0) {
            if (extra == 0) {
                result = @intCast(index);
                break;
            }
            extra = extra - 1;
        }
    }

    result = result - wait;
    if (result < 0) {
        return 0;
    }

    return result;
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &wram,
        &iwram,
        &rom_size,
        &rom_mask,
        &waitstates_sequential_32,
        &waitstates_sequential_16,
        &waitstates_nonsequential_32,
        &waitstates_nonsequential_16,
        &active_region,
        &prefetch,
        &last_prefetched_pc,
        &bios_prefetch,
    });
}

pub fn dead_region() []const u8 {
    return std.mem.asBytes(&deadbeef);
}
