const std = @import("std");
const memory = @import("memory.zig");
const image = @import("image.zig");

const zigzag = [64]u8{
    0,  1,  8,  16, 9,  2,  3,  10,
    17, 24, 32, 25, 18, 11, 4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13, 6,  7,  14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
};

const Huffman = struct {
    fast: [512]u16,
    max_code: [18]i32,
    value_offset: [17]i32,
    values: [256]u8,
};

const Component = struct {
    id: u8,
    h: usize,
    v: usize,
    quant: usize,
    blocks_x: usize,
    blocks_y: usize,
    padded_x: usize,
    padded_y: usize,
    coefficients: []i16,
    plane: []u8,
    dc_table: usize,
    ac_table: usize,
    predictor: i32,
};

var data: []const u8 = &.{};
var position: usize = 0;
var bit_buffer: u32 = 0;
var bit_count: i32 = 0;
var marker: u8 = 0;

var components: [4]Component = undefined;
var component_count: usize = 0;
var width: usize = 0;
var height: usize = 0;
var h_max: usize = 1;
var v_max: usize = 1;
var mcus_x: usize = 0;
var mcus_y: usize = 0;
var quant_tables: [4][64]u16 = undefined;
var dc_tables: [4]Huffman = undefined;
var ac_tables: [4]Huffman = undefined;
var progressive = false;
var restart_interval: usize = 0;
var eob_run: u32 = 0;
var adobe_transform: i32 = -1;
var failed = false;
var cosines: [64]f32 = undefined;

fn fill() void {
    for (0..4) |_| {
        if (bit_count > 24) {
            break;
        }

        var byte: u32 = 0;
        if (position < data.len and marker == 0) {
            byte = data[position];
            position = position + 1;
            if (byte == 0xFF) {
                const next: u8 = if (position < data.len) data[position] else 0xD9;
                if (next == 0) {
                    position = position + 1;
                } else {
                    marker = next;
                    position = position - 1;
                    byte = 0;
                }
            }
        }

        bit_buffer = bit_buffer | (byte << @intCast(24 - bit_count));
        bit_count = bit_count + 8;
    }
}

fn consume(count: i32) void {
    bit_buffer = bit_buffer << @intCast(count);
    bit_count = bit_count - count;
}

fn get_bits(count: i32) u32 {
    if (count == 0) {
        return 0;
    }
    if (bit_count < count) {
        fill();
    }
    const value = bit_buffer >> @intCast(32 - count);
    consume(count);
    return value;
}

fn get_bit() bool {
    return get_bits(1) != 0;
}

fn extend(value: u32, size: i32) i32 {
    if (size == 0) {
        return 0;
    }
    const half: i32 = @as(i32, 1) << @intCast(size - 1);
    const signed: i32 = @intCast(value);
    if (signed < half) {
        return signed - (half << 1) + 1;
    }
    return signed;
}

fn decode_symbol(table: *const Huffman) u32 {
    if (bit_count < 16) {
        fill();
    }

    const entry = table.fast[bit_buffer >> 23];
    if (entry != 0) {
        consume(entry >> 8);
        return entry & 255;
    }

    const code: i32 = @intCast(bit_buffer >> 16);
    for (10..17) |length| {
        const candidate = code >> @intCast(16 - length);
        if (candidate <= table.max_code[length]) {
            consume(@intCast(length));
            return table.values[@intCast(candidate + table.value_offset[length])];
        }
    }

    failed = true;
    return 0;
}

fn build_huffman(table: *Huffman, counts: *const [16]u8, values: []const u8) void {
    @memset(&table.fast, 0);
    @memset(&table.values, 0);
    @memcpy(table.values[0..values.len], values);

    var code: i32 = 0;
    var index: i32 = 0;

    for (1..17) |length| {
        table.value_offset[length] = index - code;

        for (0..counts[length - 1]) |_| {
            if (length <= 9) {
                const first: usize = @as(usize, @intCast(code)) << @intCast(9 - length);
                const span: usize = @as(usize, 1) << @intCast(9 - length);
                for (0..span) |offset| {
                    if (first + offset < 512) {
                        table.fast[first + offset] = @intCast((length << 8) | table.values[@intCast(index)]);
                    }
                }
            }
            code = code + 1;
            index = index + 1;
        }

        table.max_code[length] = if (counts[length - 1] > 0) code - 1 else -1;
        code = code << 1;
    }

    table.max_code[17] = 0x7FFFFFFF;
}

fn find_marker(start: usize) usize {
    var index = start;

    for (0..data.len) |_| {
        if (index + 1 >= data.len) {
            return data.len;
        }
        if (data[index] == 0xFF and data[index + 1] != 0 and data[index + 1] != 0xFF and (data[index + 1] < 0xD0 or data[index + 1] > 0xD7)) {
            return index;
        }
        index = index + 1;
    }

    return data.len;
}

fn restart() void {
    bit_buffer = 0;
    bit_count = 0;

    var index = position;
    if (marker == 0) {
        for (0..data.len) |_| {
            if (index + 1 >= data.len or (data[index] == 0xFF and data[index + 1] >= 0xD0 and data[index + 1] <= 0xD7)) {
                break;
            }
            index = index + 1;
        }
    }

    if (index + 1 < data.len and data[index] == 0xFF and data[index + 1] >= 0xD0 and data[index + 1] <= 0xD7) {
        position = index + 2;
    } else {
        position = index;
    }

    marker = 0;
    eob_run = 0;
    for (0..component_count) |index_component| {
        components[index_component].predictor = 0;
    }
}

fn decode_sequential(component: *Component, block: []i16) void {
    const dc_size = decode_symbol(&dc_tables[component.dc_table]);
    if (dc_size > 16) {
        failed = true;
        return;
    }

    component.predictor = component.predictor + extend(get_bits(@intCast(dc_size)), @intCast(dc_size));
    block[0] = @truncate(component.predictor);

    var k: usize = 1;
    for (0..64) |_| {
        if (k > 63 or failed) {
            break;
        }

        const symbol = decode_symbol(&ac_tables[component.ac_table]);
        const size: i32 = @intCast(symbol & 15);
        const run: usize = symbol >> 4;

        if (size == 0) {
            if (run < 15) {
                break;
            }
            k = k + 16;
            continue;
        }

        k = k + run;
        if (k > 63) {
            failed = true;
            break;
        }

        block[zigzag[k]] = @truncate(extend(get_bits(size), size));
        k = k + 1;
    }
}

fn decode_dc_first(component: *Component, block: []i16, shift: u5) void {
    const size = decode_symbol(&dc_tables[component.dc_table]);
    if (size > 16) {
        failed = true;
        return;
    }

    component.predictor = component.predictor + extend(get_bits(@intCast(size)), @intCast(size));
    block[0] = @truncate(component.predictor << shift);
}

fn decode_dc_refine(block: []i16, shift: u5) void {
    if (get_bit()) {
        block[0] = block[0] | @as(i16, @intCast(@as(u32, 1) << shift));
    }
}

fn decode_ac_first(component: *Component, block: []i16, start: usize, end: usize, shift: u5) void {
    if (eob_run > 0) {
        eob_run = eob_run - 1;
        return;
    }

    var k = start;
    for (0..64) |_| {
        if (k > end or failed) {
            break;
        }

        const symbol = decode_symbol(&ac_tables[component.ac_table]);
        const size: i32 = @intCast(symbol & 15);
        const run: usize = symbol >> 4;

        if (size == 0) {
            if (run < 15) {
                eob_run = (@as(u32, 1) << @intCast(run)) - 1;
                if (run > 0) {
                    eob_run = eob_run + get_bits(@intCast(run));
                }
                break;
            }
            k = k + 16;
            continue;
        }

        k = k + run;
        if (k > 63) {
            failed = true;
            break;
        }

        block[zigzag[k]] = @truncate(extend(get_bits(size), size) << shift);
        k = k + 1;
    }
}

fn refine_coefficient(coefficient: *i16, plus: i16, minus: i16) void {
    if (get_bit()) {
        if (@as(i32, coefficient.*) & @as(i32, plus) == 0) {
            if (coefficient.* >= 0) {
                coefficient.* = coefficient.* + plus;
            } else {
                coefficient.* = coefficient.* + minus;
            }
        }
    }
}

fn decode_ac_refine(component: *Component, block: []i16, start: usize, end: usize, shift: u5) void {
    const plus: i16 = @intCast(@as(u32, 1) << shift);
    const minus: i16 = -plus;

    var k = start;

    if (eob_run == 0) {
        for (0..64) |_| {
            if (k > end or failed) {
                break;
            }

            const symbol = decode_symbol(&ac_tables[component.ac_table]);
            var run: usize = symbol >> 4;
            const size = symbol & 15;
            var value: i16 = 0;

            if (size == 0) {
                if (run < 15) {
                    eob_run = @as(u32, 1) << @intCast(run);
                    if (run > 0) {
                        eob_run = eob_run + get_bits(@intCast(run));
                    }
                    break;
                }
            } else if (size == 1) {
                value = if (get_bit()) plus else minus;
            } else {
                failed = true;
                break;
            }

            for (0..64) |_| {
                if (k > end) {
                    break;
                }

                const coefficient = &block[zigzag[k]];
                if (coefficient.* != 0) {
                    refine_coefficient(coefficient, plus, minus);
                } else {
                    if (run == 0) {
                        break;
                    }
                    run = run - 1;
                }
                k = k + 1;
            }

            if (value != 0 and k <= end) {
                block[zigzag[k]] = value;
            }
            k = k + 1;
        }
    }

    if (eob_run > 0) {
        for (0..64) |_| {
            if (k > end) {
                break;
            }
            const coefficient = &block[zigzag[k]];
            if (coefficient.* != 0) {
                refine_coefficient(coefficient, plus, minus);
            }
            k = k + 1;
        }
        eob_run = eob_run - 1;
    }
}

fn decode_block(component: *Component, block: []i16, start: usize, end: usize, high: u5, low: u5) void {
    if (!progressive) {
        decode_sequential(component, block);
    } else if (start == 0) {
        if (high == 0) {
            decode_dc_first(component, block, low);
        } else {
            decode_dc_refine(block, low);
        }
    } else if (high == 0) {
        decode_ac_first(component, block, start, end, low);
    } else {
        decode_ac_refine(component, block, start, end, low);
    }
}

fn decode_scan(scan: []const usize, start: usize, end: usize, high: u5, low: u5) void {
    bit_buffer = 0;
    bit_count = 0;
    marker = 0;
    eob_run = 0;
    for (0..component_count) |index| {
        components[index].predictor = 0;
    }

    var counter: usize = 0;

    if (scan.len == 1) {
        const component = &components[scan[0]];

        for (0..component.blocks_y) |block_y| {
            for (0..component.blocks_x) |block_x| {
                if (failed) {
                    return;
                }
                if (restart_interval > 0 and counter > 0 and counter % restart_interval == 0) {
                    restart();
                }

                const offset = (block_y * component.padded_x + block_x) * 64;
                decode_block(component, component.coefficients[offset .. offset + 64], start, end, high, low);
                counter = counter + 1;
            }
        }
        return;
    }

    for (0..mcus_y) |mcu_y| {
        for (0..mcus_x) |mcu_x| {
            if (restart_interval > 0 and counter > 0 and counter % restart_interval == 0) {
                restart();
            }

            for (scan) |component_index| {
                const component = &components[component_index];

                for (0..component.v) |v| {
                    for (0..component.h) |h| {
                        if (failed) {
                            return;
                        }
                        const block_x = mcu_x * component.h + h;
                        const block_y = mcu_y * component.v + v;
                        const offset = (block_y * component.padded_x + block_x) * 64;
                        decode_block(component, component.coefficients[offset .. offset + 64], start, end, high, low);
                    }
                }
            }

            counter = counter + 1;
        }
    }
}

fn read_u16(offset: usize) usize {
    return std.mem.readInt(u16, data[offset..][0..2], .big);
}

fn read_tables(segment: []const u8, is_quant: bool) void {
    var index: usize = 0;

    for (0..8) |_| {
        if (index >= segment.len) {
            break;
        }

        const info = segment[index];
        const slot: usize = info & 15;
        index = index + 1;

        if (slot > 3) {
            failed = true;
            return;
        }

        if (is_quant) {
            const wide = (info >> 4) != 0;
            const size: usize = if (wide) 128 else 64;
            if (index + size > segment.len) {
                failed = true;
                return;
            }
            for (0..64) |i| {
                const value: u16 = if (wide) std.mem.readInt(u16, segment[index + i * 2 ..][0..2], .big) else segment[index + i];
                quant_tables[slot][zigzag[i]] = value;
            }
            index = index + size;
        } else {
            if (index + 16 > segment.len) {
                failed = true;
                return;
            }
            const counts = segment[index..][0..16];
            var total: usize = 0;
            for (counts) |count| {
                total = total + count;
            }
            if (total > 256 or index + 16 + total > segment.len) {
                failed = true;
                return;
            }
            const table = if (info >> 4 == 0) &dc_tables[slot] else &ac_tables[slot];
            build_huffman(table, counts, segment[index + 16 .. index + 16 + total]);
            index = index + 16 + total;
        }
    }
}

fn read_frame(segment: []const u8, is_progressive: bool) void {
    if (segment.len < 6 or segment[0] != 8 or component_count != 0) {
        failed = true;
        return;
    }

    progressive = is_progressive;
    height = std.mem.readInt(u16, segment[1..3], .big);
    width = std.mem.readInt(u16, segment[3..5], .big);
    const count: usize = segment[5];

    if (width == 0 or height == 0 or width * height > image.pixels_maximum or (count != 1 and count != 3) or segment.len < 6 + count * 3) {
        failed = true;
        return;
    }

    h_max = 1;
    v_max = 1;

    for (0..count) |i| {
        const h: usize = segment[7 + i * 3] >> 4;
        const v: usize = segment[7 + i * 3] & 15;
        if (h == 0 or v == 0 or h > 4 or v > 4 or segment[8 + i * 3] > 3) {
            failed = true;
            return;
        }
        components[i] = .{
            .id = segment[6 + i * 3],
            .h = h,
            .v = v,
            .quant = segment[8 + i * 3],
            .blocks_x = 0,
            .blocks_y = 0,
            .padded_x = 0,
            .padded_y = 0,
            .coefficients = &.{},
            .plane = &.{},
            .dc_table = 0,
            .ac_table = 0,
            .predictor = 0,
        };
        h_max = @max(h_max, h);
        v_max = @max(v_max, v);
    }

    component_count = count;
    mcus_x = (width + 8 * h_max - 1) / (8 * h_max);
    mcus_y = (height + 8 * v_max - 1) / (8 * v_max);

    for (0..count) |i| {
        const component = &components[i];
        if (h_max % component.h != 0 or v_max % component.v != 0) {
            failed = true;
            return;
        }
        const component_width = (width * component.h + h_max - 1) / h_max;
        const component_height = (height * component.v + v_max - 1) / v_max;
        component.blocks_x = (component_width + 7) / 8;
        component.blocks_y = (component_height + 7) / 8;
        component.padded_x = mcus_x * component.h;
        component.padded_y = mcus_y * component.v;
        component.coefficients = memory.allocate_coefficients(component.padded_x * component.padded_y * 64);
        @memset(component.coefficients, 0);
    }
}

fn read_scan(segment: []const u8) bool {
    if (component_count == 0 or segment.len < 1) {
        return false;
    }

    const count: usize = segment[0];
    if (count < 1 or count > component_count or segment.len < 1 + count * 2 + 3) {
        return false;
    }

    var scan: [4]usize = undefined;
    for (0..count) |i| {
        var found = false;
        for (0..component_count) |j| {
            if (components[j].id == segment[1 + i * 2]) {
                scan[i] = j;
                components[j].dc_table = segment[2 + i * 2] >> 4;
                components[j].ac_table = segment[2 + i * 2] & 15;
                found = true;
            }
        }
        if (!found or components[scan[i]].dc_table > 3 or components[scan[i]].ac_table > 3) {
            return false;
        }
    }

    const start: usize = segment[1 + count * 2];
    const end: usize = segment[2 + count * 2];
    const high: u5 = @intCast(segment[3 + count * 2] >> 4);
    const low: u5 = @intCast(segment[3 + count * 2] & 15);

    if (!progressive) {
        decode_scan(scan[0..count], 0, 63, 0, 0);
    } else {
        if (end > 63 or start > end or (start == 0 and end != 0) or low > 13) {
            return false;
        }
        decode_scan(scan[0..count], start, end, high, low);
    }

    return !failed;
}

fn build_cosines() void {
    for (0..8) |u| {
        for (0..8) |x| {
            const scale: f32 = if (u == 0) 0.35355339059 else 0.5;
            cosines[u * 8 + x] = scale * @cos((2.0 * @as(f32, @floatFromInt(x)) + 1.0) * @as(f32, @floatFromInt(u)) * std.math.pi / 16.0);
        }
    }
}

fn inverse_transform(coefficients: []const i16, quant: *const [64]u16, plane: []u8, stride: usize) void {
    var dequantized: [64]f32 = undefined;
    var middle: [64]f32 = undefined;

    for (0..64) |i| {
        dequantized[i] = @as(f32, @floatFromInt(coefficients[i])) * @as(f32, @floatFromInt(quant[i]));
    }

    for (0..8) |row| {
        for (0..8) |x| {
            var sum: f32 = 0;
            for (0..8) |u| {
                sum = sum + dequantized[row * 8 + u] * cosines[u * 8 + x];
            }
            middle[row * 8 + x] = sum;
        }
    }

    for (0..8) |x| {
        for (0..8) |y| {
            var sum: f32 = 0;
            for (0..8) |v| {
                sum = sum + middle[v * 8 + x] * cosines[v * 8 + y];
            }
            const value = std.math.clamp(sum + 128.5, 0, 255);
            plane[y * stride + x] = @intFromFloat(value);
        }
    }
}

fn release() void {
    for (0..component_count) |i| {
        memory.free_coefficients(components[i].coefficients);
        if (components[i].plane.len > 0) {
            memory.free_bytes(components[i].plane);
        }
    }
    component_count = 0;
}

fn clamp_byte(value: i32) u32 {
    return @intCast(std.math.clamp(value, 0, 255));
}

pub fn decode(content: []const u8) ?image.Image {
    data = content;
    position = 2;
    component_count = 0;
    progressive = false;
    restart_interval = 0;
    adobe_transform = -1;
    failed = false;
    defer release();

    var no_counts: [16]u8 = undefined;
    @memset(&no_counts, 0);
    for (0..4) |i| {
        build_huffman(&dc_tables[i], &no_counts, &.{});
        build_huffman(&ac_tables[i], &no_counts, &.{});
        @memset(&quant_tables[i], 1);
    }

    var scans: usize = 0;

    for (0..65536) |_| {
        position = find_marker(position);
        if (position + 4 > data.len or failed) {
            break;
        }

        const code = data[position + 1];
        position = position + 2;

        if (code == 0xD9) {
            break;
        }
        if (code == 0x01 or (code >= 0xD0 and code <= 0xD8)) {
            continue;
        }

        const length = read_u16(position);
        if (length < 2 or position + length > data.len) {
            break;
        }
        const segment = data[position + 2 .. position + length];
        position = position + length;

        if (code == 0xDB) {
            read_tables(segment, true);
        } else if (code == 0xC4) {
            read_tables(segment, false);
        } else if (code == 0xC0 or code == 0xC1) {
            read_frame(segment, false);
        } else if (code == 0xC2) {
            read_frame(segment, true);
        } else if (code == 0xDD and segment.len >= 2) {
            restart_interval = std.mem.readInt(u16, segment[0..2], .big);
        } else if (code == 0xEE and segment.len >= 12 and std.mem.eql(u8, segment[0..5], "Adobe")) {
            adobe_transform = segment[11];
        } else if (code == 0xDA) {
            if (!read_scan(segment)) {
                break;
            }
            scans = scans + 1;
            position = find_marker(position);
        } else if (code == 0xC3 or (code >= 0xC5 and code <= 0xCF and code != 0xC8 and code != 0xCC)) {
            return null;
        }
    }

    if (scans == 0 or component_count == 0 or failed) {
        return null;
    }

    return build_image();
}

fn build_image() ?image.Image {
    build_cosines();

    for (0..component_count) |i| {
        const component = &components[i];
        const stride = component.padded_x * 8;
        component.plane = memory.allocate_bytes(stride * component.padded_y * 8);

        for (0..component.padded_y) |block_y| {
            for (0..component.padded_x) |block_x| {
                const offset = (block_y * component.padded_x + block_x) * 64;
                inverse_transform(component.coefficients[offset .. offset + 64], &quant_tables[component.quant], component.plane[block_y * 8 * stride + block_x * 8 ..], stride);
            }
        }
    }

    const pixels = memory.allocate_pixels(width * height);
    const x_maps = memory.allocate_sizes(width * component_count);
    defer memory.free_sizes(x_maps);

    for (0..component_count) |i| {
        for (0..width) |x| {
            x_maps[i * width + x] = x * components[i].h / h_max;
        }
    }

    const rgb = component_count == 3 and adobe_transform != 0;

    for (0..height) |y| {
        var rows: [3]usize = undefined;
        for (0..component_count) |i| {
            rows[i] = (y * components[i].v / v_max) * components[i].padded_x * 8;
        }

        for (0..width) |x| {
            const luma: i32 = components[0].plane[rows[0] + x_maps[x]];

            if (component_count == 1) {
                const gray: u32 = @intCast(luma);
                pixels[y * width + x] = 0xFF000000 | (gray << 16) | (gray << 8) | gray;
                continue;
            }

            const second: i32 = components[1].plane[rows[1] + x_maps[width + x]];
            const third: i32 = components[2].plane[rows[2] + x_maps[2 * width + x]];

            if (rgb) {
                const blue_difference = second - 128;
                const red_difference = third - 128;
                const red = clamp_byte(luma + ((red_difference * 91881 + 32768) >> 16));
                const green = clamp_byte(luma - ((blue_difference * 22554 + red_difference * 46802 + 32768) >> 16));
                const blue = clamp_byte(luma + ((blue_difference * 116130 + 32768) >> 16));
                pixels[y * width + x] = 0xFF000000 | (red << 16) | (green << 8) | blue;
            } else {
                pixels[y * width + x] = 0xFF000000 | (@as(u32, @intCast(luma)) << 16) | (@as(u32, @intCast(second)) << 8) | @as(u32, @intCast(third));
            }
        }
    }

    return .{ .pixels = pixels, .width = width, .height = height };
}
