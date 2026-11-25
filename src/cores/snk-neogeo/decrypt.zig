const tables = @import("cmc_tables.zig");

pub const Tables = struct {
    type0_t03: *const [256]u8,
    type0_t12: *const [256]u8,
    type1_t03: *const [256]u8,
    type1_t12: *const [256]u8,
    address_8_15_xor1: *const [256]u8,
    address_8_15_xor2: *const [256]u8,
    address_16_23_xor1: *const [256]u8,
    address_16_23_xor2: *const [256]u8,
    address_0_7_xor: *const [256]u8,
};

pub const cmc42 = Tables{
    .type0_t03 = &tables.kof99_type0_t03,
    .type0_t12 = &tables.kof99_type0_t12,
    .type1_t03 = &tables.kof99_type1_t03,
    .type1_t12 = &tables.kof99_type1_t12,
    .address_8_15_xor1 = &tables.kof99_address_8_15_xor1,
    .address_8_15_xor2 = &tables.kof99_address_8_15_xor2,
    .address_16_23_xor1 = &tables.kof99_address_16_23_xor1,
    .address_16_23_xor2 = &tables.kof99_address_16_23_xor2,
    .address_0_7_xor = &tables.kof99_address_0_7_xor,
};

pub const cmc50 = Tables{
    .type0_t03 = &tables.kof2000_type0_t03,
    .type0_t12 = &tables.kof2000_type0_t12,
    .type1_t03 = &tables.kof2000_type1_t03,
    .type1_t12 = &tables.kof2000_type1_t12,
    .address_8_15_xor1 = &tables.kof2000_address_8_15_xor1,
    .address_8_15_xor2 = &tables.kof2000_address_8_15_xor2,
    .address_16_23_xor1 = &tables.kof2000_address_16_23_xor1,
    .address_16_23_xor2 = &tables.kof2000_address_16_23_xor2,
    .address_0_7_xor = &tables.kof2000_address_0_7_xor,
};

fn bitswap16(value: u32, order: [16]u5) u32 {
    var result: u32 = 0;
    for (0..16) |position| {
        const bit = (value >> order[position]) & 1;
        result = result | (bit << @intCast(15 - position));
    }
    return result;
}

fn bitswap24(value: u32, order: [24]u5) u32 {
    var result: u32 = 0;
    for (0..24) |position| {
        const bit = (value >> order[position]) & 1;
        result = result | (bit << @intCast(23 - position));
    }
    return result;
}

fn bitswap8(value: u32, order: [8]u5) u32 {
    var result: u32 = 0;
    for (0..8) |position| {
        const bit = (value >> order[position]) & 1;
        result = result | (bit << @intCast(7 - position));
    }
    return result;
}

fn get16(data: []const u8, index: usize) u32 {
    return @as(u32, data[index * 2]) | (@as(u32, data[index * 2 + 1]) << 8);
}

fn set16(data: []u8, index: usize, value: u32) void {
    data[index * 2] = @intCast(value & 0xFF);
    data[index * 2 + 1] = @intCast((value >> 8) & 0xFF);
}

fn cmc_xor(buffer: []u8, first: usize, second: usize, high: *const [256]u8, low: *const [256]u8, table: *const [256]u8, address_0_7_xor: *const [256]u8, base: u32, invert: bool) void {
    const middle = (base >> 8) & 0xFF;
    const temporary = table[(base & 0xFF) ^ address_0_7_xor[middle]];
    const xor0 = (high[middle] & 0xFE) | (temporary & 0x01);
    const xor1 = (temporary & 0xFE) | (low[middle] & 0x01);
    const c0 = buffer[first];
    const c1 = buffer[second];
    if (invert) {
        buffer[first] = c1 ^ xor0;
        buffer[second] = c0 ^ xor1;
    } else {
        buffer[first] = c0 ^ xor0;
        buffer[second] = c1 ^ xor1;
    }
}

pub fn cmc_decrypt(chip: *const Tables, extra_xor: u32, rom: []u8, buffer: []u8, offset_bytes: usize, block_bytes: usize, size_bytes: usize) void {
    var size = size_bytes;
    if (size > 0x4000000) {
        size = 0x4000000;
    }
    const size_words = size >> 2;
    const block = block_bytes >> 2;
    const offset = offset_bytes >> 2;

    var clamp: usize = 1 << 30;
    for (0..31) |_| {
        if (clamp > size_words) {
            clamp = clamp >> 1;
        }
    }

    for (0..block) |position| {
        const base: u32 = @intCast(position);
        const invert_first = ((base >> 8) & 1) != 0;
        cmc_xor(buffer, position * 4, position * 4 + 3, chip.type0_t03, chip.type0_t12, chip.type1_t03, chip.address_0_7_xor, base, invert_first);
        const high: u32 = @intCast(((position + offset) >> 16) & 0xFFFF);
        const invert_second = ((high ^ chip.address_16_23_xor2[(base >> 8) & 0xFF]) & 1) != 0;
        cmc_xor(buffer, position * 4 + 1, position * 4 + 2, chip.type0_t12, chip.type0_t03, chip.type1_t12, chip.address_0_7_xor, base, invert_second);
    }

    for (0..block) |position| {
        var address: usize = position + offset;
        address = address ^ chip.address_0_7_xor[(address >> 8) & 0xFF];
        address = address ^ (@as(usize, chip.address_16_23_xor2[(address >> 8) & 0xFF]) << 16);
        address = address ^ (@as(usize, chip.address_16_23_xor1[address & 0xFF]) << 16);
        if (position + offset < clamp) {
            address = address & (clamp - 1);
        } else {
            address = clamp + (address & ((clamp >> 1) - 1));
        }
        address = address ^ (@as(usize, chip.address_8_15_xor2[address & 0xFF]) << 8);
        address = address ^ (@as(usize, chip.address_8_15_xor1[(address >> 16) & 0xFF]) << 8);
        address = address ^ extra_xor;
        const target = address * 4;
        if (target + 4 <= rom.len) {
            @memcpy(rom[target .. target + 4], buffer[position * 4 .. position * 4 + 4]);
        }
    }
}

fn xor_data(source: []const u8, address_bits: usize, address_xor: usize) u32 {
    var address: u32 = @as(u32, source[0xF9A0 + address_bits]) | (@as(u32, source[0xF9A0 + address_bits + 1]) << 8);
    address = address ^ ((@as(u32, source[0xF9A0 + address_xor]) << 8) | @as(u32, source[0xF9A0 + address_xor + 1]));
    address = ((address & 0x8000) >> 15) | ((address & 0x7FFF) << 1);
    return source[address];
}

pub fn protection_xor(sound: []const u8) u32 {
    return xor_data(sound, 0x10, 0x04) ^ xor_data(sound, 0x1A, 0x18);
}

pub fn extract_text(sprites: []const u8, output: []u8) void {
    const base = sprites.len - output.len;
    for (0..output.len) |index| {
        const source = (index & ~@as(usize, 0x1F)) + ((index & 7) << 2) + ((~index & 8) >> 2) + ((index & 0x10) >> 4);
        output[index] = sprites[base + source];
    }
}

const m1_blocks = [8][16]u5{
    .{ 15, 14, 10, 7, 1, 2, 3, 8, 0, 12, 11, 13, 6, 9, 5, 4 },
    .{ 7, 1, 8, 11, 15, 9, 2, 3, 5, 13, 4, 14, 10, 0, 6, 12 },
    .{ 8, 6, 14, 3, 10, 7, 15, 1, 4, 0, 2, 5, 13, 11, 12, 9 },
    .{ 2, 8, 15, 9, 3, 4, 11, 7, 13, 6, 0, 10, 1, 12, 14, 5 },
    .{ 1, 13, 6, 15, 14, 3, 8, 10, 9, 4, 7, 12, 5, 2, 0, 11 },
    .{ 11, 15, 3, 4, 7, 0, 9, 2, 6, 14, 12, 1, 8, 5, 10, 13 },
    .{ 10, 5, 13, 8, 6, 15, 1, 14, 11, 9, 3, 0, 12, 7, 4, 2 },
    .{ 9, 3, 7, 0, 2, 12, 4, 11, 14, 10, 5, 8, 15, 13, 1, 6 },
};

fn m1_scramble(address: u32, key: u32) u32 {
    const block = (address >> 16) & 7;
    var aux = address & 0xFFFF;
    aux = aux ^ bitswap16(key, .{ 12, 0, 2, 4, 8, 15, 7, 13, 10, 1, 3, 6, 11, 9, 14, 5 });
    var order: [16]u5 = undefined;
    for (0..16) |position| {
        order[position] = m1_blocks[block][15 - position];
    }
    aux = bitswap16(aux, order);
    aux = aux ^ tables.m1_address_0_7_xor[(aux >> 8) & 0xFF];
    aux = aux ^ (@as(u32, tables.m1_address_8_15_xor[aux & 0xFF]) << 8);
    aux = bitswap16(aux, .{ 7, 15, 14, 6, 5, 13, 12, 4, 11, 3, 10, 2, 9, 1, 8, 0 });
    return (block << 16) | aux;
}

var m1_buffer: [0x80000]u8 = @splat(0);

pub fn decrypt_sound_program(rom: []u8) void {
    var key: u32 = 0;
    for (0..0x10000) |index| {
        key = (key + rom[index]) & 0xFFFF;
    }
    for (0..0x80000) |index| {
        m1_buffer[index] = rom[m1_scramble(@intCast(index), key)];
    }
    @memcpy(rom[0..0x80000], &m1_buffer);
}

pub fn decrypt_kof98(code: []u8, temporary: []u8) void {
    @memset(temporary[0..0x200000], 0);
    for (0..0x100000) |index| {
        var source = index;
        if ((index & 0x0000FC) == 0x000000) source = source ^ 0x000100;
        if ((index & 0x0C0000) != 0x080000) source = source ^ 0x000100;
        if ((index & 0x0C0008) == 0x080008) source = source ^ 0x000100;
        if ((index & 0x0C00FE) == 0x080000) source = source ^ 0x000100;
        if ((index & 0x0C0002) == 0x080002) source = source ^ 0x000100;
        if ((index & 0x100000) == 0x100000) source = source ^ 0x000102;
        if ((index & 0x000002) == 0x000002) source = source ^ 0x100002;
        if ((index & 0x000008) == 0x000008) source = source ^ 0x100002;
        temporary[index] = code[source];
    }
    @memmove(code[0x800..0x200000], temporary[0x800..0x200000]);
    @memmove(code[0x100000..0x500000], code[0x200000..0x600000]);
}

fn bank_descramble(code: []u8, block_words: usize, total_words: usize, order: [24]u5, buffer: []u8) void {
    const base = 0x100000 / 2;
    var start: usize = 0;
    for (0..total_words / block_words + 1) |_| {
        if (start + block_words <= total_words) {
            for (0..block_words) |word| {
                set16(buffer, word, get16(code, base + start + word));
            }
            for (0..block_words) |word| {
                set16(code, base + start + word, get16(buffer, bitswap24(@intCast(word), order)));
            }
        }
        start = start + block_words;
    }
}

fn sma_decrypt(code: []u8, buffer: []u8, data_order: [16]u5, source_base: usize, first_order: [24]u5, block_words: usize, total_words: usize, block_order: [24]u5) void {
    for (0..0x800000 / 2) |index| {
        set16(code, 0x100000 / 2 + index, bitswap16(get16(code, 0x100000 / 2 + index), data_order));
    }
    for (0..0xC0000 / 2) |index| {
        set16(code, index, get16(code, source_base / 2 + bitswap24(@intCast(index), first_order)));
    }
    bank_descramble(code, block_words, total_words, block_order, buffer);
}

pub fn decrypt_kof99(code: []u8, buffer: []u8) void {
    sma_decrypt(code, buffer, .{ 13, 7, 3, 0, 9, 4, 5, 6, 1, 12, 8, 14, 10, 11, 2, 15 }, 0x700000, .{ 23, 22, 21, 20, 19, 18, 11, 6, 14, 17, 16, 5, 8, 10, 12, 0, 4, 3, 2, 7, 9, 15, 13, 1 }, 0x800 / 2, 0x600000 / 2, .{ 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 6, 2, 4, 9, 8, 3, 1, 7, 0, 5 });
}

pub fn decrypt_garou(code: []u8, buffer: []u8) void {
    sma_decrypt(code, buffer, .{ 13, 12, 14, 10, 8, 2, 3, 1, 5, 9, 11, 4, 15, 0, 6, 7 }, 0x710000, .{ 23, 22, 21, 20, 19, 18, 4, 5, 16, 14, 7, 9, 6, 13, 17, 15, 3, 1, 2, 12, 11, 8, 10, 0 }, 0x8000 / 2, 0x800000 / 2, .{ 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 9, 4, 8, 3, 13, 6, 2, 7, 0, 12, 1, 11, 10, 5 });
}

pub fn decrypt_mslug3(code: []u8, buffer: []u8) void {
    sma_decrypt(code, buffer, .{ 4, 11, 14, 3, 1, 13, 0, 7, 2, 8, 12, 15, 10, 9, 5, 6 }, 0x5D0000, .{ 23, 22, 21, 20, 19, 18, 15, 2, 1, 13, 3, 0, 9, 6, 16, 4, 11, 5, 7, 12, 17, 14, 10, 8 }, 0x10000 / 2, 0x800000 / 2, .{ 23, 22, 21, 20, 19, 18, 17, 16, 15, 2, 11, 0, 14, 6, 4, 13, 8, 9, 3, 10, 7, 5, 12, 1 });
}

pub fn decrypt_kof2000(code: []u8, buffer: []u8) void {
    sma_decrypt(code, buffer, .{ 12, 8, 11, 3, 15, 14, 7, 0, 10, 13, 6, 5, 9, 2, 1, 4 }, 0x73A000, .{ 23, 22, 21, 20, 19, 18, 8, 4, 15, 13, 3, 14, 16, 2, 6, 17, 7, 12, 10, 0, 5, 11, 1, 9 }, 0x800 / 2, 0x63A000 / 2, .{ 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 4, 1, 3, 8, 6, 2, 7, 0, 9, 5 });
}

pub fn decrypt_kof2002_program(code: []u8, temporary: []u8) void {
    @memcpy(temporary[0..0x400000], code[0x100000..0x500000]);
    for (0..4) |index| {
        const first = ((((index + 2) & 1) << 2) | ((index + 2) & 2)) << 19;
        const second = ((((index + 1) & 1) << 2) | ((index + 1) & 2)) << 19;
        @memcpy(code[0x100000 + index * 0x100000 ..][0..0x80000], temporary[first..][0..0x80000]);
        @memcpy(code[0x180000 + index * 0x100000 ..][0..0x80000], temporary[0x80000 + second ..][0..0x80000]);
    }
}

pub fn decrypt_mslug5_program(code: []u8, temporary: []u8) void {
    for (0..0x100000) |index| {
        code[index] = code[index] ^ code[0x0FFFE0 + (index & 0x1F)];
    }
    for (0x100000..0x700000) |index| {
        code[index] = code[index] ^ ~code[0x7FFFE0 + (index & 0x1F)];
    }
    for (0..0x600000 / 4) |step| {
        const index = 0x100000 + step * 4;
        var word: u32 = @as(u32, code[index + 1]) | (@as(u32, code[index + 2]) << 8);
        word = bitswap16(word, .{ 15, 14, 13, 12, 10, 11, 8, 9, 6, 7, 4, 5, 3, 2, 1, 0 });
        code[index + 1] = @intCast(word & 0xFF);
        code[index + 2] = @intCast(word >> 8);
    }
    @memcpy(code[0x700000..0x800000], code[0..0x100000]);
    for (0..0x10) |index| {
        const swapped = bitswap8(@intCast(index), .{ 7, 6, 5, 4, 1, 0, 3, 2 }) * 0x10000;
        @memcpy(code[index * 0x10000 ..][0..0x10000], code[0x700000 + swapped ..][0..0x10000]);
    }
    for (0..6) |bank| {
        const base = 0x100000 + bank * 0x100000;
        for (0..0x1000) |step| {
            const j = step * 0x100;
            const k = ((j & 0xF00) ^ 0x700) + (bitswap8(@intCast(j >> 12), .{ 5, 4, 7, 6, 1, 0, 3, 2 }) << 12);
            @memcpy(temporary[j..][0..0x100], code[base + k ..][0..0x100]);
        }
        @memcpy(code[base..][0..0x100000], temporary[0..0x100000]);
    }
}

pub fn decrypt_pcm_swap(adpcm: []u8, size: usize, bit: u5) void {
    const unit: usize = @as(usize, 2) << bit;
    var buffer: [8]u32 = undefined;
    const limit = size / 2 - unit;
    var index: usize = 0;
    for (0..limit / unit + 1) |_| {
        if (index < limit) {
            for (0..unit) |word| {
                buffer[word] = get16(adpcm, index + word);
            }
            for (0..unit) |reverse| {
                const j = unit - 1 - reverse;
                set16(adpcm, index + j, buffer[j ^ (@as(usize, 1) << bit)]);
            }
        }
        index = index + unit;
    }
}

pub fn decrypt_pcm_xor(adpcm: []u8, temporary: []u8, address_offset: usize, address_xor: usize, data_xor: [8]u8) void {
    @memcpy(temporary[0..0x1000000], adpcm[0..0x1000000]);
    for (0..0x1000000) |index| {
        const address = ((index & 0x00FEFFFE) | ((index & 0x00010000) >> 16) | ((index & 1) << 16)) ^ address_offset;
        adpcm[address] = temporary[(index + address_xor) & 0xFFFFFF] ^ data_xor[address & 7];
    }
}
