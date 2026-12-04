const std = @import("std");
const zip = @import("zip.zig");
const sets = @import("sets.zig");
const decrypt = @import("decrypt.zig");
const sma = @import("sma.zig");

const FLAG_SWAP_PROGRAM: u16 = 0x0001;
const FLAG_SWAP_SOUND: u16 = 0x0002;
const FLAG_SWAP_SPRITES: u16 = 0x0004;
const FLAG_CMC42: u16 = 0x0008;
const FLAG_CMC50: u16 = 0x0010;
const FLAG_ALTERNATE_TEXT: u16 = 0x0020;
const FLAG_SMA: u16 = 0x0040;
const FLAG_ENCRYPTED_SOUND: u16 = 0x0100;
const FLAG_PROGRAM_32: u16 = 0x0200;
const FLAG_SPRITES_32: u16 = 0x0400;

pub const CODE_SIZE: usize = 0x1000000;
pub const SPRITE_SIZE: usize = 0x4000000;
pub const ADPCM_SIZE: usize = 0x1000000;

pub var bios: [0x80000]u8 = @splat(0);
pub var bios_sound: [0x20000]u8 = @splat(0);
pub var bios_text: [0x20000]u8 = @splat(0);
pub var zoom: [0x20000]u8 = @splat(0);

pub var code: [CODE_SIZE]u8 = @splat(0);
pub var text: [0x80000]u8 = @splat(0);
pub var sprites: [SPRITE_SIZE / 4]u32 = @splat(0);
pub var sound: [0x80000]u8 = @splat(0);
pub var adpcm_a: [ADPCM_SIZE]u8 = @splat(0);
pub var adpcm_b: [ADPCM_SIZE]u8 = @splat(0);
var scratch: [0x800000]u8 = @splat(0);

pub var code_length: usize = 0;
pub var text_length: usize = 0;
pub var sprite_length: usize = 0;
pub var adpcm_a_length: usize = 0;
pub var adpcm_b_length: usize = 0;
pub var tile_mask: u32 = 0;
pub var tile_count: u32 = 0;
pub var flags: u16 = 0;
pub var control: u8 = 0;
pub var initializer: u8 = 0;
pub var game_id: u8 = 0;
pub var text_mode: u8 = 0;
pub var sma_game: sma.Game = sma.kof99;
var cmc_buffer: [0x1000000]u8 = @splat(0);

pub const GAME_NONE: u8 = 0;
pub const GAME_KOF98: u8 = 1;
pub const GAME_KOF99: u8 = 2;
pub const GAME_GAROU: u8 = 3;
pub const GAME_MSLUG3: u8 = 4;
pub const GAME_KOF2000: u8 = 5;
pub const GAME_KOF2002: u8 = 6;
pub const GAME_MSLUG5: u8 = 7;
pub const GAME_MSLUG4: u8 = 8;

const game_names = [_][]const u8{ "", "kof98", "kof99", "garou", "mslug3", "kof2000", "kof2002", "mslug5", "mslug4" };

fn identify(game: []const u8) u8 {
    for (game_names, 0..) |name, index| {
        if (index > 0 and std.mem.eql(u8, name, game)) {
            return @intCast(index);
        }
    }
    return GAME_NONE;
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

fn extract_by(crc: u32, size: u32, output: []u8) bool {
    if (zip.find(crc, size)) |index| {
        return zip.extract(index, output);
    }
    return false;
}

pub fn load_system(data: []const u8) bool {
    if (!zip.open(data)) {
        return false;
    }
    if (!extract_by(0x91B64BE3, 0x20000, bios[0..0x20000])) {
        return false;
    }
    for (1..4) |copy| {
        @memcpy(bios[copy * 0x20000 .. (copy + 1) * 0x20000], bios[0..0x20000]);
    }
    if (!extract_by(0x94416D67, 0x20000, &bios_sound) or !extract_by(0xC2EA0CFD, 0x20000, &bios_text) or !extract_by(0x5A86CFF2, 0x20000, &zoom)) {
        return false;
    }
    for (0..0x20000 / 32) |tile| {
        decode_text_tile(bios_text[tile * 32 .. tile * 32 + 32]);
    }
    return true;
}

fn extract(rom: sets.Rom) bool {
    if (rom.size > scratch.len) {
        return false;
    }
    return extract_by(rom.crc, rom.size, &scratch);
}

fn entry(set: sets.Set, index: usize) sets.Rom {
    return sets.roms[set.first + index];
}

fn first_of(set: sets.Set, kind: u8) ?usize {
    for (0..set.count) |index| {
        if (entry(set, index).kind == kind) {
            return index;
        }
    }
    return null;
}

fn count_of(set: sets.Set, first: usize, kind: u8) usize {
    var count: usize = 0;
    for (first..set.count) |index| {
        if (entry(set, index).kind != kind) {
            break;
        }
        count = count + 1;
    }
    return count;
}

fn sprite_bytes() []u8 {
    return std.mem.sliceAsBytes(sprites[0..]);
}

fn decode_text_tile(tile: []u8) void {
    var buffer: [32]u8 = undefined;
    for (0..8) |index| {
        buffer[index * 4] = tile[16 + index];
        buffer[1 + index * 4] = tile[24 + index];
        buffer[2 + index * 4] = tile[index];
        buffer[3 + index * 4] = tile[8 + index];
    }
    for (0..32) |index| {
        tile[index] = (buffer[index] << 4) | (buffer[index] >> 4);
    }
}

fn decode_sprite_tile(tile: []const u8, output: []u32) void {
    for (0..16) |row| {
        var high: u32 = 0;
        var low: u32 = 0;
        for (0..8) |column| {
            const shift: u3 = @intCast(column);
            var pixel_high: u32 = 0;
            pixel_high = pixel_high | (@as(u32, (tile[67 + row * 4] >> shift) & 1) << 3);
            pixel_high = pixel_high | (@as(u32, (tile[65 + row * 4] >> shift) & 1) << 2);
            pixel_high = pixel_high | (@as(u32, (tile[66 + row * 4] >> shift) & 1) << 1);
            pixel_high = pixel_high | @as(u32, (tile[64 + row * 4] >> shift) & 1);
            high = high | (pixel_high << @as(u5, @intCast(column * 4)));
            var pixel_low: u32 = 0;
            pixel_low = pixel_low | (@as(u32, (tile[3 + row * 4] >> shift) & 1) << 3);
            pixel_low = pixel_low | (@as(u32, (tile[1 + row * 4] >> shift) & 1) << 2);
            pixel_low = pixel_low | (@as(u32, (tile[2 + row * 4] >> shift) & 1) << 1);
            pixel_low = pixel_low | @as(u32, (tile[row * 4] >> shift) & 1);
            low = low | (pixel_low << @as(u5, @intCast(column * 4)));
        }
        output[row * 2] = high;
        output[row * 2 + 1] = low;
    }
}

fn set_sma_game() bool {
    if (game_id == GAME_KOF99) {
        sma_game = sma.kof99;
    } else if (game_id == GAME_GAROU) {
        sma_game = sma.garou;
    } else if (game_id == GAME_MSLUG3) {
        sma_game = sma.mslug3;
    } else if (game_id == GAME_KOF2000) {
        sma_game = sma.kof2000;
    } else {
        return false;
    }
    return true;
}

fn load_code(set: sets.Set) bool {
    @memset(&code, 0);
    var code_start: usize = 0;
    if ((flags & FLAG_SMA) != 0) {
        const sma_index = if (first_of(set, 9)) |value| value else return false;
        const sma_rom = entry(set, sma_index);
        if (!extract(sma_rom)) {
            return false;
        }
        @memcpy(code[0xC0000 .. 0xC0000 + sma_rom.size], scratch[0..sma_rom.size]);
        code_start = 0x100000;
    }
    const code_first = if (first_of(set, 1)) |value| value else return false;
    const code_count = count_of(set, code_first, 1);
    code_length = code_start;
    var consumed: usize = 0;
    for (0..code_count) |member| {
        if (member < consumed) {
            continue;
        }
        const rom = entry(set, code_first + member);
        if (member == 0 and (flags & FLAG_PROGRAM_32) != 0) {
            if (code_count < 2) {
                return false;
            }
            const second = entry(set, code_first + 1);
            if (!extract(rom) or code_length + rom.size * 2 > CODE_SIZE) {
                return false;
            }
            for (0..rom.size) |position| {
                code[code_length + position * 2] = scratch[position];
            }
            if (!extract(second)) {
                return false;
            }
            for (0..rom.size) |position| {
                code[code_length + position * 2 + 1] = scratch[position];
            }
            for (0..rom.size / 2) |group| {
                const base = code_length + group * 4;
                const swap = code[base + 1];
                code[base + 1] = code[base + 2];
                code[base + 2] = swap;
            }
            code_length = code_length + rom.size * 2;
            consumed = 2;
            continue;
        }
        if (!extract(rom) or code_length + rom.size > CODE_SIZE) {
            return false;
        }
        @memcpy(code[code_length .. code_length + rom.size], scratch[0..rom.size]);
        if (member == 0 and (flags & FLAG_SWAP_PROGRAM) != 0) {
            const half = rom.size / 2;
            for (0..half) |position| {
                const swap = code[code_length + position];
                code[code_length + position] = code[code_length + position + half];
                code[code_length + position + half] = swap;
            }
        }
        code_length = code_length + rom.size;
    }
    code_length = (code_length + 0xFFFFF) & ~@as(usize, 0xFFFFF);
    switch (game_id) {
        GAME_KOF98 => decrypt.decrypt_kof98(&code, &cmc_buffer),
        GAME_KOF99 => decrypt.decrypt_kof99(&code, &cmc_buffer),
        GAME_GAROU => decrypt.decrypt_garou(&code, &cmc_buffer),
        GAME_MSLUG3 => decrypt.decrypt_mslug3(&code, &cmc_buffer),
        GAME_KOF2000 => decrypt.decrypt_kof2000(&code, &cmc_buffer),
        GAME_KOF2002 => decrypt.decrypt_kof2002_program(&code, &cmc_buffer),
        GAME_MSLUG5 => decrypt.decrypt_mslug5_program(&code, &cmc_buffer),
        else => {},
    }
    return true;
}

fn load_sprites(set: sets.Set) bool {
    const sprite_first = if (first_of(set, 3)) |value| value else return false;
    const sprite_count = count_of(set, sprite_first, 3);
    if (sprite_count < 2) {
        return false;
    }
    var largest: usize = 0;
    for (0..sprite_count - 2) |member| {
        const size = entry(set, sprite_first + member).size;
        if (size > largest) {
            largest = size;
        }
    }
    sprite_length = largest * (sprite_count - 2) + entry(set, sprite_first + sprite_count - 2).size * 2;
    if ((flags & FLAG_SWAP_SPRITES) != 0 and sprite_count == 2) {
        sprite_length = 0x600000;
    }
    if (sprite_length > SPRITE_SIZE or (flags & FLAG_SPRITES_32) != 0) {
        return false;
    }
    const bytes = sprite_bytes();
    @memset(bytes[0..sprite_length], 0);
    if ((flags & (FLAG_CMC42 | FLAG_CMC50)) != 0) {
        const chip: *const decrypt.Tables = if ((flags & FLAG_CMC42) != 0) &decrypt.cmc42 else &decrypt.cmc50;
        const extra = decrypt.protection_xor(&sound);
        const span = entry(set, sprite_first).size * 2;
        for (0..sprite_count / 2) |pair| {
            const even = entry(set, sprite_first + pair * 2);
            const odd = entry(set, sprite_first + pair * 2 + 1);
            if (!extract(even)) {
                return false;
            }
            for (0..even.size) |position| {
                cmc_buffer[position * 2] = scratch[position];
            }
            if (!extract(odd)) {
                return false;
            }
            for (0..odd.size) |position| {
                cmc_buffer[position * 2 + 1] = scratch[position];
            }
            if (pair * span < 0x4000000) {
                for (0..span / 0x400000) |block| {
                    decrypt.cmc_decrypt(chip, extra, bytes, cmc_buffer[block * 0x400000 ..][0..0x400000], pair * span + block * 0x400000, 0x400000, sprite_length);
                }
            }
        }
        return true;
    }
    var sprite_offset: usize = 0;
    for (0..sprite_count / 2) |pair| {
        const even = entry(set, sprite_first + pair * 2);
        const odd = entry(set, sprite_first + pair * 2 + 1);
        if (!extract(even) or sprite_offset + even.size * 2 > SPRITE_SIZE) {
            return false;
        }
        for (0..even.size) |position| {
            bytes[sprite_offset + position * 2] = scratch[position];
        }
        if (!extract(odd)) {
            return false;
        }
        for (0..odd.size) |position| {
            bytes[sprite_offset + position * 2 + 1] = scratch[position];
        }
        if (pair < sprite_count / 2 - 1) {
            sprite_offset = sprite_offset + largest * 2;
        } else {
            sprite_offset = sprite_offset + even.size * 2;
        }
    }
    if ((flags & FLAG_SWAP_SPRITES) != 0) {
        var temporary: [0x400000]u8 = undefined;
        @memcpy(&temporary, bytes[0x200000..0x600000]);
        for (0..0x100000) |word| {
            bytes[0x200000 + word * 2] = temporary[0x200000 + word * 2];
            bytes[0x200000 + word * 2 + 1] = temporary[0x200000 + word * 2 + 1];
            bytes[0x400000 + word * 2] = temporary[word * 2];
            bytes[0x400000 + word * 2 + 1] = temporary[word * 2 + 1];
        }
    }
    return true;
}

fn load_text(set: sets.Set) bool {
    @memset(&text, 0);
    text_length = 0;
    if (first_of(set, 2)) |index| {
        const rom = entry(set, index);
        if (!extract(rom) or rom.size > text.len) {
            return false;
        }
        @memcpy(text[0..rom.size], scratch[0..rom.size]);
        text_length = rom.size;
    } else if ((flags & (FLAG_CMC42 | FLAG_CMC50)) != 0) {
        decrypt.extract_text(sprite_bytes()[0..sprite_length], text[0..0x80000]);
        text_length = 0x80000;
    }
    for (0..text_length / 32) |tile| {
        decode_text_tile(text[tile * 32 .. tile * 32 + 32]);
    }
    text_mode = 0;
    if (text_length > 0x40000) {
        text_mode = 1;
        if ((flags & FLAG_ALTERNATE_TEXT) != 0) {
            text_mode = 2;
        }
    }
    return true;
}

pub fn load(content: []const u8, game: []const u8) bool {
    if (!zip.open(content)) {
        return false;
    }
    const set = if (find_set(game)) |found| found else return false;
    flags = set.flags;
    control = set.control;
    initializer = set.init;
    game_id = identify(set.name);
    if ((flags & FLAG_SMA) != 0 and !set_sma_game()) {
        return false;
    }
    if ((flags & FLAG_PROGRAM_32) != 0 and game_id != GAME_MSLUG5) {
        return false;
    }

    if (!load_code(set)) {
        return false;
    }

    @memset(&sound, 0);
    if (first_of(set, 4)) |index| {
        const rom = entry(set, index);
        if (!extract(rom) or rom.size > sound.len) {
            return false;
        }
        @memcpy(sound[0..rom.size], scratch[0..rom.size]);
    } else {
        return false;
    }
    if ((flags & FLAG_ENCRYPTED_SOUND) != 0) {
        decrypt.decrypt_sound_program(&sound);
    }

    if (!load_sprites(set)) {
        return false;
    }
    if (!load_text(set)) {
        return false;
    }
    var power: u32 = 1;
    for (0..32) |_| {
        if (power >= sprite_length) {
            break;
        }
        power = power << 1;
    }
    tile_mask = (power >> 7) - 1;
    tile_count = @intCast(sprite_length >> 7);
    const bytes = sprite_bytes();
    for (0..sprite_length / 128) |tile| {
        var raw: [128]u8 = undefined;
        @memcpy(&raw, bytes[tile * 128 .. tile * 128 + 128]);
        decode_sprite_tile(&raw, sprites[tile * 32 .. tile * 32 + 32]);
    }

    adpcm_a_length = 0;
    adpcm_b_length = 0;
    if (first_of(set, 5)) |first| {
        const count = count_of(set, first, 5);
        const stride = entry(set, first).size;
        for (0..count) |member| {
            const rom = entry(set, first + member);
            if (!extract(rom) or stride * member + rom.size > ADPCM_SIZE) {
                return false;
            }
            @memcpy(adpcm_a[stride * member .. stride * member + rom.size], scratch[0..rom.size]);
        }
        var largest_adpcm: usize = 0;
        for (0..count) |member| {
            const size = entry(set, first + member).size;
            if (size > largest_adpcm) {
                largest_adpcm = size;
            }
        }
        adpcm_a_length = largest_adpcm * count;
        if ((flags & FLAG_SWAP_SOUND) != 0) {
            for (0..0x200000) |position| {
                const swap = adpcm_a[position];
                adpcm_a[position] = adpcm_a[0x200000 + position];
                adpcm_a[0x200000 + position] = swap;
            }
        }
        switch (game_id) {
            GAME_KOF2002 => decrypt.decrypt_pcm_xor(&adpcm_a, &cmc_buffer, 0xA5000, 0, .{ 0xF9, 0xE0, 0x5D, 0xF3, 0xEA, 0x92, 0xBE, 0xEF }),
            GAME_MSLUG5 => decrypt.decrypt_pcm_xor(&adpcm_a, &cmc_buffer, 0x4E001, 0xFE2CF6, .{ 0xC3, 0xFD, 0x81, 0xAC, 0x6D, 0xE7, 0xBF, 0x9E }),
            GAME_MSLUG4 => decrypt.decrypt_pcm_swap(&adpcm_a, 0x1000000, 1),
            else => {},
        }
    }
    if (first_of(set, 6)) |first| {
        const count = count_of(set, first, 6);
        var offset: usize = 0;
        for (0..count) |member| {
            const rom = entry(set, first + member);
            if (!extract(rom) or offset + rom.size > ADPCM_SIZE) {
                return false;
            }
            @memcpy(adpcm_b[offset .. offset + rom.size], scratch[0..rom.size]);
            offset = offset + rom.size;
        }
        adpcm_b_length = offset;
    } else {
        @memcpy(adpcm_b[0..adpcm_a_length], adpcm_a[0..adpcm_a_length]);
        adpcm_b_length = adpcm_a_length;
    }
    return true;
}
