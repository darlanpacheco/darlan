const std = @import("std");
const memory = @import("memory.zig");
const image = @import("image.zig");

const taps = 48;

fn build_weights(source: usize, target: usize, starts: []usize, counts: []usize, weights: []f32) void {
    const ratio = @as(f32, @floatFromInt(source)) / @as(f32, @floatFromInt(target));
    const support = @max(ratio, 1.0);

    for (0..target) |t| {
        const center = (@as(f32, @floatFromInt(t)) + 0.5) * ratio - 0.5;
        const first_float = @max(@ceil(center - support), 0);
        const last_float = @min(@floor(center + support), @as(f32, @floatFromInt(source - 1)));
        const first: usize = @intFromFloat(first_float);
        const last: usize = @max(@as(usize, @intFromFloat(@max(last_float, first_float))), first);
        const count = @min(last - first + 1, taps);

        var sum: f32 = 0;
        for (0..count) |i| {
            const distance = @abs(@as(f32, @floatFromInt(first + i)) - center);
            const weight = @max(1.0 - distance / support, 0);
            weights[t * taps + i] = weight;
            sum = sum + weight;
        }

        if (sum <= 0) {
            weights[t * taps] = 1;
            sum = 1;
        }
        for (0..count) |i| {
            weights[t * taps + i] = weights[t * taps + i] / sum;
        }

        starts[t] = first;
        counts[t] = count;
    }
}

fn pack(red: f32, green: f32, blue: f32) u32 {
    const r: u32 = @intFromFloat(std.math.clamp(red + 0.5, 0, 255));
    const g: u32 = @intFromFloat(std.math.clamp(green + 0.5, 0, 255));
    const b: u32 = @intFromFloat(std.math.clamp(blue + 0.5, 0, 255));
    return 0xFF000000 | (r << 16) | (g << 8) | b;
}

pub fn resize(source: image.Image, target_width: usize, target_height: usize) []u32 {
    const middle = memory.allocate_pixels(target_width * source.height);
    defer memory.free_pixels(middle);

    const horizontal_weights = memory.allocate_floats(target_width * taps);
    defer memory.free_floats(horizontal_weights);
    const horizontal_ranges = memory.allocate_sizes(target_width * 2);
    defer memory.free_sizes(horizontal_ranges);
    const horizontal_starts = horizontal_ranges[0..target_width];
    const horizontal_counts = horizontal_ranges[target_width..];
    build_weights(source.width, target_width, horizontal_starts, horizontal_counts, horizontal_weights);

    for (0..source.height) |y| {
        const row = source.pixels[y * source.width ..][0..source.width];

        for (0..target_width) |x| {
            var red: f32 = 0;
            var green: f32 = 0;
            var blue: f32 = 0;

            for (0..horizontal_counts[x]) |i| {
                const pixel = row[horizontal_starts[x] + i];
                const weight = horizontal_weights[x * taps + i];
                red = red + weight * @as(f32, @floatFromInt((pixel >> 16) & 255));
                green = green + weight * @as(f32, @floatFromInt((pixel >> 8) & 255));
                blue = blue + weight * @as(f32, @floatFromInt(pixel & 255));
            }

            middle[y * target_width + x] = pack(red, green, blue);
        }
    }

    const output = memory.allocate_pixels(target_width * target_height);

    const vertical_weights = memory.allocate_floats(target_height * taps);
    defer memory.free_floats(vertical_weights);
    const vertical_ranges = memory.allocate_sizes(target_height * 2);
    defer memory.free_sizes(vertical_ranges);
    const vertical_starts = vertical_ranges[0..target_height];
    const vertical_counts = vertical_ranges[target_height..];
    build_weights(source.height, target_height, vertical_starts, vertical_counts, vertical_weights);

    const accumulator = memory.allocate_floats(target_width * 3);
    defer memory.free_floats(accumulator);

    for (0..target_height) |y| {
        @memset(accumulator, 0);

        for (0..vertical_counts[y]) |i| {
            const weight = vertical_weights[y * taps + i];
            const row = middle[(vertical_starts[y] + i) * target_width ..][0..target_width];

            for (0..target_width) |x| {
                const pixel = row[x];
                accumulator[x * 3] = accumulator[x * 3] + weight * @as(f32, @floatFromInt((pixel >> 16) & 255));
                accumulator[x * 3 + 1] = accumulator[x * 3 + 1] + weight * @as(f32, @floatFromInt((pixel >> 8) & 255));
                accumulator[x * 3 + 2] = accumulator[x * 3 + 2] + weight * @as(f32, @floatFromInt(pixel & 255));
            }
        }

        for (0..target_width) |x| {
            output[y * target_width + x] = pack(accumulator[x * 3], accumulator[x * 3 + 1], accumulator[x * 3 + 2]);
        }
    }

    return output;
}
