const std = @import("std");
const bus = @import("bus.zig");
const sa1 = @import("sa1.zig");
const superfx = @import("superfx.zig");
const sdd1 = @import("sdd1.zig");

const cpum = &bus.cpum;

pub const MAX_ROM_SIZE: usize = 8192 * 1024;
const MAX_RAM_SIZE: usize = 0x100000;

pub var rom: [MAX_ROM_SIZE]u8 = @splat(0);
pub var ram: [MAX_RAM_SIZE]u8 = @splat(0);
pub var ram_size: usize = 0;
pub var rom_size: usize = 0;
pub var ram_mask: usize = 0;
pub var is_pal: bool = false;

const LAYOUT_LOROM: u8 = 0;
const LAYOUT_HIROM: u8 = 1;
const LAYOUT_EXLOROM: u8 = 2;
const LAYOUT_EXHIROM: u8 = 3;
const LAYOUT_LOROM_SPECIAL: u8 = 4;
const LAYOUT_LOROM_SRAM8000MIRROR: u8 = 5;
const LAYOUT_INVALID: u8 = 0xFF;

const CHIP_NONE: u8 = 0;
const CHIP_SUPERFX: u8 = 1;
const CHIP_OBC1: u8 = 2;
const CHIP_SA1: u8 = 3;
const CHIP_SDD1: u8 = 4;
const CHIP_SPC7110: u8 = 5;
const CHIP_ST018: u8 = 6;
const CHIP_CX4: u8 = 7;
const CHIP_DSP1: u8 = 8;
const CHIP_DSP2: u8 = 9;
const CHIP_DSP3: u8 = 10;
const CHIP_DSP4: u8 = 11;

pub var chip_reset: ?*const fn (bool) void = null;
pub var chip_adjust_ts: ?*const fn (i32) void = null;
pub var chip_event: bus.EventFn = &idle_event;

fn idle_event(timestamp: u32) u32 {
    _ = timestamp;
    return bus.EVENT_MAXTS;
}

pub fn reset(powering_up: bool) void {
    if (chip_reset) |f| {
        f(powering_up);
    }
}

pub fn adjust_ts(delta: i32) void {
    if (chip_adjust_ts) |f| {
        f(delta);
    }
}

fn lorom_index(address: u32, offset: usize) usize {
    return offset + ((address & 0x7FFF) | ((address >> 1) & 0x3F8000));
}

fn lorom_slow(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return rom[lorom_index(address, 0)];
}

fn lorom_var(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return rom[lorom_index(address, 0)];
}

fn lorom_slow_4m(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return rom[lorom_index(address, 0x400000)];
}

fn lorom_var_4m(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return rom[lorom_index(address, 0x400000)];
}

fn lorom_var_2m(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return rom[lorom_index(address, 0x200000)];
}

fn lorom_var_1m(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return rom[lorom_index(address, 0x100000)];
}

fn hirom_slow(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return rom[address & 0x3FFFFF];
}

fn hirom_var(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return rom[address & 0x3FFFFF];
}

fn hirom_slow_4m(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return rom[0x400000 + (address & 0x3FFFFF)];
}

fn hirom_var_4m(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return rom[0x400000 + (address & 0x3FFFFF)];
}

fn sram_lorom_index(address: u32) usize {
    return ((address & 0x7FFF) | ((address >> 1) & ~@as(u32, 0x7FFF))) & ram_mask;
}

fn sram_lorom_read_slow(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return ram[sram_lorom_index(address)];
}

fn sram_lorom_read_var(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return ram[sram_lorom_index(address)];
}

fn sram_lorom_write_slow(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    ram[sram_lorom_index(address)] = value;
}

fn sram_lorom_write_var(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    ram[sram_lorom_index(address)] = value;
}

fn sram_hirom_index(address: u32) usize {
    return ((address & 0x1FFF) | ((address >> 3) & 0x3E000)) & ram_mask;
}

fn sram_hirom_read(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return ram[sram_hirom_index(address)];
}

fn sram_hirom_write(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    ram[sram_hirom_index(address)] = value;
}

pub fn get_event_handler() bus.EventFn {
    return chip_event;
}

fn word_at(offset: usize) u32 {
    return @as(u32, rom[offset]) | (@as(u32, rom[offset + 1]) << 8);
}

pub fn load(content: []const u8, save: ?[*]const u8, save_size: usize) bool {
    var raw_size = content.len;
    var start: usize = 0;
    if ((raw_size & 0x7FFF) == 512) {
        start = 512;
        raw_size = raw_size - 512;
    }
    if (raw_size > MAX_ROM_SIZE or raw_size < 0x8000) {
        return false;
    }
    @memset(&rom, 0);
    @memcpy(rom[0..raw_size], content[start .. start + raw_size]);
    var filled = raw_size;
    for (0..24) |bit| {
        const piece: usize = @as(usize, 1) << @intCast(bit);
        if (filled < MAX_ROM_SIZE and (filled & piece) != 0) {
            @memcpy(rom[filled .. filled + piece], rom[filled - piece .. filled]);
            filled = filled + piece;
        }
    }
    rom_size = raw_size;
    is_pal = false;

    const maybe_exrom = raw_size >= 4 * 1024 * 1024 + 32768;
    const reset_vectors = [4]u32{ word_at(0x7FFC), word_at(0xFFFC), word_at(0x407FFC), word_at(0x40FFFC) };
    var layout: u8 = LAYOUT_LOROM;
    var chip: u8 = CHIP_NONE;
    var size_of_ram: usize = 0;
    if (maybe_exrom and reset_vectors[3] >= 0x8000) {
        layout = LAYOUT_EXHIROM;
    } else if (reset_vectors[0] < 0x8000 and reset_vectors[1] >= 0x8000) {
        layout = LAYOUT_HIROM;
    }
    var header_found: i32 = 0;
    for (0..4) |s| {
        if (header_found > 0) {
            break;
        }
        const base: usize = (s & 1) * 0x8000 + (if ((s & 2) != 0) @as(usize, 0x400000) else 0);
        if (reset_vectors[s] < 0x8000) {
            continue;
        }
        const header_ram_size = rom[base + 0x7FD8];
        const header_rom_size = rom[base + 0x7FD7];
        const country_code = rom[base + 0x7FD9];
        const header_speed_map = rom[base + 0x7FD5];
        const header_chipset = rom[base + 0x7FD6];
        const header_developer = rom[base + 0x7FDA];
        if (header_rom_size < 0x01 or header_rom_size > 0x0D or header_ram_size > 0x09) {
            continue;
        }
        if (rom[base + 0x7FDC] != (rom[base + 0x7FDE] ^ 0xFF) or rom[base + 0x7FDD] != (rom[base + 0x7FDF] ^ 0xFF)) {
            if ((header_speed_map & 0xEE) != 0x20) {
                continue;
            }
            if (header_chipset != 0x02 and header_chipset != 0x00) {
                continue;
            }
            if (country_code > 0x14) {
                continue;
            }
            if (header_found != 0) {
                continue;
            }
            header_found = -1;
        } else {
            header_found = 1;
        }
        switch (country_code) {
            0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x11 => is_pal = true,
            else => {},
        }
        switch (header_speed_map) {
            0x30, 0x20 => {
                layout = LAYOUT_LOROM;
                if (header_developer == 0x33 and rom[base + 0x7FB0] == 0x42 and rom[base + 0x7FB1] == 0x31 and rom[base + 0x7FB2] == 0x5A and rom[base + 0x7FB3] > 0x20 and rom[base + 0x7FB4] > 0x20 and rom[base + 0x7FB5] > 0x20) {
                    layout = LAYOUT_LOROM_SPECIAL;
                }
            },
            0x31, 0x21 => layout = LAYOUT_HIROM,
            0x32 => layout = LAYOUT_EXLOROM,
            0x35 => layout = LAYOUT_EXHIROM,
            else => {
                if (maybe_exrom and (s & 2) != 0) {
                    layout = if ((s & 1) != 0) LAYOUT_EXHIROM else LAYOUT_EXLOROM;
                } else {
                    layout = if ((s & 1) != 0) LAYOUT_HIROM else LAYOUT_LOROM;
                }
            },
        }
        if (layout == LAYOUT_HIROM and reset_vectors[1] < 0x8000 and reset_vectors[0] >= 0x8000) {
            layout = LAYOUT_LOROM;
        } else if (layout == LAYOUT_LOROM and reset_vectors[0] < 0x8000 and reset_vectors[1] >= 0x8000) {
            layout = LAYOUT_HIROM;
        }
        const low = header_chipset & 0xF;
        const high = header_chipset >> 4;
        size_of_ram = if (header_ram_size != 0) @as(usize, 0x800) << @intCast(header_ram_size - 1) else 0;
        chip = CHIP_NONE;
        if (low >= 0x3 and low <= 0xA and low != 0x7 and low != 0x8) {
            switch (high) {
                0x0 => {
                    if (layout == LAYOUT_LOROM and header_ram_size == 0x05 and header_rom_size == 0x0A) {
                        chip = CHIP_DSP2;
                    } else if (layout == LAYOUT_LOROM and header_ram_size == 0x03 and header_rom_size == 0x0A and header_developer == 0xB2) {
                        chip = CHIP_DSP3;
                    } else if (layout == LAYOUT_LOROM and header_ram_size == 0x00 and header_rom_size == 0x0A and header_developer == 0x33) {
                        chip = CHIP_DSP4;
                    } else {
                        chip = CHIP_DSP1;
                    }
                },
                0x1 => {
                    chip = CHIP_SUPERFX;
                    if (size_of_ram == 0) {
                        const extended = rom[base + 0x7FBD];
                        if (extended == 0x5 or extended == 0x6) {
                            size_of_ram = @as(usize, 0x400) << @intCast(extended);
                        } else {
                            size_of_ram = 32768;
                        }
                    }
                },
                0x2 => chip = CHIP_OBC1,
                0x3 => chip = CHIP_SA1,
                0x4 => chip = CHIP_SDD1,
                0xF => switch (rom[base + 0x7FBF]) {
                    0x00 => chip = CHIP_SPC7110,
                    0x02 => chip = CHIP_ST018,
                    0x10 => chip = CHIP_CX4,
                    else => {},
                },
                else => {},
            }
        }
        if (layout == LAYOUT_LOROM and chip == CHIP_NONE and raw_size <= 0x70 * 32768 and size_of_ram != 0) {
            if (header_developer == 0xC6 or header_developer == 0x53) {
                for (0..1024 * 1024 - 7) |i| {
                    const isd = ((rom[i] == 0xA9 and rom[i + 1] == 0x00) or rom[i + 1] == 0xA9) and rom[i + 2] == 0x00 and (rom[i + 3] == 0x9F or rom[i + 3] == 0x8F) and rom[i + 4] == 0x00 and rom[i + 5] == 0x80 and rom[i + 6] == 0x70;
                    if (isd) {
                        layout = LAYOUT_LOROM_SRAM8000MIRROR;
                        break;
                    }
                }
            } else if (header_speed_map == 0x20 and header_rom_size == 0x09 and header_ram_size == 0x03 and (header_developer == 0x69 or (header_developer == 0x9C and country_code == 0x00))) {
                layout = LAYOUT_LOROM_SRAM8000MIRROR;
            }
        }
    }
    if (layout == LAYOUT_INVALID or size_of_ram > MAX_RAM_SIZE) {
        return false;
    }

    @memset(&ram, 0);
    ram_size = size_of_ram;
    ram_mask = if (size_of_ram != 0) size_of_ram - 1 else std.math.maxInt(usize);
    if (save) |bytes| {
        var count = save_size;
        if (count > ram_size) {
            count = ram_size;
        }
        @memcpy(ram[0..count], bytes[0..count]);
    }

    chip_reset = null;
    chip_adjust_ts = null;
    chip_event = &idle_event;
    const generic = chip != CHIP_SUPERFX and chip != CHIP_SDD1;
    for (0..256) |bank| {
        if (!generic or bank == 0x7E or bank == 0x7F) {
            continue;
        }
        const base: u32 = @intCast(bank << 16);
        const cart_write: bus.WriteFn = if (bank >= 0x80) &bus.ob_write_var else &bus.ob_write_slow;
        const high_bank = bank >= 0x80;
        if (layout == LAYOUT_LOROM or layout == LAYOUT_EXLOROM or layout == LAYOUT_LOROM_SRAM8000MIRROR) {
            var cart_read: bus.ReadFn = if (high_bank) &lorom_var else &lorom_slow;
            if (layout == LAYOUT_EXLOROM and bank < 0xC0) {
                cart_read = if (high_bank) &lorom_var_4m else &lorom_slow_4m;
            }
            bus.set_a_handlers(base | 0x8000, base | 0xFFFF, cart_read, cart_write);
            if (ram_mask != std.math.maxInt(usize)) {
                const high_address: u32 = if (layout == LAYOUT_LOROM_SRAM8000MIRROR) 0xFFFF else 0x7FFF;
                if (bank >= 0x70 and bank <= 0x7D) {
                    bus.set_a_handlers(base | 0x0000, base | high_address, &sram_lorom_read_slow, &sram_lorom_write_slow);
                } else if (bank >= 0xF0) {
                    bus.set_a_handlers(base | 0x0000, base | high_address, &sram_lorom_read_var, &sram_lorom_write_var);
                }
            }
        } else if (layout == LAYOUT_LOROM_SPECIAL) {
            var low_address: u32 = 0x8000;
            var cart_read: bus.ReadFn = if (high_bank) &bus.ob_read_var else &bus.ob_read_slow;
            if (bank < 0x40 or (bank >= 0xA0 and bank <= 0xBF)) {
                cart_read = if (high_bank) &lorom_var else &lorom_slow;
            } else if (bank >= 0x80 and bank <= 0x9F) {
                cart_read = &lorom_var_2m;
            } else if (bank >= 0xC0 and bank <= 0xDF) {
                low_address = 0x0000;
                cart_read = &lorom_var_1m;
            }
            bus.set_a_handlers(base | low_address, base | 0xFFFF, cart_read, cart_write);
            if (ram_mask != std.math.maxInt(usize)) {
                if (bank >= 0x70 and bank <= 0x7D) {
                    bus.set_a_handlers(base | 0x0000, base | 0x7FFF, &sram_lorom_read_slow, &sram_lorom_write_slow);
                } else if (bank >= 0xF0) {
                    bus.set_a_handlers(base | 0x0000, base | 0x7FFF, &sram_lorom_read_var, &sram_lorom_write_var);
                }
            }
        } else {
            var cart_read: bus.ReadFn = if (high_bank) &hirom_var else &hirom_slow;
            if (layout == LAYOUT_EXHIROM and bank < 0xC0) {
                cart_read = if (high_bank) &hirom_var_4m else &hirom_slow_4m;
            }
            var low_address: u32 = 0x8000;
            if (((bank & 0x7F) >= 0x40 and (bank & 0x7F) <= 0x7D) or bank >= 0xFE) {
                low_address = 0x0000;
            }
            bus.set_a_handlers(base | low_address, base | 0xFFFF, cart_read, cart_write);
            if (ram_mask != std.math.maxInt(usize)) {
                if ((bank & 0x7F) >= 0x20 and (bank & 0x7F) <= 0x3F) {
                    bus.set_a_handlers(base | 0x6000, base | 0x7FFF, &sram_hirom_read, &sram_hirom_write);
                }
            }
        }
    }
    switch (chip) {
        CHIP_SA1 => sa1.init(),
        CHIP_SUPERFX => superfx.init(),
        CHIP_SDD1 => sdd1.init(),
        else => {},
    }
    return true;
}

pub fn save_bytes() []const u8 {
    return ram[0..ram_size];
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &ram,
        &ram_size,
        &rom_size,
        &ram_mask,
        &is_pal,
        &chip_reset,
        &chip_adjust_ts,
        &chip_event,
    });
}
