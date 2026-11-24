const tables = @import("decrypt_tables.zig");

const Optimised = struct {
    input_lookup: [256]u8,
    output: [64]u8,
};

var sboxes_first: [16]Optimised = undefined;
var sboxes_second: [16]Optimised = undefined;

fn bit(value: u32, index: u32) u32 {
    return (value >> @as(u5, @intCast(index))) & 1;
}

fn shift_left(value: u32, count: u32) u32 {
    return value << @as(u5, @intCast(count));
}

fn optimise(output: *[16]Optimised, boxes: *const [16]tables.Box) void {
    for (0..16) |box| {
        for (0..256) |value| {
            var result: u32 = 0;
            for (0..6) |position| {
                const input = boxes[box].inputs[position];
                if (input != -1) {
                    result = result | shift_left(bit(@intCast(value), @intCast(input)), @intCast(position));
                }
            }
            output[box].input_lookup[value] = @intCast(result);
        }
        for (0..64) |value| {
            const mask = boxes[box].table[value];
            var result: u32 = 0;
            if ((mask & 1) != 0) {
                result = result | shift_left(1, boxes[box].outputs[0]);
            }
            if ((mask & 2) != 0) {
                result = result | shift_left(1, boxes[box].outputs[1]);
            }
            output[box].output[value] = @intCast(result);
        }
    }
}

fn substitute(input: u32, boxes: *const [16]Optimised, round: usize, key: u32) u32 {
    var result: u32 = 0;
    for (0..4) |index| {
        const box = &boxes[round * 4 + index];
        const lookup: u32 = box.input_lookup[input];
        const subkey = (key >> @as(u5, @intCast(index * 6))) & 0x3F;
        result = result | box.output[lookup ^ subkey];
    }
    return result;
}

fn expand_key(destination: *[4]u32, source: *const [2]u32, bits: *const [96]u8) void {
    destination.* = .{ 0, 0, 0, 0 };
    for (0..96) |index| {
        const position: u32 = bits[index];
        const value = bit(source[position / 32], position % 32);
        destination[index / 24] = destination[index / 24] | shift_left(value, @intCast(index % 24));
    }
}

fn expand_subkey(subkey: *[2]u32, seed: u32) void {
    subkey.* = .{ 0, 0 };
    for (0..64) |index| {
        subkey[index / 32] = subkey[index / 32] | shift_left(bit(seed, tables.subkey_bits[index]), @intCast(index % 32));
    }
}

fn feistel(value: u32, group_a: *const [8]u8, group_b: *const [8]u8, boxes: *const [16]Optimised, keys: *const [4]u32) u32 {
    var left: u32 = 0;
    var right: u32 = 0;
    for (0..8) |index| {
        left = left | shift_left(bit(value, group_b[index]), @intCast(index));
        right = right | shift_left(bit(value, group_a[index]), @intCast(index));
    }
    left = left ^ substitute(right, boxes, 0, keys[0]);
    right = right ^ substitute(left, boxes, 1, keys[1]);
    left = left ^ substitute(right, boxes, 2, keys[2]);
    right = right ^ substitute(left, boxes, 3, keys[3]);
    var result: u32 = 0;
    for (0..8) |index| {
        result = result | shift_left(bit(left, @intCast(index)), group_a[index]);
        result = result | shift_left(bit(right, @intCast(index)), group_b[index]);
    }
    return result;
}

fn flip(value: u32, source: u32, target: u32) u32 {
    return value ^ shift_left(bit(value, source), target);
}

fn read_word(data: []const u8, index: usize) u32 {
    return (@as(u32, data[index * 2 + 1]) << 8) | data[index * 2];
}

fn write_word(data: []u8, index: usize, value: u32) void {
    data[index * 2 + 1] = @intCast(value >> 8);
    data[index * 2] = @intCast(value & 0xFF);
}

fn decrypt_words(master_key: *const [2]u32, lower: u32, upper: u32, rom: []const u8, code: []u8) usize {
    var length: usize = rom.len;
    if (upper > 0) {
        length = upper * 2;
    }
    if (length > rom.len) {
        length = rom.len;
    }
    optimise(&sboxes_first, &tables.fn1_boxes);
    optimise(&sboxes_second, &tables.fn2_boxes);

    var first: [4]u32 = undefined;
    expand_key(&first, master_key, &tables.expand_first_bits);
    first[0] = flip(first[0], 1, 4);
    first[0] = flip(first[0], 2, 5);
    first[0] = flip(first[0], 8, 11);
    first[1] = flip(first[1], 0, 5);
    first[1] = flip(first[1], 8, 11);
    first[2] = flip(first[2], 1, 5);
    first[2] = flip(first[2], 8, 11);

    const half = length / 2;
    for (0..0x10000) |address| {
        const seed = feistel(@intCast(address), &tables.fn1_group_a, &tables.fn1_group_b, &sboxes_first, &first);
        var subkey: [2]u32 = undefined;
        expand_subkey(&subkey, seed);
        subkey[0] = subkey[0] ^ master_key[0];
        subkey[1] = subkey[1] ^ master_key[1];
        var second: [4]u32 = undefined;
        expand_key(&second, &subkey, &tables.expand_second_bits);
        second[0] = flip(second[0], 0, 5);
        second[0] = flip(second[0], 6, 11);
        second[1] = flip(second[1], 0, 5);
        second[1] = flip(second[1], 1, 4);
        second[2] = flip(second[2], 2, 5);
        second[2] = flip(second[2], 3, 4);
        second[2] = flip(second[2], 7, 11);
        second[3] = flip(second[3], 1, 5);

        if (address < half) {
            const steps = (half - address + 0xFFFF) / 0x10000;
            for (0..steps) |step| {
                const index = address + step * 0x10000;
                const word = read_word(rom, index);
                if (index >= lower and index <= upper) {
                    write_word(code, index, feistel(word, &tables.fn2_group_a, &tables.fn2_group_b, &sboxes_second, &second));
                } else {
                    write_word(code, index, word);
                }
            }
        }
    }
    return length;
}

pub fn decrypt(key: *const [20]u8, rom: []const u8, code: []u8) usize {
    var decoded: [10]u32 = @splat(0);
    for (0..160) |index| {
        const position = (317 - index) % 160;
        if (((key[position / 8] >> @as(u3, @intCast((position ^ 7) % 8))) & 1) != 0) {
            decoded[index / 16] = decoded[index / 16] | (@as(u32, 0x8000) >> @as(u4, @intCast(index % 16)));
        }
    }
    const master_key = [2]u32{ (decoded[0] << 16) | decoded[1], (decoded[2] << 16) | decoded[3] };
    var lower: u32 = 0;
    var upper: u32 = 0xFFFFFF;
    if (decoded[9] == 0xFFFF) {
        lower = 0xFF0000;
    } else {
        upper = (((~decoded[9] & 0x3FF) << 14) | 0x3FFF) + 1;
    }
    return decrypt_words(&master_key, lower / 2, upper / 2, rom, code);
}
