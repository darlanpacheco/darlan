const std = @import("std");
const util = @import("vc_util.zig");

const GOB_SIZE_X_SHIFT = util.GOB_SIZE_X_SHIFT;
const GOB_SIZE_Y_SHIFT = util.GOB_SIZE_Y_SHIFT;
const GOB_SIZE_Z_SHIFT = util.GOB_SIZE_Z_SHIFT;
const GOB_SIZE_SHIFT = util.GOB_SIZE_SHIFT;

pub const SWIZZLE_X_BITS: u32 = 0b100101111;
pub const SWIZZLE_Y_BITS: u32 = 0b011010000;

fn pdep(mask: u32, value: u32) u32 {
    var result: u32 = 0;
    var m = mask;
    var bit: u32 = 1;
    for (0..32) |_| {
        if (m == 0) {
            break;
        }
        if ((value & bit) != 0) {
            result = result | (m & (~m +% 1));
        }
        m = m & (m -% 1);
        bit = bit +% bit;
    }
    return result;
}

fn div_ceil_log2(value: u32, shift: u32) u32 {
    return @intCast((@as(u64, value) + (@as(u64, 1) << @intCast(shift)) - 1) >> @intCast(shift));
}

fn align_up_log2(value: u32, shift: u32) u32 {
    return @intCast(((@as(u64, value) + ((@as(u64, 1) << @intCast(shift)) - 1)) >> @intCast(shift)) << @intCast(shift));
}

fn swizzle_impl(to_linear: bool, bytes_per_pixel: u32, output: []u8, input: []const u8, width: u32, height: u32, depth: u32, block_height: u32, block_depth: u32, stride: u32) void {
    const pitch = width * bytes_per_pixel;
    const gobs_in_x = div_ceil_log2(stride, GOB_SIZE_X_SHIFT);
    const block_size = gobs_in_x << @intCast(GOB_SIZE_SHIFT + block_height + block_depth);
    const slice_size = div_ceil_log2(height, block_height + GOB_SIZE_Y_SHIFT) * block_size;
    const block_height_mask = (@as(u32, 1) << @intCast(block_height)) - 1;
    const block_depth_mask = (@as(u32, 1) << @intCast(block_depth)) - 1;
    const x_shift = GOB_SIZE_SHIFT + block_height + block_depth;
    const swizzled_incr = pdep(SWIZZLE_X_BITS, bytes_per_pixel);
    const bpp: usize = bytes_per_pixel;
    for (0..depth) |slice_index| {
        const slice: u32 = @intCast(slice_index);
        const offset_z = (slice >> @intCast(block_depth)) * slice_size + ((slice & block_depth_mask) << @intCast(GOB_SIZE_SHIFT + block_height));
        for (0..height) |line_index| {
            const line: u32 = @intCast(line_index);
            const swizzled_y = pdep(SWIZZLE_Y_BITS, line);
            const block_y = line >> GOB_SIZE_Y_SHIFT;
            const offset_y = (block_y >> @intCast(block_height)) * block_size + ((block_y & block_height_mask) << GOB_SIZE_SHIFT);
            var swizzled_x: u32 = 0;
            for (0..width) |column_index| {
                const column: u32 = @intCast(column_index);
                const x = column * bytes_per_pixel;
                const offset_x = (x >> GOB_SIZE_X_SHIFT) << @intCast(x_shift);
                const base_swizzled_offset = offset_z + offset_y + offset_x;
                const swizzled_offset: usize = base_swizzled_offset + (swizzled_x | swizzled_y);
                const unswizzled_offset: usize = @as(usize, slice) * pitch * height + @as(usize, line) * pitch + @as(usize, column) * bytes_per_pixel;
                if (to_linear) {
                    @memcpy(output[swizzled_offset .. swizzled_offset + bpp], input[unswizzled_offset .. unswizzled_offset + bpp]);
                } else {
                    @memcpy(output[unswizzled_offset .. unswizzled_offset + bpp], input[swizzled_offset .. swizzled_offset + bpp]);
                }
                swizzled_x = ((swizzled_x | ~SWIZZLE_X_BITS) +% swizzled_incr) & SWIZZLE_X_BITS;
            }
        }
    }
}

fn swizzle_subrect_impl(to_linear: bool, bytes_per_pixel: u32, output: []u8, input: []const u8, width: u32, height: u32, depth: u32, origin_x: u32, origin_y: u32, extent_x: u32, num_lines: u32, block_height: u32, block_depth: u32, pitch_linear: u32) void {
    const pitch = pitch_linear;
    const stride = align_up_log2(width * bytes_per_pixel, GOB_SIZE_X_SHIFT);
    const gobs_in_x = div_ceil_log2(stride, GOB_SIZE_X_SHIFT);
    const block_size = gobs_in_x << @intCast(GOB_SIZE_SHIFT + block_height + block_depth);
    const slice_size = div_ceil_log2(height, block_height + GOB_SIZE_Y_SHIFT) * block_size;
    const block_height_mask = (@as(u32, 1) << @intCast(block_height)) - 1;
    const block_depth_mask = (@as(u32, 1) << @intCast(block_depth)) - 1;
    const x_shift = GOB_SIZE_SHIFT + block_height + block_depth;
    const swizzled_incr = pdep(SWIZZLE_X_BITS, bytes_per_pixel);
    const bpp: usize = bytes_per_pixel;
    var unprocessed_lines = num_lines;
    const extent_y = @min(num_lines, height - origin_y);
    for (0..depth) |slice_index| {
        const slice: u32 = @intCast(slice_index);
        const offset_z = (slice >> @intCast(block_depth)) * slice_size + ((slice & block_depth_mask) << @intCast(GOB_SIZE_SHIFT + block_height));
        const lines_in_y = @min(unprocessed_lines, extent_y);
        for (0..lines_in_y) |line_index| {
            const line: u32 = @intCast(line_index);
            const y = line + origin_y;
            const swizzled_y = pdep(SWIZZLE_Y_BITS, y);
            const block_y = y >> GOB_SIZE_Y_SHIFT;
            const offset_y = (block_y >> @intCast(block_height)) * block_size + ((block_y & block_height_mask) << GOB_SIZE_SHIFT);
            var swizzled_x = pdep(SWIZZLE_X_BITS, origin_x * bytes_per_pixel);
            for (0..extent_x) |column_index| {
                const column: u32 = @intCast(column_index);
                const x = (column + origin_x) * bytes_per_pixel;
                const offset_x = (x >> GOB_SIZE_X_SHIFT) << @intCast(x_shift);
                const base_swizzled_offset = offset_z + offset_y + offset_x;
                const swizzled_offset: usize = base_swizzled_offset + (swizzled_x | swizzled_y);
                const unswizzled_offset: usize = @as(usize, slice) * pitch * height + @as(usize, line) * pitch + @as(usize, column) * bytes_per_pixel;
                if (to_linear) {
                    @memcpy(output[swizzled_offset .. swizzled_offset + bpp], input[unswizzled_offset .. unswizzled_offset + bpp]);
                } else {
                    @memcpy(output[unswizzled_offset .. unswizzled_offset + bpp], input[swizzled_offset .. swizzled_offset + bpp]);
                }
                swizzled_x = ((swizzled_x | ~SWIZZLE_X_BITS) +% swizzled_incr) & SWIZZLE_X_BITS;
            }
        }
        unprocessed_lines = unprocessed_lines - @as(u32, @intCast(lines_in_y));
        if (unprocessed_lines == 0) {
            return;
        }
    }
}

fn valid_bpp(bytes_per_pixel: u32) bool {
    switch (bytes_per_pixel) {
        1, 2, 3, 4, 6, 8, 12, 16 => return true,
        else => return false,
    }
}

fn swizzle(to_linear: bool, output: []u8, input: []const u8, bytes_per_pixel: u32, width: u32, height: u32, depth: u32, block_height: u32, block_depth: u32, stride_alignment: u32) void {
    if (!valid_bpp(bytes_per_pixel)) {
        @panic("bytes per pixel error");
    }
    swizzle_impl(to_linear, bytes_per_pixel, output, input, width, height, depth, block_height, block_depth, stride_alignment);
}

pub fn unswizzle_texture(output: []u8, input: []const u8, bytes_per_pixel_in: u32, width_in: u32, height: u32, depth: u32, block_height: u32, block_depth: u32, stride_alignment: u32) void {
    const stride = align_up_log2(width_in, stride_alignment) * bytes_per_pixel_in;
    const new_bpp = @min(4, @as(u32, @ctz(width_in * bytes_per_pixel_in)));
    const width = (width_in * bytes_per_pixel_in) >> @intCast(new_bpp);
    const bytes_per_pixel = @as(u32, 1) << @intCast(new_bpp);
    swizzle(false, output, input, bytes_per_pixel, width, height, depth, block_height, block_depth, stride);
}

pub fn swizzle_texture(output: []u8, input: []const u8, bytes_per_pixel_in: u32, width_in: u32, height: u32, depth: u32, block_height: u32, block_depth: u32, stride_alignment: u32) void {
    const stride = align_up_log2(width_in, stride_alignment) * bytes_per_pixel_in;
    const new_bpp = @min(4, @as(u32, @ctz(width_in * bytes_per_pixel_in)));
    const width = (width_in * bytes_per_pixel_in) >> @intCast(new_bpp);
    const bytes_per_pixel = @as(u32, 1) << @intCast(new_bpp);
    swizzle(true, output, input, bytes_per_pixel, width, height, depth, block_height, block_depth, stride);
}

pub fn swizzle_subrect(output: []u8, input: []const u8, bytes_per_pixel: u32, width: u32, height: u32, depth: u32, origin_x: u32, origin_y: u32, extent_x: u32, extent_y: u32, block_height: u32, block_depth: u32, pitch_linear: u32) void {
    if (!valid_bpp(bytes_per_pixel)) {
        @panic("bytes per pixel error");
    }
    swizzle_subrect_impl(true, bytes_per_pixel, output, input, width, height, depth, origin_x, origin_y, extent_x, extent_y, block_height, block_depth, pitch_linear);
}

pub fn unswizzle_subrect(output: []u8, input: []const u8, bytes_per_pixel: u32, width: u32, height: u32, depth: u32, origin_x: u32, origin_y: u32, extent_x: u32, extent_y: u32, block_height: u32, block_depth: u32, pitch_linear: u32) void {
    if (!valid_bpp(bytes_per_pixel)) {
        @panic("bytes per pixel error");
    }
    swizzle_subrect_impl(false, bytes_per_pixel, output, input, width, height, depth, origin_x, origin_y, extent_x, extent_y, block_height, block_depth, pitch_linear);
}

pub fn calculate_size(tiled: bool, bytes_per_pixel: u32, width: u32, height: u32, depth: u32, block_height: u32, block_depth: u32) usize {
    if (tiled) {
        const aligned_width = align_up_log2(width * bytes_per_pixel, GOB_SIZE_X_SHIFT);
        const aligned_height = align_up_log2(height, GOB_SIZE_Y_SHIFT + block_height);
        const aligned_depth = align_up_log2(depth, GOB_SIZE_Z_SHIFT + block_depth);
        return @as(usize, aligned_width) * aligned_height * aligned_depth;
    }
    return @as(usize, width) * height * depth * bytes_per_pixel;
}

pub fn get_gob_offset(width: u32, height: u32, dst_x: u32, dst_y: u32, block_height: u32, bytes_per_pixel: u32) u64 {
    _ = height;
    const gobs_in_block = @as(u32, 1) << @intCast(block_height);
    const y_blocks = util.GOB_SIZE_Y << @intCast(block_height);
    const x_per_gob = util.GOB_SIZE_X / bytes_per_pixel;
    const x_blocks = (width + x_per_gob - 1) / x_per_gob;
    const block_size = util.GOB_SIZE * gobs_in_block;
    const stride = block_size * x_blocks;
    const base = (dst_y / y_blocks) * stride + (dst_x / x_per_gob) * block_size;
    const relative_y = dst_y % y_blocks;
    return base + (relative_y / util.GOB_SIZE_Y) * util.GOB_SIZE;
}

test "unswizzle matches existing blocklinear address" {
    const blocklinear = @import("blocklinear.zig");
    const width: u32 = 64;
    const height: u32 = 64;
    const bpp: u32 = 4;
    const block_height: u32 = 4;
    const size = calculate_size(true, bpp, width, height, 1, block_height, 0);
    var swizzled: [64 * 64 * 4 * 4]u8 = undefined;
    for (0..swizzled.len) |i| {
        swizzled[i] = @truncate(i *% 31);
    }
    var linear: [64 * 64 * 4]u8 = undefined;
    unswizzle_texture(&linear, swizzled[0..size], bpp, width, height, 1, block_height, 0, 6);
    for (0..height) |y| {
        for (0..width) |x| {
            const a = blocklinear.address(@intCast(x), @intCast(y), bpp, width * bpp, block_height);
            const expected = swizzled[@intCast(a)];
            if (linear[(y * width + x) * bpp] != expected) {
                @panic("unswizzle mismatch");
            }
        }
    }
}
