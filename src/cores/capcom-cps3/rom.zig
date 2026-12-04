const std = @import("std");
const zip = @import("zip.zig");
const sets = @import("sets.zig");

pub const USER_SIZE: usize = 0x5000000;

pub var bios: [0x20000]u32 = @splat(0);
pub var game: [0x400000]u32 = @splat(0);
pub var game_decrypted: [0x400000]u32 = @splat(0);
pub var user: [USER_SIZE]u8 = @splat(0);
var scratch: [0x800000]u8 = @splat(0);

pub var key1: u32 = 0;
pub var key2: u32 = 0;
pub var special: bool = false;
pub var bios_hack: u32 = 0;
pub var game_hack: u32 = 0;
pub var region_address: u32 = 0;
pub var ncd_address: u32 = 0;
pub var default_dip: u32 = 0;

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

fn entry(set: sets.Set, index: usize) sets.Rom {
    return sets.roms[set.first + index];
}

fn extract(rom: sets.Rom) bool {
    if (rom.size > scratch.len) {
        return false;
    }
    if (zip.find(rom.crc, rom.size)) |index| {
        return zip.extract(index, scratch[0..rom.size]);
    }
    return false;
}

fn rotate_left(value: u32, count: u5) u32 {
    const aux = value >> @intCast(16 - @as(u6, count));
    return ((value << count) | aux) & 0xFFFF;
}

fn rotate_xor(value: u32, x: u32) u32 {
    var result = (value +% rotate_left(value, 2)) & 0xFFFF;
    result = (rotate_left(result, 4) ^ (result & (value ^ x))) & 0xFFFF;
    return result;
}

pub fn mask(address: u32, first_key: u32, second_key: u32) u32 {
    const keyed = address ^ first_key;
    var value = ((keyed & 0xFFFF) ^ 0xFFFF) & 0xFFFF;
    value = rotate_xor(value, second_key & 0xFFFF);
    value = (value ^ ((keyed >> 16) ^ 0xFFFF)) & 0xFFFF;
    value = rotate_xor(value, second_key >> 16);
    value = (value ^ ((keyed & 0xFFFF) ^ (second_key & 0xFFFF))) & 0xFFFF;
    return value | (value << 16);
}

fn big_word(bytes: []const u8) u32 {
    return (@as(u32, bytes[0]) << 24) | (@as(u32, bytes[1]) << 16) | (@as(u32, bytes[2]) << 8) | bytes[3];
}

pub fn load(content: []const u8, name: []const u8) bool {
    if (!zip.open(content)) {
        return false;
    }
    const set = if (find_set(name)) |found| found else return false;
    key1 = set.key1;
    key2 = set.key2;
    special = set.special;
    bios_hack = set.bios_hack;
    game_hack = set.game_hack;
    region_address = set.region;
    ncd_address = set.ncd;
    default_dip = set.dip;

    @memset(&bios, 0);
    @memset(&game, 0);
    @memset(&user, 0);

    var bios_offset: usize = 0;
    for (0..set.count) |index| {
        const rom = entry(set, index);
        if (rom.kind != 1) {
            continue;
        }
        if (!extract(rom) or bios_offset + rom.size > 0x80000) {
            return false;
        }
        for (0..rom.size / 4) |word| {
            const position = bios_offset / 4 + word;
            if (position < bios.len) {
                bios[position] = big_word(scratch[word * 4 ..][0..4]);
            }
        }
        bios_offset = bios_offset + rom.size;
    }
    for (0..0x20000 / 4) |index| {
        const address: u32 = @intCast(index * 4);
        if (address < 0x1FF00 or address > 0x1FF6B) {
            bios[index] = bios[index] ^ mask(address, key1, key2);
        }
    }

    var game_offset: usize = 0;
    var index: usize = 0;
    for (0..set.count) |_| {
        if (index >= set.count) {
            break;
        }
        const rom = entry(set, index);
        if (rom.kind != 2) {
            index = index + 1;
            continue;
        }
        if (rom.size == 0x800000) {
            if (!extract(rom) or game_offset + rom.size > 0x1000000) {
                return false;
            }
            for (0..rom.size / 4) |word| {
                game[game_offset / 4 + word] = big_word(scratch[word * 4 ..][0..4]);
            }
            game_offset = game_offset + rom.size;
            index = index + 1;
        } else {
            if (index + 4 > set.count or game_offset + rom.size * 4 > 0x1000000) {
                return false;
            }
            for (0..4) |lane| {
                const part = entry(set, index + lane);
                if (!extract(part)) {
                    return false;
                }
                for (0..rom.size) |position| {
                    const word_index = game_offset / 4 + position;
                    const shift: u5 = @intCast((3 - lane) * 8);
                    const cleared = game[word_index] & ~(@as(u32, 0xFF) << shift);
                    game[word_index] = cleared | (@as(u32, scratch[position]) << shift);
                }
            }
            game_offset = game_offset + rom.size * 4;
            index = index + 4;
        }
    }
    for (0..game.len) |word| {
        const address: u32 = @intCast(word * 4);
        game_decrypted[word] = game[word] ^ mask(address + 0x06000000, key1, key2);
    }

    var user_offset: usize = 0;
    index = 0;
    for (0..set.count) |_| {
        if (index >= set.count) {
            break;
        }
        const rom = entry(set, index);
        if (rom.kind != 3) {
            index = index + 1;
            continue;
        }
        if (rom.size == 0x800000) {
            if (!extract(rom) or user_offset + rom.size > USER_SIZE) {
                return false;
            }
            @memcpy(user[user_offset .. user_offset + rom.size], scratch[0..rom.size]);
            user_offset = user_offset + rom.size;
            index = index + 1;
        } else {
            if (index + 2 > set.count or user_offset + rom.size * 2 > USER_SIZE) {
                return false;
            }
            for (0..2) |lane| {
                const part = entry(set, index + lane);
                if (!extract(part)) {
                    return false;
                }
                for (0..rom.size) |position| {
                    user[user_offset + position * 2 + lane] = scratch[position];
                }
            }
            user_offset = user_offset + rom.size * 2;
            index = index + 2;
        }
    }
    return true;
}
