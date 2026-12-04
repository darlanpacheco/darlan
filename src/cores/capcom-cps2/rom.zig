const std = @import("std");
const zip = @import("zip.zig");
const sets = @import("sets.zig");
const decrypt = @import("decrypt.zig");

const KIND_PROGRAM: u8 = 1;
const KIND_PROGRAM_PAIR: u8 = 2;
const KIND_GRAPHICS: u8 = 5;
const KIND_GRAPHICS_PAIR: u8 = 6;
const KIND_GRAPHICS_SPLIT_4: u8 = 7;
const KIND_GRAPHICS_SPLIT_8: u8 = 8;
const KIND_GRAPHICS_19XXJ: u8 = 9;
const KIND_Z80: u8 = 10;
const KIND_QSOUND: u8 = 12;
const KIND_QSOUND_SWAPPED: u8 = 13;
const KIND_QSOUND_PAIR: u8 = 14;
const KIND_KEY: u8 = 15;

pub const PROGRAM_SIZE: usize = 0x800000;
pub const GRAPHICS_SIZE: usize = 0x2000000;
pub const Z80_SIZE: usize = 0x40000;
pub const QSOUND_SIZE: usize = 0x800000;

pub var program: [PROGRAM_SIZE]u8 = @splat(0);
pub var code: [PROGRAM_SIZE]u8 = @splat(0);
pub var graphics: [GRAPHICS_SIZE / 4]u32 = @splat(0);
pub var z80: [Z80_SIZE]u8 = @splat(0);
pub var qsound: [QSOUND_SIZE]u8 = @splat(0);
var scratch: [0x400000]u8 = @splat(0);
var work: [0x800000]u8 = @splat(0);
var separate: [256]u32 = @splat(0);

pub var quirks: u8 = 0;
pub var program_length: usize = 0;
pub var code_length: usize = 0;
pub var graphics_length: usize = 0;
pub var z80_length: usize = 0;
pub var qsound_length: usize = 0;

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

    for (sets.sets) |set| {
        var complete = true;
        for (0..set.count) |index| {
            const rom = sets.roms[set.first + index];
            if (zip.find(rom.crc, rom.size) == null) {
                complete = false;
                break;
            }
        }
        if (!complete) {
            continue;
        }

        const named = std.mem.eql(u8, set.name, name);
        if (best) |current| {
            if (set.count < current.count or (set.count == current.count and (best_named or !named))) {
                continue;
            }
        }
        best = set;
        best_named = named;
    }

    return best;
}

fn extract(rom: sets.Rom) bool {
    if (zip.find(rom.crc, rom.size)) |index| {
        return zip.extract(index, &scratch);
    }
    return false;
}

fn load_block(base: usize, source: []const u8, shift: u5) void {
    for (0..0x20000) |index| {
        var pixels = separate[source[index * 4]] | (separate[source[index * 4 + 1]] << 1);
        pixels = pixels << shift;
        graphics[base + index * 2] = graphics[base + index * 2] | pixels;
    }
}

fn load_lane(base: usize, size: usize, shift: u5) void {
    var tile = base;
    var offset: usize = 0;
    for (0..(size >> 19)) |_| {
        load_block(tile, work[offset..], shift);
        tile = tile + 0x40000;
        load_block(tile, work[offset + 2 ..], shift);
        tile = tile + 0x40000;
        offset = offset + 0x80000;
    }
}

fn fetch_single(set: sets.Set, index: usize) ?usize {
    const entry = sets.roms[set.first + index];
    if (!extract(entry) or entry.size > work.len) {
        return null;
    }
    @memcpy(work[0..entry.size], scratch[0..entry.size]);
    return entry.size;
}

fn fetch_pair(set: sets.Set, index: usize) ?usize {
    const first = sets.roms[set.first + index];
    const second = sets.roms[set.first + index + 1];
    if (first.size * 2 > work.len or second.size > first.size) {
        return null;
    }
    if (!extract(first)) {
        return null;
    }
    for (0..first.size) |position| {
        work[position * 2] = scratch[position];
    }
    if (!extract(second)) {
        return null;
    }
    for (0..second.size) |position| {
        work[position * 2 + 1] = scratch[position];
    }
    return first.size * 2;
}

fn fetch_group(set: sets.Set, index: usize, count: usize) ?usize {
    var total: usize = 0;
    for (0..count) |member| {
        const entry = sets.roms[set.first + index + member];
        if (!extract(entry) or total + entry.size > work.len) {
            return null;
        }
        @memcpy(work[total .. total + entry.size], scratch[0..entry.size]);
        total = total + entry.size;
    }
    return total;
}

fn lane_single(set: sets.Set, index: usize, base: usize, shift: u5) bool {
    if (fetch_single(set, index)) |size| {
        load_lane(base, size, shift);
        return true;
    }
    return false;
}

fn lane_pair(set: sets.Set, index: usize, base: usize, shift: u5) bool {
    if (fetch_pair(set, index)) |size| {
        load_lane(base, size, shift);
        return true;
    }
    return false;
}

fn lane_group(set: sets.Set, index: usize, count: usize, base: usize, shift: u5) bool {
    if (fetch_group(set, index, count)) |size| {
        load_lane(base, size, shift);
        return true;
    }
    return false;
}

pub fn load(content: []const u8, game: []const u8) bool {
    if (!zip.open(content)) {
        return false;
    }
    const set = if (find_set(game)) |found| found else return false;
    for (0..256) |index| {
        separate[index] = spread(255 - @as(u32, @intCast(index)));
    }
    @memset(&graphics, 0);
    quirks = set.quirks;
    program_length = 0;
    graphics_length = 0;
    z80_length = 0;
    qsound_length = 0;

    var key: [20]u8 = undefined;
    var has_key = false;
    var wide = false;
    var graphics_count: usize = 0;
    for (0..set.count) |offset| {
        const rom = sets.roms[set.first + offset];
        if (rom.kind == KIND_GRAPHICS or rom.kind == KIND_GRAPHICS_PAIR or rom.kind == KIND_GRAPHICS_SPLIT_4 or rom.kind == KIND_GRAPHICS_SPLIT_8 or rom.kind == KIND_GRAPHICS_19XXJ) {
            graphics_length = graphics_length + rom.size;
            graphics_count = graphics_count + 1;
        }
        if (rom.kind == KIND_GRAPHICS_19XXJ) {
            wide = true;
        }
    }
    if (wide) {
        graphics_length = graphics_count * 0xCD000;
    }

    var graphics_base: usize = 0;
    var index: usize = 0;
    for (0..set.count) |_| {
        if (index >= set.count) {
            break;
        }
        const rom = sets.roms[set.first + index];
        var consumed: usize = 1;
        switch (rom.kind) {
            KIND_PROGRAM => {
                if (!extract(rom) or program_length + rom.size > PROGRAM_SIZE) {
                    return false;
                }
                @memcpy(program[program_length .. program_length + rom.size], scratch[0..rom.size]);
                program_length = program_length + rom.size;
            },
            KIND_GRAPHICS => {
                if (index + 3 >= set.count or graphics_length > GRAPHICS_SIZE) {
                    return false;
                }
                if (!lane_single(set, index, graphics_base, 0) or !lane_single(set, index + 1, graphics_base, 2) or !lane_single(set, index + 2, graphics_base + 1, 0) or !lane_single(set, index + 3, graphics_base + 1, 2)) {
                    return false;
                }
                graphics_base = graphics_base + rom.size;
                consumed = 4;
            },
            KIND_GRAPHICS_PAIR => {
                if (index + 7 >= set.count or graphics_length > GRAPHICS_SIZE) {
                    return false;
                }
                if (!lane_pair(set, index, graphics_base, 0) or !lane_pair(set, index + 2, graphics_base, 2) or !lane_pair(set, index + 4, graphics_base + 1, 0) or !lane_pair(set, index + 6, graphics_base + 1, 2)) {
                    return false;
                }
                graphics_base = graphics_base + rom.size * 2;
                consumed = 8;
            },
            KIND_GRAPHICS_SPLIT_4, KIND_GRAPHICS_SPLIT_8 => {
                var members: usize = 4;
                if (rom.kind == KIND_GRAPHICS_SPLIT_8) {
                    members = 8;
                }
                if (index + members * 4 > set.count or graphics_length > GRAPHICS_SIZE) {
                    return false;
                }
                if (!lane_group(set, index, members, graphics_base, 0) or !lane_group(set, index + members, members, graphics_base, 2) or !lane_group(set, index + members * 2, members, graphics_base + 1, 0) or !lane_group(set, index + members * 3, members, graphics_base + 1, 2)) {
                    return false;
                }
                graphics_base = graphics_base + rom.size * members * 4 / 4;
                consumed = members * 4;
            },
            KIND_GRAPHICS_19XXJ => {
                if (index + 20 > set.count) {
                    return false;
                }
                const bases = [20]usize{ 0, 0, 1, 1, 0x200000, 0x280000, 0x300000, 0x380000, 0x200000, 0x280000, 0x300000, 0x380000, 0x200001, 0x280001, 0x300001, 0x380001, 0x200001, 0x280001, 0x300001, 0x380001 };
                const shifts = [20]u5{ 0, 2, 0, 2, 0, 0, 0, 0, 2, 2, 2, 2, 0, 0, 0, 0, 2, 2, 2, 2 };
                for (0..20) |lane| {
                    if (!lane_single(set, index + lane, bases[lane], shifts[lane])) {
                        return false;
                    }
                }
                consumed = 20;
            },
            KIND_PROGRAM_PAIR => {
                if (index + 1 >= set.count) {
                    return false;
                }
                const first = sets.roms[set.first + index];
                const second = sets.roms[set.first + index + 1];
                if (!extract(first) or program_length + first.size * 2 > PROGRAM_SIZE or second.size != first.size) {
                    return false;
                }
                for (0..first.size) |position| {
                    program[program_length + position * 2 + 1] = scratch[position];
                }
                if (!extract(second)) {
                    return false;
                }
                for (0..second.size) |position| {
                    program[program_length + position * 2] = scratch[position];
                }
                program_length = program_length + first.size * 2;
                consumed = 2;
            },
            KIND_Z80 => {
                if (!extract(rom) or z80_length + rom.size > Z80_SIZE) {
                    return false;
                }
                @memcpy(z80[z80_length .. z80_length + rom.size], scratch[0..rom.size]);
                z80_length = z80_length + rom.size;
            },
            KIND_QSOUND, KIND_QSOUND_SWAPPED => {
                if (!extract(rom) or qsound_length + rom.size > QSOUND_SIZE) {
                    return false;
                }
                for (0..rom.size / 2) |pair| {
                    qsound[qsound_length + pair * 2] = scratch[pair * 2 + 1];
                    qsound[qsound_length + pair * 2 + 1] = scratch[pair * 2];
                }
                qsound_length = qsound_length + rom.size;
            },
            KIND_QSOUND_PAIR => {
                if (index + 1 >= set.count) {
                    return false;
                }
                const first = sets.roms[set.first + index];
                const second = sets.roms[set.first + index + 1];
                if (!extract(first) or qsound_length + first.size * 2 > QSOUND_SIZE or second.size != first.size) {
                    return false;
                }
                for (0..first.size) |position| {
                    qsound[qsound_length + position * 2 + 1] = scratch[position];
                }
                if (!extract(second)) {
                    return false;
                }
                for (0..second.size) |position| {
                    qsound[qsound_length + position * 2] = scratch[position];
                }
                qsound_length = qsound_length + first.size * 2;
                consumed = 2;
            },
            KIND_KEY => {
                if (!extract(rom) or rom.size != 20) {
                    return false;
                }
                @memcpy(&key, scratch[0..20]);
                has_key = true;
            },
            else => {},
        }
        index = index + consumed;
    }
    if (program_length == 0 or graphics_length == 0 or z80_length == 0 or qsound_length == 0) {
        return false;
    }
    if (has_key) {
        code_length = decrypt.decrypt(&key, program[0..program_length], &code);
        if (code_length < program_length) {
            @memcpy(code[code_length..program_length], program[code_length..program_length]);
            code_length = program_length;
        }
    } else {
        @memcpy(code[0..program_length], program[0..program_length]);
        code_length = program_length;
    }
    return true;
}
