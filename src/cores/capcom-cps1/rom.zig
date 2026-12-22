const std = @import("std");
const zip = @import("zip.zig");
const sets = @import("sets.zig");

const KIND_PROGRAM_SWAPPED: u8 = 1;
const KIND_PROGRAM: u8 = 2;
const KIND_TILES: u8 = 3;
const KIND_Z80: u8 = 4;
const KIND_OKI: u8 = 5;
const KIND_QSOUND: u8 = 6;

const PROGRAM_SIZE: usize = 0x800000;
const GRAPHICS_SIZE: usize = 0x1000000;
const Z80_SIZE: usize = 0x80000;
const OKI_SIZE: usize = 0x40000;
const QSOUND_SIZE: usize = 0x800000;
const KABUKI_SIZE: usize = 0x8000;

pub var program: [PROGRAM_SIZE]u8 = @splat(0);
pub var graphics: [GRAPHICS_SIZE / 4]u32 = @splat(0);
pub var z80: [Z80_SIZE]u8 = @splat(0);
pub var z80_opcodes: [KABUKI_SIZE]u8 = @splat(0);
pub var z80_encrypted: [KABUKI_SIZE]u8 = @splat(0);
pub var oki: [OKI_SIZE]u8 = @splat(0);
pub var qsound: [QSOUND_SIZE]u8 = @splat(0);
pub var stars: [0x2000]u8 = @splat(0x0F);
var scratch: [0x400000]u8 = @splat(0);
var separate: [256]u32 = @splat(0);

pub var set: sets.Set = undefined;
pub var program_length: usize = 0;
pub var graphics_length: usize = 0;
pub var z80_length: usize = 0;
pub var oki_length: usize = 0;
pub var qsound_length: usize = 0;

const Placement = struct {
    offset: u32,
    word: bool,
    shift: u5,
};

fn place(offset: u32, word: u32, shift: u5) Placement {
    return .{ .offset = offset, .word = word != 0, .shift = shift };
}

const forgotten = [_]Placement{
    place(0x000000, 0, 0), place(0x000000, 0, 1), place(0x000000, 1, 2), place(0x000004, 0, 0), place(0x000004, 0, 1), place(0x000004, 0, 2),
    place(0x000004, 0, 3), place(0x100000, 0, 0), place(0x100000, 0, 1), place(0x100004, 0, 0), place(0x100004, 0, 1), place(0x100004, 0, 2),
    place(0x100004, 0, 3), place(0x200000, 1, 0), place(0x200000, 0, 2), place(0x200000, 0, 3), place(0x200004, 1, 0), place(0x200004, 0, 2),
    place(0x200004, 0, 3), place(0x300000, 0, 2), place(0x300000, 0, 3), place(0x300004, 0, 2), place(0x300004, 0, 3),
};

const forgotten_a = [_]Placement{
    place(0x000000, 0, 0), place(0x000000, 0, 1), place(0x000000, 1, 2), place(0x000004, 1, 0), place(0x000004, 0, 2),
    place(0x000004, 0, 3), place(0x100000, 0, 0), place(0x100000, 0, 1), place(0x100004, 0, 2), place(0x100004, 0, 3),
    place(0x200000, 1, 0), place(0x200000, 0, 2), place(0x200000, 0, 3), place(0x200004, 1, 0), place(0x200004, 0, 2),
    place(0x200004, 0, 3), place(0x300000, 0, 2), place(0x300000, 0, 3), place(0x300004, 0, 2), place(0x300004, 0, 3),
};

const forgotten_u = [_]Placement{
    place(0x000000, 0, 0), place(0x000000, 0, 1), place(0x000000, 1, 2), place(0x000004, 1, 0), place(0x000004, 0, 2), place(0x000004, 0, 3),
    place(0x100000, 0, 0), place(0x100000, 0, 1), place(0x100004, 0, 2), place(0x100004, 0, 3), place(0x200000, 1, 0), place(0x200000, 0, 2),
    place(0x200000, 0, 3), place(0x200004, 1, 0), place(0x200004, 1, 2), place(0x300000, 0, 2), place(0x300000, 0, 3),
};

fn spread(value: u32) u32 {
    var a = value;
    a = ((a & 0xF0) << 12) | (a & 0x0F);
    a = ((a & 0x000C000C) << 6) | (a & 0x00030003);
    a = ((a & 0x02020202) << 3) | (a & 0x01010101);
    return a;
}

fn find_set(name: []const u8) ?sets.Set {
    var best: ?sets.Set = null;
    var best_named = false;

    for (sets.sets) |candidate| {
        var complete = true;
        for (0..candidate.count) |index| {
            const entry = sets.roms[candidate.first + index];
            if (zip.find(entry.crc, entry.size) == null) {
                complete = false;
                break;
            }
        }
        if (!complete) {
            continue;
        }

        const named = std.mem.eql(u8, candidate.name, name);
        if (best) |current| {
            if (candidate.count < current.count or (candidate.count == current.count and (best_named or !named))) {
                continue;
            }
        }
        best = candidate;
        best_named = named;
    }

    return best;
}

fn extract(index: usize) ?u32 {
    const entry = sets.roms[set.first + index];
    if (zip.find(entry.crc, entry.size)) |found| {
        if (entry.size <= scratch.len and zip.extract(found, &scratch)) {
            return entry.size;
        }
    }
    return null;
}

fn place_tiles(offset: usize, data: []const u8, word: bool, shift: u5) void {
    var step: usize = 1;
    if (word) {
        step = 2;
    }
    for (0..data.len / step) |index| {
        var pixels = separate[data[index * step]];
        if (word) {
            pixels = pixels | (separate[data[index * step + 1]] << 1);
        }
        const target = (offset + index * 8) / 4;
        if (target < graphics.len) {
            graphics[target] = graphics[target] | (pixels << shift);
        }
    }
}

fn load_placed(first: usize, table: []const Placement) bool {
    for (table, 0..) |entry, index| {
        const size = if (extract(first + index)) |value| value else return false;
        place_tiles(entry.offset, scratch[0..size], entry.word, entry.shift);
    }
    return true;
}

fn load_split(first: usize) bool {
    for (0..2) |index| {
        const size = if (extract(first + index)) |value| value else return false;
        const half = size / 2;
        const shift: u5 = @intCast(index * 2);
        place_tiles(0, scratch[0..half], true, shift);
        place_tiles(4, scratch[half..size], true, shift);
    }
    return true;
}

fn load_tiles(first: usize, count: usize, total: usize) bool {
    switch (set.gfx) {
        2 => return load_placed(first, &forgotten),
        3 => return load_placed(first, &forgotten_a),
        4 => return load_placed(first, &forgotten_u),
        5 => return load_split(first),
        else => {},
    }
    var offset: usize = 0;
    var index: usize = 0;
    for (0..count) |_| {
        if (index >= count) {
            break;
        }
        const size = sets.roms[set.first + first + index].size;
        var group: usize = 4;
        if (size < 0x80000) {
            group = 8;
        }
        if (index + group > count) {
            break;
        }
        for (0..group) |member| {
            const length = if (extract(first + index + member)) |value| value else return false;
            if (group == 8) {
                place_tiles(offset + (member / 4) * 4, scratch[0..length], false, @intCast(member & 3));
            } else {
                place_tiles(offset + (member / 2) * 4, scratch[0..length], true, @intCast((member & 1) * 2));
            }
        }
        for (0..group) |member| {
            offset = offset + sets.roms[set.first + first + index + member].size;
        }
        index = index + group;
    }
    return offset <= total;
}

fn load_stars() bool {
    @memset(&stars, 0x0F);
    if (set.stars == 0) {
        return true;
    }
    var gap: usize = 2;
    if (set.stars == 2) {
        gap = 4;
    }
    if (set.stars == 3) {
        gap = 3;
    }
    var stride: usize = 2;
    if (set.stars == 2) {
        stride = 1;
    }
    for (0..2) |layer| {
        const size = if (extract(set.star_start + layer * gap)) |value| value else return false;
        for (0..0x1000) |index| {
            if (index * stride < size) {
                stars[layer * 0x1000 + index] = scratch[index * stride];
            }
        }
    }
    return true;
}

fn bit_swap_low(source: u32, key: u32, select: u32) u32 {
    var value = source;
    if ((select & (@as(u32, 1) << @as(u5, @intCast(key & 7)))) != 0) {
        value = (value & 0xfc) | ((value & 0x01) << 1) | ((value & 0x02) >> 1);
    }
    if ((select & (@as(u32, 1) << @as(u5, @intCast((key >> 4) & 7)))) != 0) {
        value = (value & 0xf3) | ((value & 0x04) << 1) | ((value & 0x08) >> 1);
    }
    if ((select & (@as(u32, 1) << @as(u5, @intCast((key >> 8) & 7)))) != 0) {
        value = (value & 0xcf) | ((value & 0x10) << 1) | ((value & 0x20) >> 1);
    }
    if ((select & (@as(u32, 1) << @as(u5, @intCast((key >> 12) & 7)))) != 0) {
        value = (value & 0x3f) | ((value & 0x40) << 1) | ((value & 0x80) >> 1);
    }
    return value;
}

fn bit_swap_high(source: u32, key: u32, select: u32) u32 {
    var value = source;
    if ((select & (@as(u32, 1) << @as(u5, @intCast((key >> 12) & 7)))) != 0) {
        value = (value & 0xfc) | ((value & 0x01) << 1) | ((value & 0x02) >> 1);
    }
    if ((select & (@as(u32, 1) << @as(u5, @intCast((key >> 8) & 7)))) != 0) {
        value = (value & 0xf3) | ((value & 0x04) << 1) | ((value & 0x08) >> 1);
    }
    if ((select & (@as(u32, 1) << @as(u5, @intCast((key >> 4) & 7)))) != 0) {
        value = (value & 0xcf) | ((value & 0x10) << 1) | ((value & 0x20) >> 1);
    }
    if ((select & (@as(u32, 1) << @as(u5, @intCast(key & 7)))) != 0) {
        value = (value & 0x3f) | ((value & 0x40) << 1) | ((value & 0x80) >> 1);
    }
    return value;
}

fn rotate_left(value: u32) u32 {
    return ((value & 0x7f) << 1) | ((value & 0x80) >> 7);
}

const Key = struct {
    first: u32,
    second: u32,
    address: u32,
    xor: u32,
};

const keys = [_]Key{
    .{ .first = 0x01234567, .second = 0x54163072, .address = 0x5151, .xor = 0x51 },
    .{ .first = 0x76543210, .second = 0x24601357, .address = 0x4343, .xor = 0x43 },
    .{ .first = 0x67452103, .second = 0x75316024, .address = 0x2222, .xor = 0x22 },
    .{ .first = 0x54321076, .second = 0x65432107, .address = 0x3131, .xor = 0x19 },
};

fn decode_byte(source: u32, key: Key, select: u32) u8 {
    var value = bit_swap_low(source, key.first & 0xffff, select & 0xff);
    value = rotate_left(value);
    value = bit_swap_high(value, key.first >> 16, select & 0xff);
    value = value ^ key.xor;
    value = rotate_left(value);
    value = bit_swap_high(value, key.second & 0xffff, select >> 8);
    value = rotate_left(value);
    value = bit_swap_low(value, key.second >> 16, select >> 8);
    return @intCast(value & 0xff);
}

fn decode_kabuki() void {
    const key = keys[set.kabuki - 1];
    @memcpy(&z80_encrypted, z80[0..KABUKI_SIZE]);
    for (0..KABUKI_SIZE) |index| {
        const address: u32 = @intCast(index);
        const source: u32 = z80[index];
        z80_opcodes[index] = decode_byte(source, key, address + key.address);
        z80[index] = decode_byte(source, key, (address ^ 0x1fc0) + key.address + 1);
    }
}

fn swap_bytes(start: usize, length: usize) void {
    for (0..length / 2) |index| {
        const position = start + index * 2;
        const value = program[position];
        program[position] = program[position + 1];
        program[position + 1] = value;
    }
}

fn decrypt_pang() void {
    for (0..0x40000) |index| {
        const position = 0x80000 + index * 2;
        const source: u32 = program[position];
        var target: u32 = 0;
        if ((source & 0x01) != 0) {
            target = target ^ 0x04;
        }
        if ((source & 0x02) != 0) {
            target = target ^ 0x21;
        }
        if ((source & 0x04) != 0) {
            target = target ^ 0x01;
        }
        if ((source & 0x08) == 0) {
            target = target ^ 0x50;
        }
        if ((source & 0x10) != 0) {
            target = target ^ 0x40;
        }
        if ((source & 0x20) != 0) {
            target = target ^ 0x06;
        }
        if ((source & 0x40) != 0) {
            target = target ^ 0x08;
        }
        if ((source & 0x80) == 0) {
            target = target ^ 0x88;
        }
        program[position] = @intCast(target);
    }
}

fn load_program(index: usize, swapped: bool) ?usize {
    const size = if (extract(index)) |value| value else return null;
    if (swapped) {
        if (program_length + size * 2 > PROGRAM_SIZE) {
            return null;
        }
        for (0..size) |position| {
            program[program_length + position * 2 + 1] = scratch[position];
        }
        const second = if (extract(index + 1)) |value| value else return null;
        if (second != size) {
            return null;
        }
        for (0..size) |position| {
            program[program_length + position * 2] = scratch[position];
        }
        program_length = program_length + size * 2;
        return 2;
    }
    if (program_length + size > PROGRAM_SIZE) {
        return null;
    }
    @memcpy(program[program_length .. program_length + size], scratch[0..size]);
    program_length = program_length + size;
    return 1;
}

fn append(index: usize, target: []u8, length: *usize) bool {
    const size = if (extract(index)) |value| value else return false;
    if (length.* + size > target.len) {
        return false;
    }
    @memcpy(target[length.* .. length.* + size], scratch[0..size]);
    length.* = length.* + size;
    return true;
}

pub fn load(content: []const u8, game: []const u8) bool {
    if (!zip.open(content)) {
        return false;
    }
    set = if (find_set(game)) |found| found else return false;
    for (0..256) |index| {
        separate[index] = spread(255 - @as(u32, @intCast(index)));
    }
    @memset(&program, 0);
    @memset(&graphics, 0);
    @memset(&z80, 0);
    @memset(&oki, 0);
    @memset(&qsound, 0);
    program_length = 0;
    z80_length = 0;
    oki_length = 0;
    qsound_length = 0;

    var tiles_first: usize = 0;
    var tiles_count: usize = 0;
    var tiles_size: usize = 0;
    var index: usize = 0;
    for (0..set.count) |_| {
        if (index >= set.count) {
            break;
        }
        const entry = sets.roms[set.first + index];
        var consumed: usize = 1;
        switch (entry.kind) {
            KIND_PROGRAM_SWAPPED, KIND_PROGRAM => {
                consumed = if (load_program(index, entry.kind == KIND_PROGRAM_SWAPPED)) |value| value else return false;
            },
            KIND_TILES => {
                if (tiles_count == 0) {
                    tiles_first = index;
                }
                tiles_count = tiles_count + 1;
                tiles_size = tiles_size + entry.size;
            },
            KIND_Z80 => {
                if (!append(index, &z80, &z80_length)) {
                    return false;
                }
            },
            KIND_OKI => {
                if (!append(index, &oki, &oki_length)) {
                    return false;
                }
            },
            KIND_QSOUND => {
                if (!append(index, &qsound, &qsound_length)) {
                    return false;
                }
            },
            else => {},
        }
        index = index + consumed;
    }
    if (program_length == 0 or tiles_size == 0 or tiles_size > GRAPHICS_SIZE) {
        return false;
    }
    if (!load_tiles(tiles_first, tiles_count, tiles_size) or !load_stars()) {
        return false;
    }
    graphics_length = tiles_size;
    if (set.stars != 0) {
        graphics_length = tiles_size + 0x2000;
    }
    if (set.swap) {
        swap_bytes(0x80000, 0x80000);
    }
    if (set.gfx == 5) {
        decrypt_pang();
    }
    if (set.kabuki != 0) {
        decode_kabuki();
    }
    return true;
}
