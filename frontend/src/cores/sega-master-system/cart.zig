const std = @import("std");

const ROM_SIZE: usize = 0x100000;
pub const RAM_SIZE: usize = 0x8000;

const Mapper = enum { none, sega, codemasters };

const codemasters_games = [_]u32{ 0x29822980, 0xB9664AE1, 0xA577CE46, 0x8813514B, 0xAA140C9C, 0xEA5C3A6F };
const power_strike_2: u32 = 0xA109A6FE;

var rom: [ROM_SIZE]u8 = @splat(0xFF);
pub var ram: [RAM_SIZE]u8 = @splat(0);
pub var ram_used = false;
pub var pal = false;

var mapper = Mapper.none;
var page_mask: u32 = 0;
var rom_mask: u32 = 0;
var frame: [4]u8 = @splat(0);
var bank_add: u32 = 0;
var banks: [3]u8 = @splat(0);

pub fn load(content: []const u8, save: ?[*]const u8, save_size: usize) bool {
    var data = content;
    if ((data.len & 512) != 0) {
        data = data[512..];
    }
    if (data.len == 0 or data.len > ROM_SIZE) {
        return false;
    }
    @memset(&rom, 0xFF);
    @memcpy(rom[0..data.len], data);

    const pages: u32 = @intCast(data.len / 0x2000);
    var rounded: u32 = 1;
    for (0..8) |_| {
        if (rounded < pages) {
            rounded = rounded * 2;
        }
    }
    page_mask = (rounded - 1) >> 1;
    rom_mask = rounded * 0x2000 - 1;

    mapper = if (data.len <= 40960) .none else .sega;
    pal = false;
    const crc = std.hash.Crc32.hash(data);
    for (codemasters_games) |game| {
        if (crc == game) {
            mapper = .codemasters;
            pal = true;
        }
    }
    if (crc == power_strike_2) {
        pal = true;
    }

    @memset(&ram, 0);
    ram_used = false;
    if (save) |bytes| {
        const length = @min(save_size, RAM_SIZE);
        if (length > 0) {
            @memcpy(ram[0..length], bytes[0..length]);
            ram_used = true;
        }
    }
    reset();
    return true;
}

pub fn reset() void {
    banks = @splat(0);
    frame = .{ 0, 0, 1, 2 };
    bank_add = 0;
}

fn banked(bank: u32, address: u32) u32 {
    return rom[(address & 0x3FFF) + ((bank & page_mask) << 14)];
}

pub fn read(address: u32) u32 {
    switch (mapper) {
        .codemasters => {
            if (address < 0x4000) {
                return banked(banks[0], address);
            }
            if (address < 0x8000) {
                return banked(banks[1], address);
            }
            if (address >= 0xA000 and (banks[1] & 0x80) != 0) {
                return ram[address & 0x1FFF];
            }
            return banked(banks[2], address);
        },
        .sega => {
            if (address < 0x0400) {
                return rom[address];
            }
            if (address < 0x4000) {
                return banked(frame[1] + bank_add, address);
            }
            if (address < 0x8000) {
                return banked(frame[2] + bank_add, address);
            }
            if ((frame[0] & 0x08) != 0) {
                const base: u32 = if ((frame[0] & 0x04) != 0) 0x4000 else 0;
                return ram[base + (address & 0x3FFF)];
            }
            return banked(frame[3] + bank_add, address);
        },
        .none => return rom[address & rom_mask],
    }
}

fn write_ram(offset: u32, value: u8) void {
    ram[offset] = value;
    ram_used = true;
}

pub fn write(address: u32, value: u8) void {
    switch (mapper) {
        .codemasters => {
            if (address >= 0xC000) {
                return;
            }
            if ((banks[1] & 0x80) != 0 and address >= 0xA000) {
                write_ram(address & 0x1FFF, value);
            } else {
                banks[address >> 14] = value;
            }
        },
        .sega => {
            if (address >= 0x8000 and address < 0xC000) {
                if ((frame[0] & 0x08) != 0) {
                    const base: u32 = if ((frame[0] & 0x04) != 0) 0x4000 else 0;
                    write_ram(base + (address & 0x3FFF), value);
                }
                return;
            }
            if (address >= 0xFFFC) {
                frame[address & 3] = value;
                if (address >= 0xFFFD) {
                    const offsets = [4]u32{ 0x00, 0x18, 0x10, 0x08 };
                    bank_add = offsets[frame[0] & 3];
                }
            }
        },
        .none => {},
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &ram,
        &ram_used,
        &pal,
        &mapper,
        &page_mask,
        &rom_mask,
        &frame,
        &bank_add,
        &banks,
    });
}
