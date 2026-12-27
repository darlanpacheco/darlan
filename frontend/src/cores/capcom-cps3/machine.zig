const std = @import("std");
const cpu_module = @import("cpu.zig");
const rom = @import("rom.zig");
const state = @import("state.zig");
const sound = @import("sound.zig");
const video = @import("video.zig");

const sh2 = cpu_module.sh2;

pub const CPU_CLOCK: u32 = 25000000;
pub const FRAME_CYCLES: i32 = 419533;
const INTERLEAVE: i32 = 4;
const ADDRESS_MASK: u32 = 0xC7FFFFFF;

pub var cpu: sh2.Cpu = undefined;
pub var inputs: [4]u32 = @splat(0);
pub var dip: u32 = 0;

const FLASH_NORMAL: u32 = 0;
const FLASH_READID: u32 = 1;
const FLASH_READSTATUS: u32 = 2;
const FLASH_WRITEPART1: u32 = 3;
const FLASH_CLEARPART1: u32 = 4;
const FLASH_SETMASTER: u32 = 5;
const FLASH_READAMDID1: u32 = 6;
const FLASH_READAMDID2: u32 = 7;
const FLASH_READAMDID3: u32 = 8;
const FLASH_ERASEAMD1: u32 = 9;
const FLASH_ERASEAMD4: u32 = 12;
const FLASH_BYTEPROGRAM: u32 = 13;

var flash_status: u32 = 0x80;
var flash_mode: u32 = FLASH_NORMAL;

var cram_bank: u32 = 0;
var current_eeprom_read: u32 = 0;
var gfxflash_bank: u32 = 0;
var paldma_source: u32 = 0;
var paldma_dest: u32 = 0;
var paldma_fade: u32 = 0;
var paldma_length: u32 = 0;
var chardma_source: u32 = 0;
var chardma_table_address: u32 = 0;
var dma_timer: i32 = -1;
var dma_status: u32 = 0;
var spritelist_dma: u32 = 0;
var spritelist_dma_previous: u32 = 0;
var interrupt10_count: u32 = 0;
var extra_cycles: i32 = 0;

var last_normal_byte: u32 = 0;
var last_byte: u32 = 0;
var last_byte2: u32 = 0;

fn flash_read(address: u32) u32 {
    switch (flash_mode) {
        FLASH_READAMDID3, FLASH_READID => {
            switch (address & 0x7FFFFF) {
                0 => return 0x04040404,
                4 => return 0xADADADAD,
                else => return 0,
            }
        },
        FLASH_ERASEAMD4 => {
            flash_status = flash_status ^ ((1 << 6) | (1 << 2));
            return (flash_status << 0) | (flash_status << 8) | (flash_status << 16) | (flash_status << 24);
        },
        FLASH_READSTATUS => {
            return (flash_status << 0) | (flash_status << 8) | (flash_status << 16) | (flash_status << 24);
        },
        else => return 0,
    }
}

fn flash_write(address: u32, data: u32) void {
    switch (flash_mode) {
        FLASH_NORMAL, FLASH_READSTATUS, FLASH_READID, FLASH_READAMDID3 => {
            switch (data & 0xFF) {
                0xF0, 0xFF => flash_mode = FLASH_NORMAL,
                0x90 => flash_mode = FLASH_READID,
                0x40, 0x10 => flash_mode = FLASH_WRITEPART1,
                0x50 => {
                    flash_status = 0x80;
                    flash_mode = FLASH_READSTATUS;
                },
                0x20 => flash_mode = FLASH_CLEARPART1,
                0x60 => flash_mode = FLASH_SETMASTER,
                0x70 => flash_mode = FLASH_READSTATUS,
                0xAA => {
                    if ((address & 0xFFFF) == (0x555 << 2)) {
                        flash_mode = FLASH_READAMDID1;
                    }
                },
                else => {},
            }
        },
        FLASH_READAMDID1 => {
            if ((address & 0xFFFF) == (0x2AA << 2) and (data & 0xFF) == 0x55) {
                flash_mode = FLASH_READAMDID2;
            } else {
                flash_mode = FLASH_NORMAL;
            }
        },
        FLASH_READAMDID2 => {
            if ((address & 0xFFFF) == (0x555 << 2) and (data & 0xFF) == 0x90) {
                flash_mode = FLASH_READAMDID3;
            } else if ((address & 0xFFFF) == (0x555 << 2) and (data & 0xFF) == 0x80) {
                flash_mode = FLASH_ERASEAMD1;
            } else if ((address & 0xFFFF) == (0x555 << 2) and (data & 0xFF) == 0xA0) {
                flash_mode = FLASH_BYTEPROGRAM;
            } else {
                flash_mode = FLASH_NORMAL;
            }
        },
        else => {},
    }
}

fn process_byte(real_byte: u32, destination_in: u32, max_length: i32) i32 {
    const destination = destination_in & 0x7FFFFF;
    if ((real_byte & 0x40) != 0) {
        var transferred: u32 = 0;
        var rle_length: u32 = (real_byte & 0x3F) + 1;
        var remaining = max_length;
        for (0..65) |_| {
            if (rle_length == 0) {
                break;
            }
            const target = (destination + transferred) & 0x7FFFFF;
            state.set8(&state.ram_cram, target, last_normal_byte & 0x3F);
            transferred = transferred + 1;
            rle_length = rle_length - 1;
            remaining = remaining - 1;
            if (destination + transferred > 0x7FFFFF) {
                return remaining;
            }
        }
        return @intCast(transferred);
    }
    state.set8(&state.ram_cram, destination & 0x7FFFFF, real_byte);
    last_normal_byte = real_byte;
    return 1;
}

fn char_dma(source_in: u32, destination_in: u32, length: u32) void {
    var source = source_in;
    var destination = destination_in;
    var remaining: i32 = @intCast(length);
    last_normal_byte = 0;
    for (0..0x800000) |_| {
        if (remaining <= 0) {
            return;
        }
        var current: u32 = rom.user[source % rom.USER_SIZE];
        source = source + 1;
        if ((current & 0x80) != 0) {
            current = current & 0x7F;
            for (0..2) |half| {
                const real_byte: u32 = rom.user[(chardma_table_address + current * 2 + @as(u32, @intCast(half))) % rom.USER_SIZE];
                const processed = process_byte(real_byte, destination, remaining);
                remaining = remaining - processed;
                destination = destination +% @as(u32, @bitCast(processed));
                if (destination > 0x7FFFFF) {
                    return;
                }
                if (remaining <= 0) {
                    return;
                }
            }
        } else {
            const processed = process_byte(current, destination, remaining);
            remaining = remaining - processed;
            destination = destination +% @as(u32, @bitCast(processed));
            if (destination > 0x7FFFFF) {
                return;
            }
            if (remaining <= 0) {
                return;
            }
        }
    }
}

fn process_byte8(byte: u32, destination_offset: u32) u32 {
    if (last_byte == last_byte2) {
        const count = (byte + 1) & 0xFF;
        var offset = destination_offset;
        for (0..count) |_| {
            state.set8(&state.ram_cram, offset & 0x7FFFFF, last_byte);
            offset = offset +% 1;
        }
        last_byte2 = 0xFFFF;
        return count;
    }
    last_byte2 = last_byte;
    last_byte = byte;
    state.set8(&state.ram_cram, destination_offset & 0x7FFFFF, byte);
    return 1;
}

fn alt_char_dma(source_in: u32, destination: u32, length: u32) void {
    var source = source_in;
    var ds = destination;
    const start = destination;
    last_byte = 0xFFFE;
    last_byte2 = 0xFFFF;
    for (0..0x1000000) |_| {
        var control: u32 = rom.user[source % rom.USER_SIZE];
        source = source + 1;
        for (0..8) |_| {
            var p: u32 = rom.user[source % rom.USER_SIZE];
            if ((control & 0x80) != 0) {
                p = p & 0x7F;
                ds = ds +% process_byte8(rom.user[(chardma_table_address + p * 2) % rom.USER_SIZE], ds);
                ds = ds +% process_byte8(rom.user[(chardma_table_address + p * 2 + 1) % rom.USER_SIZE], ds);
            } else {
                ds = ds +% process_byte8(p, ds);
            }
            source = source + 1;
            control = (control << 1) & 0xFF;
            if (ds -% start >= length) {
                return;
            }
        }
    }
}

fn process_character_dma(address: u32) void {
    var index: usize = 0;
    for (0..0x1000 / 3 + 1) |_| {
        if (index >= 0x1000) {
            break;
        }
        const base: usize = index + address;
        const dat1 = state.ram_cram[base & 0x1FFFFF];
        const dat2 = state.ram_cram[(base + 1) & 0x1FFFFF];
        const dat3 = state.ram_cram[(base + 2) & 0x1FFFFF];
        const real_source = (dat3 << 1) -% 0x400000;
        const real_destination = dat2 << 3;
        const real_length = ((dat1 & 0x001FFFFF) + 1) << 3;
        if (dat1 == 0x01000000) {
            break;
        }
        switch (dat1 & 0x00E00000) {
            0x00800000 => {
                chardma_table_address = real_source;
                sh2.set_irq_line(&cpu, 10, true);
            },
            0x00400000 => {
                char_dma(real_source, real_destination, real_length);
                sh2.set_irq_line(&cpu, 10, true);
            },
            0x00600000 => {
                alt_char_dma(real_source, real_destination, real_length);
                sh2.set_irq_line(&cpu, 10, true);
            },
            0x00000000 => {
                for (0..real_length) |offset| {
                    const destination: usize = real_destination + offset;
                    const source: usize = (real_source + offset) ^ 3;
                    state.set_le_byte(&state.ram_cram, destination & 0x7FFFFF, rom.user[source % rom.USER_SIZE]);
                }
                sh2.set_irq_line(&cpu, 10, true);
            },
            else => {},
        }
        index = index + 3;
    }
}

fn fade_value(color: u32, fade: u32) u32 {
    var c = color;
    if ((fade & 0x40) != 0) {
        if ((fade & 0x20) != 0) {
            c = ((((c ^ 0x1F) * (~fade & 0x1F)) >> 5) ^ 0x1F);
        } else {
            c = (c * (fade & 0x1F)) >> 5;
        }
    }
    return c;
}

fn palette_dma() void {
    for (0..paldma_length) |i| {
        const index: usize = (paldma_source -% 0x200000) +% i;
        const position = (index * 2) % rom.USER_SIZE;
        var color: u32 = (@as(u32, rom.user[position]) << 8) | rom.user[(position + 1) % rom.USER_SIZE];
        var r = color & 0x1F;
        var g = (color & 0x3E0) >> 5;
        var b = (color & 0x7C00) >> 10;
        if ((paldma_fade & 0x40400040) != 0) {
            r = fade_value(r, (paldma_fade & 0x7F000000) >> 24);
            g = fade_value(g, (paldma_fade & 0x007F0000) >> 16);
            b = fade_value(b, paldma_fade & 0x0000007F);
            color = (color & 0x8000) | r | (g << 5) | (b << 10);
        }
        const target: usize = (paldma_dest +% @as(u32, @intCast(i))) & 0x1FFFF;
        state.ram_pal[target ^ 1] = @intCast(color & 0xFFFF);
        state.cur_pal[target] = video.color_of(color);
    }
}

fn sprite_list_dma() void {
    var i: usize = 0;
    for (0..0x2000 / 16) |_| {
        @memcpy(state.spr_list[i .. i + 4], state.ram_spr[i .. i + 4]);
        const dat = state.ram_spr[i];
        if ((dat & 0x80000000) != 0) {
            break;
        }
        const offset: usize = (dat & 0x00007FFF) << 2;
        const length: usize = (dat & 0x01FF0000) >> 16;
        const count = length * 4;
        if (offset + count <= state.spr_list.len) {
            @memcpy(state.spr_list[offset .. offset + count], state.ram_spr[offset .. offset + count]);
        }
        i = i + 4;
    }
    @memcpy(&state.vreg_buf, &state.vreg);
}

const Region = enum { bios, main, spr, ss, pal, cram, c000, rom, snd, io };

fn region_of(m: u32) Region {
    if (m < 0x80000) {
        return .bios;
    }
    if (m >= 0x02000000 and m < 0x02080000) {
        return .main;
    }
    if (m >= 0x04000000 and m < 0x04080000) {
        return .spr;
    }
    if (m >= 0x05040000 and m < 0x05050000) {
        return .ss;
    }
    if (m >= 0x04080000 and m < 0x040C0000) {
        return .pal;
    }
    if (m >= 0x04100000 and m < 0x04200000) {
        return .cram;
    }
    if (m >= 0xC0000000 and m < 0xC0000400) {
        return .c000;
    }
    if (m >= 0x06000000 and m < 0x07000000) {
        return .rom;
    }
    if (m >= 0x040E0000 and m < 0x040E0300) {
        return .snd;
    }
    return .io;
}

fn cram_offset(m: u32) usize {
    return (@as(usize, cram_bank) << 20) + (m - 0x04100000);
}

fn pal_raw_byte(offset: usize) u32 {
    const raw = offset ^ 3;
    const half: u32 = state.ram_pal[raw >> 1];
    return (half >> @intCast((raw & 1) * 8)) & 0xFF;
}

fn pal_set_raw_byte(offset: usize, value: u32) void {
    const raw = offset ^ 3;
    const shift: u4 = @intCast((raw & 1) * 8);
    const half: u32 = state.ram_pal[raw >> 1];
    state.ram_pal[raw >> 1] = @intCast((half & ~(@as(u32, 0xFF) << shift)) | ((value & 0xFF) << shift));
}

fn input_bits(value: u32) u32 {
    return (~value) & 0xFFFF;
}

fn io_read16(m: u32) u32 {
    switch (m) {
        0x040C0000, 0x040C0002, 0x040C0004, 0x040C0006 => return 0,
        0x040C000C => return dma_status,
        0x040C000E => return 0,
        0x05000000 => return input_bits(inputs[1]),
        0x05000002 => return input_bits(inputs[0]),
        0x05000004 => return input_bits(inputs[3]),
        0x05000006 => return input_bits(inputs[2]),
        0x05140000, 0x05140002 => return 0,
        else => {},
    }
    if (m >= 0x05000A00 and m < 0x05000A20) {
        return 0xFFFF;
    }
    if (m >= 0x05001000 and m < 0x05001204) {
        const offset = m - 0x05001000;
        if (offset >= 0x100 and offset < 0x180) {
            current_eeprom_read = state.eeprom[((offset - 0x100) >> 1) ^ 1];
        } else if (offset == 0x202) {
            return current_eeprom_read;
        }
    }
    return 0;
}

fn io_read32(m: u32) u32 {
    if (m == 0x04200000) {
        return 0x0404ADAD;
    }
    return 0;
}

fn rom_read32(m: u32) u32 {
    const offset = m & 0x00FFFFFF;
    var value = flash_read(m);
    const source: []const u32 = if (rom.special) &rom.game else &rom.game_decrypted;
    if (flash_mode == FLASH_NORMAL) {
        value = source[offset >> 2];
    }
    if (!rom.special) {
        const pc = sh2.get_pc(&cpu);
        if (pc == rom.bios_hack or pc == rom.game_hack) {
            if (flash_mode == FLASH_NORMAL) {
                value = rom.game[offset >> 2];
            }
        }
    }
    return value;
}

fn bus_read8(address: u32) u32 {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .bios => return state.get8(&rom.bios, m),
        .main => return state.get8(&state.ram_main, m - 0x02000000),
        .spr => return state.get8(&state.ram_spr, m - 0x04000000),
        .ss => return state.get8(&state.ram_ss, m - 0x05040000),
        .pal => return pal_raw_byte(m - 0x04080000),
        .cram => return state.get8(&state.ram_cram, cram_offset(m)),
        .c000 => return state.get8(&state.ram_c000, m - 0xC0000000),
        .rom => {
            const source: []const u32 = if (rom.special) &rom.game else &rom.game_decrypted;
            return state.get8(source, m & 0x00FFFFFF);
        },
        .snd, .io => return 0,
    }
}

fn bus_read16(address: u32) u32 {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .bios => return state.get16(&rom.bios, m),
        .main => return state.get16(&state.ram_main, m - 0x02000000),
        .spr => return state.get16(&state.ram_spr, m - 0x04000000),
        .ss => return state.get16(&state.ram_ss, m - 0x05040000),
        .pal => return state.ram_pal[((m - 0x04080000) >> 1) ^ 1],
        .cram => return state.get16(&state.ram_cram, cram_offset(m)),
        .c000 => return state.get16(&state.ram_c000, m - 0xC0000000),
        .rom => {
            const source: []const u32 = if (rom.special) &rom.game else &rom.game_decrypted;
            return state.get16(source, m & 0x00FFFFFF);
        },
        .snd => return sound.read16(m),
        .io => return io_read16(m),
    }
}

fn bus_read32(address: u32) u32 {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .bios => return rom.bios[(m >> 2) & 0x1FFFF],
        .main => return state.ram_main[(m - 0x02000000) >> 2],
        .spr => return state.ram_spr[(m - 0x04000000) >> 2],
        .ss => return state.ram_ss[(m - 0x05040000) >> 2],
        .pal => {
            const index = (m - 0x04080000) >> 1;
            return @as(u32, state.ram_pal[index & 0x1FFFF]) | (@as(u32, state.ram_pal[(index + 1) & 0x1FFFF]) << 16);
        },
        .cram => return state.ram_cram[cram_offset(m) >> 2],
        .c000 => return state.ram_c000[(m - 0xC0000000) >> 2],
        .rom => return rom_read32(m),
        .snd => return 0,
        .io => return io_read32(m),
    }
}

fn bus_code(address: u32) ?[*]const u32 {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .bios => return rom.bios[(m >> 2) & 0x10000 ..].ptr,
        .main => return state.ram_main[(m - 0x02000000) >> 2 ..].ptr,
        .rom => return rom.game_decrypted[(m & 0x00FF0000) >> 2 ..].ptr,
        else => return null,
    }
}

fn bus_fetch16(address: u32) u32 {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .bios => return state.get16(&rom.bios, m),
        .main => return state.get16(&state.ram_main, m - 0x02000000),
        .spr => return state.get16(&state.ram_spr, m - 0x04000000),
        .ss => return state.get16(&state.ram_ss, m - 0x05040000),
        .cram => return state.get16(&state.ram_cram, cram_offset(m)),
        .c000 => return state.get16(&state.ram_c000_decrypted, m - 0xC0000000),
        .rom => return state.get16(&rom.game_decrypted, m & 0x00FFFFFF),
        else => return io_read16(m),
    }
}

fn io_write8(m: u32, data: u32) void {
    switch (m) {
        0x05050020 => state.ss_bank_base = (state.ss_bank_base & 0x00FFFFFF) | (data << 24),
        0x05050021 => state.ss_bank_base = (state.ss_bank_base & 0xFF00FFFF) | (data << 16),
        0x05050022 => state.ss_bank_base = (state.ss_bank_base & 0xFFFF00FF) | (data << 8),
        0x05050023 => state.ss_bank_base = (state.ss_bank_base & 0xFFFFFF00) | data,
        0x05050024 => state.ss_pal_base = (state.ss_pal_base & 0x00FF) | (data << 8),
        0x05050025 => state.ss_pal_base = (state.ss_pal_base & 0xFF00) | data,
        else => {},
    }
}

fn io_write16(m: u32, data: u32) void {
    switch (m) {
        0x040C0082 => {
            spritelist_dma_previous = spritelist_dma;
            spritelist_dma = data;
            if ((spritelist_dma & 9) == 8 and (spritelist_dma_previous & 9) == 9) {
                sprite_list_dma();
            }
        },
        0x040C0086 => {
            if (cram_bank != (data & 7)) {
                cram_bank = data & 7;
            }
        },
        0x040C0088 => gfxflash_bank = data -% 2,
        0x040C0096 => chardma_source = data,
        0x040C0098 => {
            if ((data & 0x0040) != 0) {
                process_character_dma(chardma_source | ((data & 0x003F) << 16));
            }
        },
        0x040C00A0 => paldma_source = (paldma_source & 0x0000FFFF) | (data << 16),
        0x040C00A2 => paldma_source = (paldma_source & 0xFFFF0000) | data,
        0x040C00A4 => paldma_dest = (paldma_dest & 0x0000FFFF) | (data << 16),
        0x040C00A6 => paldma_dest = (paldma_dest & 0xFFFF0000) | data,
        0x040C00A8 => paldma_fade = (paldma_fade & 0x0000FFFF) | (data << 16),
        0x040C00AA => paldma_fade = (paldma_fade & 0xFFFF0000) | data,
        0x040C00AC => paldma_length = data,
        0x040C00AE => {
            if ((data & 0x0002) != 0) {
                palette_dma();
                dma_status = dma_status | 4;
                dma_timer = (25000000 / 1000000) * 100;
                sh2.stop_run(&cpu);
            }
        },
        0x05050020 => state.ss_bank_base = (state.ss_bank_base & 0x0000FFFF) | (data << 16),
        0x05050022 => state.ss_bank_base = (state.ss_bank_base & 0xFFFF0000) | data,
        0x05050024 => state.ss_pal_base = data,
        0x05100000 => sh2.set_irq_line(&cpu, 12, false),
        0x05110000 => sh2.set_irq_line(&cpu, 10, false),
        else => {
            if (m >= 0x040C0000 and m < 0x040C0100) {
                const offset = m & 0xFF;
                const word_index = offset >> 2;
                const shift: u5 = @intCast(16 - (offset & 2) * 8);
                state.vreg[word_index] = (state.vreg[word_index] & ~(@as(u32, 0xFFFF) << shift)) | ((data & 0xFFFF) << shift);
            } else if (m >= 0x05001000 and m < 0x05001204) {
                const offset = m - 0x05001000;
                if (offset >= 0x080 and offset < 0x100) {
                    state.eeprom[((offset - 0x080) >> 1) ^ 1] = @intCast(data & 0xFFFF);
                }
            }
        },
    }
}

fn bus_write8(address: u32, data: u32) void {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .main => state.set8(&state.ram_main, m - 0x02000000, data),
        .spr => state.set8(&state.ram_spr, m - 0x04000000, data),
        .ss => state.set8(&state.ram_ss, m - 0x05040000, data),
        .cram => state.set8(&state.ram_cram, cram_offset(m), data),
        .bios, .io => io_write8(m, data & 0xFF),
        else => {},
    }
}

fn bus_write16(address: u32, data: u32) void {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .main => state.set16(&state.ram_main, m - 0x02000000, data),
        .spr => state.set16(&state.ram_spr, m - 0x04000000, data),
        .ss => state.set16(&state.ram_ss, m - 0x05040000, data),
        .cram => state.set16(&state.ram_cram, cram_offset(m), data),
        .pal => {
            const index = (m - 0x04080000) >> 1;
            state.ram_pal[index ^ 1] = @intCast(data & 0xFFFF);
            state.cur_pal[index] = video.color_of(data);
        },
        .bios, .io => io_write16(m, data & 0xFFFF),
        .snd => sound.write16(m, data),
        else => {},
    }
}

fn bus_write32(address: u32, data: u32) void {
    const m = address & ADDRESS_MASK;
    switch (region_of(m)) {
        .main => state.ram_main[(m - 0x02000000) >> 2] = data,
        .spr => state.ram_spr[(m - 0x04000000) >> 2] = data,
        .ss => state.ram_ss[(m - 0x05040000) >> 2] = data,
        .cram => state.ram_cram[cram_offset(m) >> 2] = data,
        .c000 => {
            const index = (m - 0xC0000000) >> 2;
            state.ram_c000[index] = data;
            state.ram_c000_decrypted[index] = data ^ rom.mask(address, rom.key1, rom.key2);
        },
        .rom => {
            const offset = m & 0x00FFFFFF;
            flash_write(offset, data);
            if (flash_mode == FLASH_NORMAL) {
                rom.game[offset >> 2] = data;
                rom.game_decrypted[offset >> 2] = data ^ rom.mask(offset + 0x06000000, rom.key1, rom.key2);
            }
        },
        else => {},
    }
}

fn patch_region() void {
    if (rom.region_address != 0) {
        const position: usize = rom.region_address;
        const current = state.le_byte(&rom.bios, position);
        state.set_le_byte(&rom.bios, position, (current & 0xF0) | (dip & 0x7F));
        if (rom.ncd_address != 0) {
            const flags = state.le_byte(&rom.bios, rom.ncd_address);
            if ((dip & 0x10) != 0) {
                state.set_le_byte(&rom.bios, rom.ncd_address, flags | 0x01);
            } else {
                state.set_le_byte(&rom.bios, rom.ncd_address, flags & 0xFE);
            }
        }
    }
}

pub fn reset() void {
    @memset(&state.ram_c000, 0);
    @memset(&state.ram_c000_decrypted, 0);
    @memset(&state.ram_main, 0);
    @memset(&state.ram_pal, 0);
    @memset(&state.ram_spr, 0);
    @memset(&state.spr_list, 0);
    @memset(&state.ram_cram, 0);
    @memset(&state.ram_ss, 0);
    @memset(&state.vreg, 0);
    @memset(&state.vreg_buf, 0);
    cram_bank = 0;
    patch_region();
    cpu = sh2.init(.{
        .read8 = bus_read8,
        .read16 = bus_read16,
        .read32 = bus_read32,
        .write8 = bus_write8,
        .write16 = bus_write16,
        .write32 = bus_write32,
        .fetch16 = bus_fetch16,
        .code = bus_code,
    });
    if (rom.special) {
        sh2.reset(&cpu, rom.game[0], rom.game[1]);
    } else {
        sh2.reset(&cpu, rom.game_decrypted[0], rom.game_decrypted[1]);
    }
    cpu.vbr = 0x06000000;
    if ((dip & 0x80) != 0) {
        state.eeprom[0x11] = @intCast(0x100 + (state.eeprom[0x11] & 0xFF));
        state.eeprom[0x29] = @intCast(0x100 + (state.eeprom[0x29] & 0xFF));
    } else {
        state.eeprom[0x11] = @intCast(state.eeprom[0x11] & 0xFF);
        state.eeprom[0x29] = @intCast(state.eeprom[0x29] & 0xFF);
    }
    state.ss_bank_base = 0;
    state.ss_pal_base = 0;
    current_eeprom_read = 0;
    gfxflash_bank = 0;
    paldma_source = 0;
    paldma_dest = 0;
    paldma_fade = 0;
    paldma_length = 0;
    chardma_source = 0;
    chardma_table_address = 0;
    dma_timer = -1;
    dma_status = 0;
    spritelist_dma = 0;
    spritelist_dma_previous = 0;
    interrupt10_count = 0;
    flash_status = 0x80;
    flash_mode = FLASH_NORMAL;
    extra_cycles = 0;
    sound.reset();
}

pub var audio: [2048 * 2]i16 = @splat(0);
pub var audio_frames: usize = 0;

pub fn run_frame() void {
    sh2.new_frame(&cpu);
    var done: i32 = extra_cycles;
    sh2.idle(&cpu, extra_cycles);
    for (0..INTERLEAVE) |index| {
        const step: i32 = @intCast(index);
        for (0..4096) |_| {
            if (dma_timer > 0) {
                done = done + sh2.run(&cpu, dma_timer);
                dma_timer = -1;
                dma_status = dma_status & ~@as(u32, 6);
                sh2.set_irq_line(&cpu, 10, true);
            }
            done = done + sh2.run(&cpu, @divTrunc((step + 1) * FRAME_CYCLES, INTERLEAVE) - done);
            if (dma_timer == -1) {
                break;
            }
        }
        if (interrupt10_count >= 2) {
            interrupt10_count = 0;
            sh2.set_irq_line(&cpu, 10, true);
        } else {
            interrupt10_count = interrupt10_count + 1;
        }
    }
    sh2.set_irq_line(&cpu, 12, true);
    extra_cycles = sh2.total_cycles(&cpu) - FRAME_CYCLES;

    const count = sound.samples_for_frame(@intCast(FRAME_CYCLES), CPU_CLOCK);
    sound.generate(@min(count, 1024));
    @memcpy(audio[0 .. sound.frames * 2], sound.buffer[0 .. sound.frames * 2]);
    audio_frames = sound.frames;
    video.render();
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &inputs,
        &dip,
        &flash_status,
        &flash_mode,
        &cram_bank,
        &current_eeprom_read,
        &gfxflash_bank,
        &paldma_source,
        &paldma_dest,
        &paldma_fade,
        &paldma_length,
        &chardma_source,
        &chardma_table_address,
        &dma_timer,
        &dma_status,
        &spritelist_dma,
        &spritelist_dma_previous,
        &interrupt10_count,
        &extra_cycles,
        &last_normal_byte,
        &last_byte,
        &last_byte2,
        &audio,
        &audio_frames,
    });
}
