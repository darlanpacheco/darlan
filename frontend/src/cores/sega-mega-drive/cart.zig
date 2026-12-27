const std = @import("std");
const eeprom = @import("eeprom.zig");
const taps = @import("taps.zig");

const allocator = std.heap.page_allocator;

pub const SAVE_CAPACITY: usize = 0x10000;

const Mapper = enum { rom, sram, eeprom, ssf2, realtec, ff, rmx3, sbb, yase };

const Entry = struct {
    product: ?[]const u8 = null,
    header: u64 = 0,
    content: u64 = 0,
    mapper: ?Mapper = null,
    chip: ?eeprom.Kind = null,
    sram_start: u32 = 0,
    sram_end: u32 = 0,
    region: u32 = 0,
};

fn by_header(header: u64, board: Mapper) Entry {
    return .{ .header = header, .mapper = board };
}

fn by_product(product: []const u8, memory: eeprom.Kind) Entry {
    return .{ .product = product, .mapper = .eeprom, .chip = memory };
}

fn chip_by_header(header: u64, memory: eeprom.Kind) Entry {
    return .{ .header = header, .mapper = .eeprom, .chip = memory };
}

fn database() [49]Entry {
    return .{
        by_header(0xa9509f505d00db6e, .realtec),
        by_header(0xcf6afbf45299a800, .realtec),
        by_header(0x5499d14fcef32f60, .realtec),
        .{ .product = "T-12056 -00", .mapper = .ssf2 },
        .{ .product = "T-12043 -00", .mapper = .ssf2 },
        by_header(0x7c0e11c426d65105, .ff),
        by_header(0xe144baf931c8b61e, .ff),
        by_header(0x1d1add6f2a64fb99, .rmx3),
        by_header(0x8eff5373b653111e, .sbb),
        by_header(0x2786df4902ef8856, .yase),
        .{ .header = 0x13639e87230c85aa, .mapper = .sram, .sram_start = 0x200001, .sram_end = 0x200fff },
        .{ .product = "T-26013 -00", .mapper = .sram, .sram_start = 0x200000, .sram_end = 0x203fff },
        .{ .content = 0xde0ac4e17a844d10, .mapper = .sram, .sram_start = 0x200000, .sram_end = 0x2003ff },
        .{ .product = "T-50216 -00", .mapper = .sram, .sram_start = 0x200000, .sram_end = 0x203fff },
        .{ .product = "T-50216 -01", .mapper = .sram, .sram_start = 0x200000, .sram_end = 0x203fff },
        .{ .header = 0x31fea3093b231863, .mapper = .sram, .sram_start = 0x200001, .sram_end = 0x203fff },
        .{ .header = 0xe7bb31787f189ebe, .mapper = .sram, .sram_start = 0x200001, .sram_end = 0x20ffff },
        by_product("T-081326 00", eeprom.acclaim_24c02_old),
        by_product("T-81033  00", eeprom.acclaim_24c02_old),
        by_product("T-081276 00", eeprom.acclaim_24c02),
        by_product("T-81406 -00", eeprom.acclaim_24c04),
        by_product("T-081586-00", eeprom.acclaim_24c16),
        by_product("T-81576 -00", eeprom.acclaim_24c65),
        by_product("T-81476 -00", eeprom.acclaim_24c65),
        by_product("T-50176 -00", eeprom.ea_24c01),
        by_product("T-50396 -00", eeprom.ea_24c01),
        by_product("T-50446 -00", eeprom.ea_24c01),
        by_product("T-50516 -00", eeprom.ea_24c01),
        by_product("T-50606 -00", eeprom.ea_24c01),
        by_product("T-12046 -00", eeprom.sega_24c01),
        .{ .product = "T-12053 -00", .header = 0x969a9e19a5850e7c, .mapper = .eeprom, .chip = eeprom.sega_24c01 },
        by_product("MK-1215 -00", eeprom.sega_24c01),
        by_product("MK-1228 -00", eeprom.sega_24c01),
        by_product("G-5538  -00", eeprom.sega_24c01),
        by_product("PR-1993 -00", eeprom.sega_24c01),
        by_product("G-4060  -00", eeprom.sega_24c01),
        by_product("00001211-00", eeprom.sega_24c01),
        by_product("_00004076-00", eeprom.sega_24c01),
        by_product("G-4524  -00", eeprom.sega_24c01),
        by_product("00054503-00", eeprom.sega_24c01),
        by_product("T-120106-00", eeprom.codemasters_24c08),
        by_product("T-120106-50", eeprom.codemasters_24c08),
        chip_by_header(0x34253755ee0eed41, eeprom.codemasters_24c08),
        chip_by_header(0x3241b7da6ce42fec, eeprom.codemasters_24c08),
        by_product("T-120096-50", eeprom.codemasters_24c16),
        chip_by_header(0xe672e84fed6ce270, eeprom.codemasters_24c16),
        chip_by_header(0x290afe3cd27be26c, eeprom.codemasters_24c16),
        by_product("T-120146-50", eeprom.codemasters_24c65),
        .{ .product = "T-119036-50", .region = 8 },
    };
}

var rom: []u8 = &.{};
var mapper: Mapper = .rom;
pub var save: [SAVE_CAPACITY]u8 = @splat(0xFF);
pub var save_size: usize = 0;
pub var region: u32 = 4;
pub var six_buttons = false;
pub var tap: taps.Entry = .{};

var sram_start: u32 = 0;
var sram_end: u32 = 0;
var sram_enabled = false;
var banks: [8]u32 = @splat(0);
var chip: eeprom.Kind = eeprom.sega_24c01;
var boot_mode = true;
var bank_select: u32 = 0;
var bank_size: u32 = 0;
var latch: u8 = 0;

fn hash(data: []const u8) u64 {
    var digest: [16]u8 = undefined;
    std.crypto.hash.Md5.hash(data, &digest, .{});
    return std.mem.readInt(u64, digest[8..16], .big);
}

fn region_code(code: u8) u32 {
    const upper = std.ascii.toUpper(code);
    return switch (upper) {
        0xFF, 0x00, 0xD4, ' ', 'J' => 1,
        4, 'U' => 4,
        'E' => 8,
        '0'...'9' => upper - '0',
        'A'...'D' => upper - 'A' + 10,
        'F' => 15,
        else => 0,
    };
}

fn product_code(header: []const u8, out: *[12]u8) []const u8 {
    for (header[0x82..0x8E], 0..) |value, index| {
        out[index] = if (value < 0x20 or value == 0x7F) ' ' else value;
    }
    return std.mem.trim(u8, out, " ");
}

fn long_at(at: usize) u32 {
    return std.mem.readInt(u32, rom[at..][0..4], .big);
}

pub fn load(content: []const u8, saved: ?[*]const u8, saved_size: usize) bool {
    unload();
    if (content.len < 0x200 or content.len > 1024 * 1024 * 32) {
        return false;
    }
    const size = content.len + (content.len & 1);
    if (allocator.alloc(u8, size)) |memory| {
        rom = memory;
    } else |_| {
        return false;
    }
    rom[size - 1] = 0;
    @memcpy(rom[0..content.len], content);

    const header = rom[0x100..0x200];
    var product_buffer: [12]u8 = undefined;
    const product = product_code(header, &product_buffer);
    region = region_code(header[0xF0]);
    six_buttons = std.mem.indexOfScalar(u8, header[0x90..0xA0], '6') != null;

    var sram_type = long_at(0x1B0);
    var start = long_at(0x1B4);
    var end = long_at(0x1B8);
    var forced: ?Mapper = null;
    chip = eeprom.sega_24c01;
    tap = taps.find(content, product);
    const header_hash = hash(header);
    const content_hash = hash(content);
    for (database()) |entry| {
        if (entry.header != 0 and entry.header != header_hash) {
            continue;
        }
        if (entry.content != 0 and entry.content != content_hash) {
            continue;
        }
        if (entry.product) |wanted| {
            if (!std.mem.eql(u8, wanted, product)) {
                continue;
            }
        }
        forced = entry.mapper;
        if (entry.chip) |found| {
            chip = found;
        }
        if (entry.sram_start != 0) {
            start = entry.sram_start;
            end = entry.sram_end;
            sram_type = 0x5241F820;
        }
        if (entry.region != 0) {
            region = entry.region;
        }
        break;
    }
    if (sram_type == 0x5241F820 and start == 0x20202020) {
        sram_type = 0x20202020;
    }
    if (forced) |found| {
        mapper = found;
    } else if (sram_type == 0x5241F820) {
        mapper = .sram;
    } else if (sram_type == 0x5241E840) {
        mapper = .eeprom;
    } else {
        mapper = .rom;
    }

    save = @splat(0xFF);
    save_size = 0;
    switch (mapper) {
        .sram => {
            sram_start = start & 0xFFFFFE;
            sram_end = end | 1;
            if (sram_end -% sram_start >= 0x10000 or sram_start == sram_end) {
                sram_end = sram_start + 0xFFFF;
            }
            save_size = sram_end - sram_start + 1;
        },
        .eeprom => save_size = chip.size_mask + 1,
        .ff, .yase => save_size = 0x4000,
        else => {},
    }
    if (saved) |data| {
        if (saved_size == save_size) {
            @memcpy(save[0..save_size], data[0..save_size]);
        }
    }
    return true;
}

pub fn unload() void {
    if (rom.len != 0) {
        allocator.free(rom);
        rom = &.{};
    }
}

pub fn reset() void {
    sram_enabled = rom.len <= sram_start;
    for (&banks, 0..) |*bank, index| {
        bank.* = @intCast(index);
    }
    boot_mode = true;
    bank_select = 0;
    bank_size = 0;
    latch = 0;
    if (mapper == .eeprom) {
        eeprom.reset(chip, save[0..save_size]);
    }
}

fn rom_byte(offset: usize) u32 {
    if (offset >= rom.len) {
        return 0;
    }
    return rom[offset];
}

fn rom_word(offset: usize) u32 {
    const at = offset & ~@as(usize, 1);
    if (at >= rom.len) {
        return 0;
    }
    return (@as(u32, rom[at]) << 8) | rom[at + 1];
}

fn in_sram(address: u32) bool {
    return address >= sram_start and address <= sram_end;
}

fn mapped(address: u32) usize {
    switch (mapper) {
        .ssf2 => return (@as(usize, banks[(address >> 19) & 7]) << 19) | (address & 0x7FFFF),
        .realtec => {
            if (boot_mode) {
                return (address & 0x1FFF) | 0x7E000;
            }
            return (address & (0x20000 *% bank_size -% 1)) | (bank_select * 0x20000);
        },
        else => return address,
    }
}

fn extra(address: u32) ?u32 {
    switch (mapper) {
        .rmx3 => {
            if (address == 0xA13000) {
                return 0x0C;
            }
            if (address == 0x400004) {
                return 0x88;
            }
        },
        .sbb => {
            if (address == 0x400000) {
                return 0x55;
            }
            if (address == 0x400002) {
                return 0x0F;
            }
        },
        .yase => {
            switch (address) {
                0x400000 => return 0x63,
                0x400002 => return 0x98,
                0x400004 => return 0xC9,
                0x400006 => return 0x18,
                else => {},
            }
        },
        else => {},
    }
    return null;
}

pub fn read8(address: u32) ?u32 {
    switch (mapper) {
        .sram => {
            if (sram_enabled and in_sram(address)) {
                return save[address - sram_start];
            }
        },
        .eeprom => {
            if (address == chip.sda_out) {
                return eeprom.read(false) & 0xFF;
            }
        },
        .ff => {
            if (address >= 0x200000 and address <= 0x203FFF and (address & 1) != 0) {
                return save[address & 0x3FFF];
            }
            if (address == 0x400006) {
                return latch;
            }
            if (address >= 0x400000) {
                return rom_byte((address & 0xFFFFF) + 61 * 32768);
            }
        },
        .yase => {
            if (address >= 0x200000 and address <= 0x201FFF and (address & 1) != 0) {
                return save[address & 0x3FFF];
            }
        },
        else => {},
    }
    if (address < 0x400000) {
        return rom_byte(mapped(address));
    }
    return extra(address);
}

pub fn read16(address: u32) ?u32 {
    switch (mapper) {
        .sram => {
            if (sram_enabled and in_sram(address)) {
                const at = address - sram_start;
                return (@as(u32, save[at]) << 8) | save[at + 1];
            }
        },
        .eeprom => {
            if (address == (chip.sda_out & 0xFFFFFE)) {
                return eeprom.read(true) & 0xFFFF;
            }
        },
        .ff => {
            if (address >= 0x200000 and address <= 0x203FFF) {
                const at = address & 0x3FFE;
                return (@as(u32, save[at]) << 8) | save[at + 1];
            }
        },
        .yase => {
            if (address >= 0x200000 and address <= 0x201FFF) {
                const at = address & 0x3FFE;
                return (@as(u32, save[at]) << 8) | save[at + 1];
            }
        },
        else => {},
    }
    if (address < 0x400000) {
        return rom_word(mapped(address));
    }
    return extra(address);
}

fn write_bank(address: u32, value: u32) void {
    if (address >= 0xA130F2) {
        banks[(address >> 1) & 7] = value & 0x3F;
    }
}

fn write_realtec(address: u32, value: u32) void {
    switch (address & 0xC06000) {
        0x400000 => {
            boot_mode = (value & 1) == 0;
            bank_select = (bank_select & ~@as(u32, 0xC)) | ((value & 6) << 2);
        },
        0x402000 => bank_size = value,
        0x404000 => bank_select = (bank_select & ~@as(u32, 0x7)) | (value & 7),
        else => {},
    }
}

pub fn write8(address: u32, value: u32) void {
    const byte: u8 = @truncate(value);
    switch (mapper) {
        .sram => {
            if (address == 0xA130F1) {
                sram_enabled = (value & 1) != 0;
            }
            if (in_sram(address)) {
                save[address - sram_start] = byte;
            }
        },
        .eeprom => {
            if (address == chip.sda_in or address == chip.scl) {
                eeprom.write(address, value, false);
            }
        },
        .ssf2 => {
            if (address >= 0xA130F1 and address <= 0xA130FF and (address & 1) != 0) {
                write_bank(address, value);
            }
        },
        .realtec => write_realtec(address, value),
        .ff, .yase => {
            if (address >= 0x200000 and address <= 0x203FFF and (address & 1) != 0) {
                save[address & 0x3FFF] = byte;
            } else if (address == 0x400006) {
                latch = byte;
            }
        },
        else => {},
    }
}

pub fn write16(address: u32, value: u32) void {
    switch (mapper) {
        .sram => {
            if (address == 0xA130F0) {
                sram_enabled = (value & 1) != 0;
            }
            if (in_sram(address)) {
                const at = address - sram_start;
                save[at] = @truncate(value >> 8);
                save[at + 1] = @truncate(value);
            }
        },
        .eeprom => {
            if (address == (chip.sda_in & 0xFFFFFE) or address == (chip.scl & 0xFFFFFE)) {
                eeprom.write(address, value, true);
            }
        },
        .ssf2 => {
            if (address >= 0xA130F0 and address <= 0xA130FE) {
                write_bank(address, value);
            }
        },
        .realtec => write_realtec(address, value),
        .ff, .yase => {
            if (address >= 0x200000 and address <= 0x203FFF) {
                const at = address & 0x3FFE;
                save[at] = @truncate(value >> 8);
                save[at + 1] = @truncate(value);
            }
        },
        else => {},
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &mapper,
        &save,
        &save_size,
        &region,
        &six_buttons,
        &sram_start,
        &sram_end,
        &sram_enabled,
        &banks,
        &chip,
        &boot_mode,
        &bank_select,
        &bank_size,
        &latch,
    });
}
