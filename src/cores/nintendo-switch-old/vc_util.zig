const std = @import("std");
const types = @import("vc_types.zig");
const surface = @import("vc_surface.zig");
const texture = @import("vc_texture.zig");
const lookup = @import("vc_format_lookup.zig");
const samples = @import("vc_samples.zig");
const compat = @import("vc_compat.zig");
const list = @import("vc_list.zig");
const image_info = @import("vc_image_info.zig");
const image_base = @import("vc_image_base.zig");

const ImageInfo = image_info.ImageInfo;
const ImageBase = image_base.ImageBase;
const PixelFormat = surface.PixelFormat;
const Extent2D = types.Extent2D;
const Extent3D = types.Extent3D;

pub const GOB_SIZE_X: u32 = 64;
pub const GOB_SIZE_Y: u32 = 8;
pub const GOB_SIZE_Z: u32 = 1;
pub const GOB_SIZE: u32 = GOB_SIZE_X * GOB_SIZE_Y * GOB_SIZE_Z;
pub const GOB_SIZE_X_SHIFT: u32 = 6;
pub const GOB_SIZE_Y_SHIFT: u32 = 3;
pub const GOB_SIZE_Z_SHIFT: u32 = 0;
pub const GOB_SIZE_SHIFT: u32 = GOB_SIZE_X_SHIFT + GOB_SIZE_Y_SHIFT + GOB_SIZE_Z_SHIFT;

pub const LevelArray = [types.MAX_MIP_LEVELS]u32;

pub const OverlapResult = struct {
    gpu_addr: u64 = 0,
    cpu_addr: u64 = 0,
    resources: types.SubresourceExtent = .{},
};

pub const LevelInfo = struct {
    size: Extent3D = .{},
    block: Extent3D = .{},
    tile_size: Extent2D = .{},
    bpp_log2: u32 = 0,
    tile_width_spacing: u32 = 0,
    num_levels: u32 = 0,
};

fn div_ceil(value: u32, divisor: u32) u32 {
    return (value + divisor - 1) / divisor;
}

fn div_ceil_log2(value: u32, shift: u32) u32 {
    return @intCast((@as(u64, value) + (@as(u64, 1) << @intCast(shift)) - 1) >> @intCast(shift));
}

fn align_up(value: u32, size: u32) u32 {
    return value + ((size - value % size) % size);
}

fn align_up_log2(value: u32, shift: u32) u32 {
    return @intCast(((@as(u64, value) + ((@as(u64, 1) << @intCast(shift)) - 1)) >> @intCast(shift)) << @intCast(shift));
}

fn adjust_tile_size_shift(shift_in: u32, unit_factor: u32, dimension: u32) u32 {
    if (shift_in == 0) {
        return 0;
    }
    var shift = shift_in;
    var x = unit_factor << @intCast(shift - 1);
    if (x >= dimension) {
        for (0..32) |_| {
            shift = shift - 1;
            if (shift == 0) {
                break;
            }
            x = x >> 1;
            if (x < dimension) {
                break;
            }
        }
    }
    return shift;
}

fn adjust_mip_size(size: u32, level: u32) u32 {
    return @max(size >> @intCast(@min(level, 31)), 1);
}

fn adjust_mip_size_3d(size: Extent3D, level: i32) Extent3D {
    const l: u32 = @intCast(level);
    return .{ .width = adjust_mip_size(size.width, l), .height = adjust_mip_size(size.height, l), .depth = adjust_mip_size(size.depth, l) };
}

fn adjust_samples_size(size: Extent3D, num_samples: u32) Extent3D {
    const log2 = samples.samples_log2(num_samples);
    return .{ .width = size.width >> @intCast(log2[0]), .height = size.height >> @intCast(log2[1]), .depth = size.depth };
}

fn adjust_mip_block_size_axis(gob_extent: u32, num_tiles: u32, block_size_in: u32, level: u32) u32 {
    var block_size = block_size_in;
    for (0..level + 1) |_| {
        for (0..32) |_| {
            if (!(block_size > 0 and num_tiles <= (@as(u32, 1) << @intCast(block_size - 1)) * gob_extent)) {
                break;
            }
            block_size = block_size - 1;
        }
    }
    return block_size;
}

fn adjust_mip_block_size(num_tiles: Extent3D, block_size: Extent3D, level: u32, num_levels: u32) Extent3D {
    return .{
        .width = adjust_mip_block_size_axis(GOB_SIZE_X, num_tiles.width, block_size.width, level),
        .height = adjust_mip_block_size_axis(GOB_SIZE_Y, num_tiles.height, block_size.height, level),
        .depth = if (level == 0 and num_levels == 1) block_size.depth else adjust_mip_block_size_axis(GOB_SIZE_Z, num_tiles.depth, block_size.depth, level),
    };
}

fn adjust_tile_size(size: Extent3D, tile_size: Extent2D) Extent3D {
    return .{ .width = div_ceil(size.width, tile_size.width), .height = div_ceil(size.height, tile_size.height), .depth = size.depth };
}

fn bytes_per_block_log2(bytes_per_block: u32) u32 {
    return @as(u32, @clz(bytes_per_block)) ^ 0x1F;
}

fn num_blocks(size: Extent3D, tile_size: Extent2D) u32 {
    const blocks = adjust_tile_size(size, tile_size);
    return blocks.width * blocks.height * blocks.depth;
}

fn adjust_size(size: u32, level: u32, block_size: u32) u32 {
    return div_ceil(adjust_mip_size(size, level), block_size);
}

fn default_block_size(format: PixelFormat) Extent2D {
    return .{ .width = surface.default_block_width(format), .height = surface.default_block_height(format) };
}

fn num_level_blocks(info: *const LevelInfo, level: u32) Extent3D {
    return .{
        .width = adjust_size(info.size.width, level, info.tile_size.width) << @intCast(info.bpp_log2),
        .height = adjust_size(info.size.height, level, info.tile_size.height),
        .depth = adjust_mip_size(info.size.depth, level),
    };
}

fn tile_shift(info: *const LevelInfo, level: u32) Extent3D {
    if (level == 0 and info.num_levels == 1) {
        return info.block;
    }
    const blocks = num_level_blocks(info, level);
    return .{
        .width = adjust_tile_size_shift(info.block.width, GOB_SIZE_X, blocks.width),
        .height = adjust_tile_size_shift(info.block.height, GOB_SIZE_Y, blocks.height),
        .depth = adjust_tile_size_shift(info.block.depth, GOB_SIZE_Z, blocks.depth),
    };
}

fn gob_size(bpp_log2: u32, block_height: u32, tile_width_spacing: u32) Extent2D {
    return .{ .width = GOB_SIZE_X_SHIFT - bpp_log2 + tile_width_spacing, .height = GOB_SIZE_Y_SHIFT + block_height };
}

fn is_smaller_than_gob_size(num_tiles: Extent3D, gob: Extent2D, block_depth: u32) bool {
    return num_tiles.width <= (@as(u32, 1) << @intCast(gob.width)) or num_tiles.height <= (@as(u32, 1) << @intCast(gob.height)) or num_tiles.depth < (@as(u32, 1) << @intCast(block_depth));
}

fn stride_alignment_gob(num_tiles: Extent3D, block: Extent3D, gob: Extent2D, bpp_log2: u32) u32 {
    if (is_smaller_than_gob_size(num_tiles, gob, block.depth)) {
        return GOB_SIZE_X_SHIFT - bpp_log2;
    }
    return gob.width;
}

pub fn stride_alignment(num_tiles: Extent3D, block: Extent3D, bpp_log2: u32, tile_width_spacing: u32) u32 {
    const gob = gob_size(bpp_log2, block.height, tile_width_spacing);
    return stride_alignment_gob(num_tiles, block, gob, bpp_log2);
}

fn num_gobs(info: *const LevelInfo, level: u32) Extent2D {
    const blocks = num_level_blocks(info, level);
    const gobs = Extent2D{ .width = div_ceil_log2(blocks.width, GOB_SIZE_X_SHIFT), .height = div_ceil_log2(blocks.height, GOB_SIZE_Y_SHIFT) };
    const gob = gob_size(info.bpp_log2, info.block.height, info.tile_width_spacing);
    const is_small = is_smaller_than_gob_size(blocks, gob, info.block.depth);
    const alignment: u32 = if (is_small) 0 else info.tile_width_spacing;
    return .{ .width = align_up_log2(gobs.width, alignment), .height = gobs.height };
}

fn level_tiles(info: *const LevelInfo, level: u32) Extent3D {
    const blocks = num_level_blocks(info, level);
    const shift = tile_shift(info, level);
    const gobs = num_gobs(info, level);
    return .{
        .width = div_ceil_log2(gobs.width, shift.width),
        .height = div_ceil_log2(gobs.height, shift.height),
        .depth = div_ceil_log2(blocks.depth, shift.depth),
    };
}

fn calculate_level_size(info: *const LevelInfo, level: u32) u32 {
    const shift = tile_shift(info, level);
    const tiles = level_tiles(info, level);
    const num_tiles = tiles.width * tiles.height * tiles.depth;
    const total_shift = GOB_SIZE_SHIFT + shift.width + shift.height + shift.depth;
    return num_tiles << @intCast(total_shift);
}

fn calculate_level_sizes(info: *const LevelInfo, num_levels: u32) LevelArray {
    var sizes: LevelArray = @splat(0);
    for (0..num_levels) |level| {
        sizes[level] = calculate_level_size(info, @intCast(level));
    }
    return sizes;
}

fn calculate_level_bytes(sizes: *const LevelArray, num_levels: u32) u32 {
    var total: u32 = 0;
    for (0..num_levels) |level| {
        total = total + sizes[level];
    }
    return total;
}

fn make_level_info_from(format: PixelFormat, size: Extent3D, block: Extent3D, tile_width_spacing: u32, num_levels: u32) LevelInfo {
    return .{
        .size = size,
        .block = block,
        .tile_size = default_block_size(format),
        .bpp_log2 = bytes_per_block_log2(surface.bytes_per_block(format)),
        .tile_width_spacing = tile_width_spacing,
        .num_levels = num_levels,
    };
}

fn make_level_info(info: *const ImageInfo) LevelInfo {
    return make_level_info_from(info.format, info.size, info.block, info.tile_width_spacing, @intCast(info.resources.levels));
}

pub fn calculate_level_offset(format: PixelFormat, size: Extent3D, block: Extent3D, tile_width_spacing: u32, level: u32) u32 {
    const info = make_level_info_from(format, size, block, tile_width_spacing, level);
    var offset: u32 = 0;
    for (0..level) |current_level| {
        offset = offset + calculate_level_size(&info, @intCast(current_level));
    }
    return offset;
}

pub fn align_layer_size(size_bytes: u32, size: Extent3D, block_in: Extent3D, tile_size_y: u32, tile_width_spacing: u32) u32 {
    var block = block_in;
    if (tile_width_spacing > 0) {
        const alignment_log2 = GOB_SIZE_SHIFT + tile_width_spacing + block.height + block.depth;
        return align_up_log2(size_bytes, alignment_log2);
    }
    const aligned_height = align_up(size.height, tile_size_y);
    for (0..32) |_| {
        if (!(block.height != 0 and aligned_height <= (@as(u32, 1) << @intCast(block.height - 1)) * GOB_SIZE_Y)) {
            break;
        }
        block.height = block.height - 1;
    }
    for (0..32) |_| {
        if (!(block.depth != 0 and size.depth <= (@as(u32, 1) << @intCast(block.depth - 1)))) {
            break;
        }
        block.depth = block.depth - 1;
    }
    const block_shift = GOB_SIZE_SHIFT + block.height + block.depth;
    const blocks_count = size_bytes >> @intCast(block_shift);
    if (size_bytes != blocks_count << @intCast(block_shift)) {
        return (blocks_count + 1) << @intCast(block_shift);
    }
    return size_bytes;
}

fn extent3d_eql(a: Extent3D, b: Extent3D) bool {
    return a.width == b.width and a.height == b.height and a.depth == b.depth;
}

pub const ResolveResult = struct { valid: bool = false, resources: types.SubresourceExtent = .{} };

fn resolve_overlap_equal_address(new_info: *const ImageInfo, overlap: *const ImageBase, strict_size: bool) ResolveResult {
    const info = &overlap.info;
    if (!is_block_linear_size_compatible(new_info, info, 0, 0, strict_size)) {
        return .{};
    }
    if (!extent3d_eql(new_info.block, info.block)) {
        return .{};
    }
    return .{ .valid = true, .resources = .{ .levels = @max(new_info.resources.levels, info.resources.levels), .layers = @max(new_info.resources.layers, info.resources.layers) } };
}

fn resolve_overlap_right_address_3d(new_info: *const ImageInfo, gpu_addr: u64, overlap: *const ImageBase, strict_size: bool) ResolveResult {
    var offsets = calculate_slice_offsets(new_info);
    defer offsets.deinit();
    const diff: u32 = @truncate(overlap.gpu_addr -% gpu_addr);
    var found: usize = offsets.len;
    for (0..offsets.len) |i| {
        if (offsets.items[i] == diff) {
            found = i;
            break;
        }
    }
    if (found == offsets.len) {
        return .{};
    }
    var subresources = calculate_slice_subresources(new_info);
    defer subresources.deinit();
    const base = subresources.items[found];
    const info = &overlap.info;
    if (!is_block_linear_size_compatible(new_info, info, @intCast(base.level), 0, strict_size)) {
        return .{};
    }
    const mip_depth = adjust_mip_size(new_info.size.depth, @intCast(base.level));
    if (mip_depth < info.size.depth + @as(u32, @intCast(base.layer))) {
        return .{};
    }
    if (!extent3d_eql(mip_block_size(new_info, @intCast(base.level)), info.block)) {
        return .{};
    }
    return .{ .valid = true, .resources = .{ .levels = @max(new_info.resources.levels, info.resources.levels + base.level), .layers = 1 } };
}

fn resolve_overlap_right_address_2d(new_info: *const ImageInfo, gpu_addr: u64, overlap: *const ImageBase, strict_size: bool) ResolveResult {
    const layer_stride: u64 = new_info.layer_stride;
    const new_size = layer_stride * @as(u64, @intCast(new_info.resources.layers));
    const diff = overlap.gpu_addr -% gpu_addr;
    if (diff > new_size) {
        return .{};
    }
    const base_layer: i32 = @intCast(diff / layer_stride);
    const mip_offset: u32 = @intCast(diff % layer_stride);
    const offsets = calculate_mip_level_offsets(new_info);
    var found: i32 = -1;
    for (0..@as(usize, @intCast(new_info.resources.levels))) |i| {
        if (offsets[i] == mip_offset) {
            found = @intCast(i);
            break;
        }
    }
    if (found < 0) {
        return .{};
    }
    const base = types.SubresourceBase{ .level = found, .layer = base_layer };
    const info = &overlap.info;
    if (!is_block_linear_size_compatible(new_info, info, @intCast(base.level), 0, strict_size)) {
        return .{};
    }
    if (!extent3d_eql(mip_block_size(new_info, @intCast(base.level)), info.block)) {
        return .{};
    }
    return .{ .valid = true, .resources = .{ .levels = @max(new_info.resources.levels, info.resources.levels + base.level), .layers = @max(new_info.resources.layers, info.resources.layers + base.layer) } };
}

pub const OptionalOverlap = struct { valid: bool = false, value: OverlapResult = .{} };

fn resolve_overlap_right_address(new_info: *const ImageInfo, gpu_addr: u64, cpu_addr: u64, overlap: *const ImageBase, strict_size: bool) OptionalOverlap {
    const resources = if (new_info.type != .e3d) resolve_overlap_right_address_2d(new_info, gpu_addr, overlap, strict_size) else resolve_overlap_right_address_3d(new_info, gpu_addr, overlap, strict_size);
    if (!resources.valid) {
        return .{};
    }
    return .{ .valid = true, .value = .{ .gpu_addr = gpu_addr, .cpu_addr = cpu_addr, .resources = resources.resources } };
}

fn resolve_overlap_left_address(new_info: *const ImageInfo, gpu_addr: u64, overlap: *const ImageBase, strict_size: bool) OptionalOverlap {
    const base = overlap.try_find_base(gpu_addr);
    if (!base.valid) {
        return .{};
    }
    const info = &overlap.info;
    if (!is_block_linear_size_compatible(new_info, info, @intCast(base.value.level), 0, strict_size)) {
        return .{};
    }
    if (!extent3d_eql(new_info.block, mip_block_size(info, @intCast(base.value.level)))) {
        return .{};
    }
    const resources = new_info.resources;
    var layers: i32 = 0;
    if (info.type == .e3d) {
        const mip_depth = adjust_mip_size(info.size.depth, @intCast(base.value.level));
        if (mip_depth < new_info.size.depth + @as(u32, @intCast(base.value.layer))) {
            return .{};
        }
        layers = 1;
    } else {
        layers = @max(resources.layers, info.resources.layers + base.value.layer);
    }
    return .{ .valid = true, .value = .{ .gpu_addr = overlap.gpu_addr, .cpu_addr = overlap.cpu_addr, .resources = .{ .levels = @max(resources.levels + base.value.level, info.resources.levels), .layers = layers } } };
}

fn pitch_linear_aligned_size(info: *const ImageInfo) Extent2D {
    const stride_alignment_bytes: u32 = 32;
    const tiles = Extent2D{ .width = div_ceil(info.size.width, surface.default_block_width(info.format)), .height = div_ceil(info.size.height, surface.default_block_height(info.format)) };
    const width_alignment = stride_alignment_bytes / surface.bytes_per_block(info.format);
    return .{ .width = align_up(tiles.width, width_alignment), .height = tiles.height };
}

fn block_linear_aligned_size(info: *const ImageInfo, level: u32) Extent3D {
    const size = adjust_mip_size_3d(info.size, @intCast(level));
    const tiles = Extent3D{ .width = div_ceil(size.width, surface.default_block_width(info.format)), .height = div_ceil(size.height, surface.default_block_height(info.format)), .depth = size.depth };
    const bpp_log2 = bytes_per_block_log2(surface.bytes_per_block(info.format));
    const alignment = stride_alignment(tiles, info.block, bpp_log2, info.tile_width_spacing);
    const mip_block = adjust_mip_block_size(tiles, info.block, 0, @intCast(info.resources.levels));
    return .{
        .width = align_up_log2(tiles.width, alignment),
        .height = align_up_log2(tiles.height, GOB_SIZE_Y_SHIFT + mip_block.height),
        .depth = align_up_log2(tiles.depth, GOB_SIZE_Z_SHIFT + mip_block.depth),
    };
}

fn num_blocks_per_layer(info: *const ImageInfo, tile_size: Extent2D) u32 {
    var total: u32 = 0;
    for (0..@as(usize, @intCast(info.resources.levels))) |level| {
        const level_mip_size = adjust_mip_size_3d(info.size, @intCast(level));
        total = total + num_blocks(level_mip_size, tile_size);
    }
    return total;
}

fn num_slices(info: *const ImageInfo) u32 {
    var total: u32 = 0;
    for (0..@as(usize, @intCast(info.resources.levels))) |level| {
        total = total + adjust_mip_size(info.size.depth, @intCast(level));
    }
    return total;
}

pub fn calculate_guest_size_in_bytes(info: *const ImageInfo) u32 {
    if (info.type == .buffer) {
        return info.size.width * surface.bytes_per_block(info.format);
    }
    if (info.type == .linear) {
        return info.pitch * div_ceil(info.size.height, surface.default_block_height(info.format));
    }
    if (info.resources.layers > 1) {
        return info.layer_stride * @as(u32, @intCast(info.resources.layers));
    }
    return calculate_layer_size(info);
}

pub fn calculate_unswizzled_size_bytes(info: *const ImageInfo) u32 {
    if (info.type == .buffer) {
        return info.size.width * surface.bytes_per_block(info.format);
    }
    if (info.type == .linear) {
        return info.pitch * div_ceil(info.size.height, surface.default_block_height(info.format));
    }
    const tile_size = default_block_size(info.format);
    return num_blocks_per_layer(info, tile_size) * @as(u32, @intCast(info.resources.layers)) * surface.bytes_per_block(info.format);
}

pub fn converted_bytes_per_block(format: PixelFormat) u32 {
    switch (format) {
        .BC4_SNORM, .BC4_UNORM => return 1,
        .BC5_SNORM, .BC5_UNORM => return 2,
        .BC6H_SFLOAT, .BC6H_UFLOAT => return 8,
        else => return 4,
    }
}

pub fn calculate_converted_size_bytes(info: *const ImageInfo) u32 {
    if (info.type == .buffer) {
        return info.size.width * surface.bytes_per_block(info.format);
    }
    const tile_size = Extent2D{ .width = 1, .height = 1 };
    return num_blocks_per_layer(info, tile_size) * @as(u32, @intCast(info.resources.layers)) * converted_bytes_per_block(info.format);
}

pub fn calculate_layer_stride(info: *const ImageInfo) u32 {
    const layer_size = calculate_layer_size(info);
    return align_layer_size(layer_size, info.size, info.block, surface.default_block_height(info.format), info.tile_width_spacing);
}

pub fn calculate_layer_size(info: *const ImageInfo) u32 {
    return calculate_level_offset(info.format, info.size, info.block, info.tile_width_spacing, @intCast(info.resources.levels));
}

pub fn calculate_mip_level_offsets(info: *const ImageInfo) LevelArray {
    var offsets: LevelArray = @splat(0);
    if (info.type == .linear) {
        return offsets;
    }
    if (info.resources.levels > types.MAX_MIP_LEVELS) {
        return offsets;
    }
    const level_info = make_level_info(info);
    var offset: u32 = 0;
    for (0..@as(usize, @intCast(info.resources.levels))) |level| {
        offsets[level] = offset;
        offset = offset + calculate_level_size(&level_info, @intCast(level));
    }
    return offsets;
}

pub fn calculate_mip_level_sizes(info: *const ImageInfo) LevelArray {
    const level_info = make_level_info(info);
    return calculate_level_sizes(&level_info, @intCast(info.resources.levels));
}

pub fn calculate_slice_offsets(info: *const ImageInfo) list.List(u32) {
    var offsets: list.List(u32) = .{};
    const level_info = make_level_info(info);
    var mip_offset: u32 = 0;
    for (0..@as(usize, @intCast(info.resources.levels))) |level_index| {
        const level: u32 = @intCast(level_index);
        const shift = tile_shift(&level_info, level);
        const tiles = level_tiles(&level_info, level);
        const gob_shift = shift.height + GOB_SIZE_SHIFT;
        const slice_size = (tiles.width * tiles.height) << @intCast(gob_shift);
        const z_mask = (@as(u32, 1) << @intCast(shift.depth)) - 1;
        const depth = adjust_mip_size(info.size.depth, level);
        for (0..depth) |slice_index| {
            const slice: u32 = @intCast(slice_index);
            const z_low = slice & z_mask;
            const z_high = slice & ~z_mask;
            offsets.push(mip_offset + (z_low << @intCast(gob_shift)) + (z_high * slice_size));
        }
        mip_offset = mip_offset + calculate_level_size(&level_info, level);
    }
    return offsets;
}

pub fn calculate_slice_subresources(info: *const ImageInfo) list.List(types.SubresourceBase) {
    var subresources: list.List(types.SubresourceBase) = .{};
    for (0..@as(usize, @intCast(info.resources.levels))) |level| {
        const depth = adjust_mip_size(info.size.depth, @intCast(level));
        for (0..depth) |slice| {
            subresources.push(.{ .level = @intCast(level), .layer = @intCast(slice) });
        }
    }
    return subresources;
}

pub fn calculate_level_stride_alignment(info: *const ImageInfo, level: u32) u32 {
    const tile_size = default_block_size(info.format);
    const level_size = adjust_mip_size_3d(info.size, @intCast(level));
    const tiles = adjust_tile_size(level_size, tile_size);
    const block = adjust_mip_block_size(tiles, info.block, level, @intCast(info.resources.levels));
    const bpp_log2 = bytes_per_block_log2(surface.bytes_per_block(info.format));
    return stride_alignment(tiles, block, bpp_log2, info.tile_width_spacing);
}

pub fn render_target_image_view_type(info: *const ImageInfo) types.ImageViewType {
    switch (info.type) {
        .e2d => return if (info.resources.layers > 1) .e2d_array else .e2d,
        .e3d => return .e2d_array,
        .linear => return .e2d,
        else => return .e1d,
    }
}

pub fn mip_size(size: Extent3D, level: u32) Extent3D {
    return adjust_mip_size_3d(size, @intCast(level));
}

pub fn mip_block_size(info: *const ImageInfo, level: u32) Extent3D {
    const level_info = make_level_info(info);
    const tile_size = default_block_size(info.format);
    const level_size = adjust_mip_size_3d(info.size, @intCast(level));
    const tiles = adjust_tile_size(level_size, tile_size);
    return adjust_mip_block_size(tiles, level_info.block, level, level_info.num_levels);
}

pub fn mip_block_size_for_tiles(info: *const ImageInfo, level: u32, num_tiles: Extent3D) Extent3D {
    return adjust_mip_block_size(num_tiles, info.block, level, @intCast(info.resources.levels));
}

pub fn is_block_linear_size_compatible(lhs: *const ImageInfo, rhs: *const ImageInfo, lhs_level: u32, rhs_level: u32, strict_size: bool) bool {
    if (strict_size) {
        const lhs_size = adjust_mip_size_3d(lhs.size, @intCast(lhs_level));
        const rhs_size = adjust_mip_size_3d(rhs.size, @intCast(rhs_level));
        return lhs_size.width == rhs_size.width and lhs_size.height == rhs_size.height;
    }
    const lhs_size = block_linear_aligned_size(lhs, lhs_level);
    const rhs_size = block_linear_aligned_size(rhs, rhs_level);
    return lhs_size.width == rhs_size.width and lhs_size.height == rhs_size.height;
}

pub fn is_block_linear_size_compatible_bpp_relaxed(lhs: *const ImageInfo, rhs: *const ImageInfo, lhs_level: u32, rhs_level: u32) bool {
    const lhs_bpp = surface.bytes_per_block(lhs.format);
    const rhs_bpp = surface.bytes_per_block(rhs.format);
    const lhs_size = adjust_mip_size_3d(lhs.size, @intCast(lhs_level));
    const rhs_size = adjust_mip_size_3d(rhs.size, @intCast(rhs_level));
    return align_up_log2(lhs_size.width * lhs_bpp, GOB_SIZE_X_SHIFT) == align_up_log2(rhs_size.width * rhs_bpp, GOB_SIZE_X_SHIFT) and align_up_log2(lhs_size.height, GOB_SIZE_Y_SHIFT) == align_up_log2(rhs_size.height, GOB_SIZE_Y_SHIFT);
}

pub fn is_pitch_linear_same_size(lhs: *const ImageInfo, rhs: *const ImageInfo, strict_size: bool) bool {
    if (strict_size) {
        return lhs.size.width == rhs.size.width and lhs.size.height == rhs.size.height;
    }
    const lhs_size = pitch_linear_aligned_size(lhs);
    const rhs_size = pitch_linear_aligned_size(rhs);
    return lhs_size.width == rhs_size.width and lhs_size.height == rhs_size.height;
}

pub fn is_layer_stride_compatible(lhs: *const ImageInfo, rhs: *const ImageInfo) bool {
    if (lhs.layer_stride == 0) {
        return true;
    }
    if (rhs.layer_stride == 0) {
        return true;
    }
    if (lhs.layer_stride == rhs.layer_stride) {
        return true;
    }
    if (lhs.maybe_unaligned_layer_stride == rhs.maybe_unaligned_layer_stride) {
        return true;
    }
    return false;
}

pub fn resolve_overlap(new_info: *const ImageInfo, gpu_addr: u64, cpu_addr: u64, overlap: *const ImageBase, strict_size: bool, broken_views: bool, native_bgr: bool) OptionalOverlap {
    if (!is_layer_stride_compatible(new_info, &overlap.info)) {
        return .{};
    }
    if (!compat.is_view_compatible(overlap.info.format, new_info.format, broken_views, native_bgr)) {
        return .{};
    }
    if (gpu_addr == overlap.gpu_addr) {
        const solution = resolve_overlap_equal_address(new_info, overlap, strict_size);
        if (!solution.valid) {
            return .{};
        }
        return .{ .valid = true, .value = .{ .gpu_addr = gpu_addr, .cpu_addr = cpu_addr, .resources = solution.resources } };
    }
    if (overlap.gpu_addr > gpu_addr) {
        return resolve_overlap_right_address(new_info, gpu_addr, cpu_addr, overlap, strict_size);
    }
    return resolve_overlap_left_address(new_info, gpu_addr, overlap, strict_size);
}

pub const OptionalBase = struct { valid: bool = false, value: types.SubresourceBase = .{} };

pub fn find_subresource(candidate: *const ImageInfo, image: *const ImageBase, candidate_addr: u64, options: u32, broken_views: bool, native_bgr: bool) OptionalBase {
    const base = image.try_find_base(candidate_addr);
    if (!base.valid) {
        return .{};
    }
    const existing = &image.info;
    if ((options & types.RELAXED_FORMAT) != 0) {
        if (surface.bytes_per_block(existing.format) != surface.bytes_per_block(candidate.format)) {
            return .{};
        }
    } else if (!compat.is_view_compatible(existing.format, candidate.format, broken_views, native_bgr)) {
        return .{};
    }
    if (!is_layer_stride_compatible(existing, candidate)) {
        return .{};
    }
    if (existing.type != candidate.type) {
        return .{};
    }
    if ((options & types.RELAXED_SAMPLES) == 0 and existing.num_samples != candidate.num_samples) {
        return .{};
    }
    if (existing.resources.levels < candidate.resources.levels + base.value.level) {
        return .{};
    }
    if (existing.type == .e3d) {
        const mip_depth = adjust_mip_size(existing.size.depth, @intCast(base.value.level));
        if (mip_depth < candidate.size.depth + @as(u32, @intCast(base.value.layer))) {
            return .{};
        }
    } else if (existing.resources.layers < candidate.resources.layers + base.value.layer) {
        return .{};
    }
    const strict_size = (options & types.RELAXED_SIZE) == 0;
    if (!is_block_linear_size_compatible(existing, candidate, @intCast(base.value.level), 0, strict_size)) {
        return .{};
    }
    return base;
}

pub fn is_subresource(candidate: *const ImageInfo, image: *const ImageBase, candidate_addr: u64, options: u32, broken_views: bool, native_bgr: bool) bool {
    return find_subresource(candidate, image, candidate_addr, options, broken_views, native_bgr).valid;
}

pub fn is_sub_copy(candidate: *const ImageInfo, image: *const ImageBase, candidate_addr: u64) bool {
    const base = image.try_find_base(candidate_addr);
    if (!base.valid) {
        return false;
    }
    const existing = &image.info;
    if (existing.resources.levels < candidate.resources.levels + base.value.level) {
        return false;
    }
    if (existing.type == .e3d) {
        const mip_depth = adjust_mip_size(existing.size.depth, @intCast(base.value.level));
        if (mip_depth < candidate.size.depth + @as(u32, @intCast(base.value.layer))) {
            return false;
        }
    } else if (existing.resources.layers < candidate.resources.layers + base.value.layer) {
        return false;
    }
    if (!is_block_linear_size_compatible_bpp_relaxed(existing, candidate, @intCast(base.value.level), 0)) {
        return false;
    }
    return true;
}

pub fn deduce_blit_images(dst_info: *ImageInfo, src_info: *ImageInfo, dst: ?*const ImageBase, src: ?*const ImageBase) void {
    const original_dst_format = dst_info.format;
    if (src) |s| {
        if (surface.get_format_type(s.info.format) != .color_texture) {
            src_info.format = s.info.format;
        }
    }
    if (dst) |d| {
        if (surface.get_format_type(d.info.format) != .color_texture) {
            dst_info.format = d.info.format;
        }
    }
    if (src) |s| {
        if (surface.get_format_type(s.info.format) != .color_texture) {
            dst_info.format = s.info.format;
        }
    }
    if (dst) |d| {
        if (surface.get_format_type(d.info.format) != .color_texture) {
            if (src) |s| {
                if (surface.get_format_type(s.info.format) == .color_texture) {
                    dst_info.format = original_dst_format;
                }
            } else {
                src_info.format = d.info.format;
            }
        }
    }
}

pub fn map_size_bytes(image: *const ImageBase) u32 {
    if ((image.flags & image_base.FLAG_ACCELERATED_UPLOAD) != 0) {
        return image.guest_size_bytes;
    } else if ((image.flags & image_base.FLAG_CONVERTED) != 0) {
        return image.converted_size_bytes;
    }
    return image.unswizzled_size_bytes;
}

pub fn make_shrink_image_copies(dst: *const ImageInfo, src: *const ImageInfo, base: types.SubresourceBase, up_scale: u32, down_shift: u32) list.List(types.ImageCopy) {
    var copies: list.List(types.ImageCopy) = .{};
    const is_dst_3d = dst.type == .e3d;
    const both_2d = src.type == .e2d and dst.type == .e2d;
    for (0..@as(usize, @intCast(src.resources.levels))) |level_index| {
        const level: i32 = @intCast(level_index);
        var copy = types.ImageCopy{};
        copy.src_subresource = .{ .base_level = level, .base_layer = 0, .num_layers = src.resources.layers };
        copy.dst_subresource = .{ .base_level = base.level + level, .base_layer = if (is_dst_3d) 0 else base.layer, .num_layers = if (is_dst_3d) 1 else src.resources.layers };
        copy.src_offset = .{ .x = 0, .y = 0, .z = 0 };
        copy.dst_offset = .{ .x = 0, .y = 0, .z = if (is_dst_3d) base.layer else 0 };
        const level_size = adjust_mip_size_3d(dst.size, base.level + level);
        copy.extent = adjust_samples_size(level_size, dst.num_samples);
        if (is_dst_3d) {
            copy.extent.depth = src.size.depth;
        }
        copy.extent.width = @max((copy.extent.width * up_scale) >> @intCast(down_shift), 1);
        if (both_2d) {
            copy.extent.height = @max((copy.extent.height * up_scale) >> @intCast(down_shift), 1);
        }
        copies.push(copy);
    }
    return copies;
}

pub fn make_reinterpret_image_copies(src: *const ImageInfo, up_scale: u32, down_shift: u32) list.List(types.ImageCopy) {
    var copies: list.List(types.ImageCopy) = .{};
    const is_3d = src.type == .e3d;
    for (0..@as(usize, @intCast(src.resources.levels))) |level_index| {
        const level: i32 = @intCast(level_index);
        var copy = types.ImageCopy{};
        copy.src_subresource = .{ .base_level = level, .base_layer = 0, .num_layers = src.resources.layers };
        copy.dst_subresource = .{ .base_level = level, .base_layer = 0, .num_layers = src.resources.layers };
        const level_size = adjust_mip_size_3d(src.size, level);
        copy.extent = adjust_samples_size(level_size, src.num_samples);
        if (is_3d) {
            copy.extent.depth = src.size.depth;
        }
        copy.extent.width = @max((copy.extent.width * up_scale) >> @intCast(down_shift), 1);
        copy.extent.height = @max((copy.extent.height * up_scale) >> @intCast(down_shift), 1);
        copies.push(copy);
    }
    return copies;
}

pub fn full_download_copies(info: *const ImageInfo) list.List(types.BufferImageCopy) {
    var copies: list.List(types.BufferImageCopy) = .{};
    const size = info.size;
    const bytes_per_block = surface.bytes_per_block(info.format);
    if (info.type == .linear) {
        copies.push(.{
            .buffer_offset = 0,
            .buffer_size = @as(usize, info.pitch) * size.height,
            .buffer_row_length = info.pitch / bytes_per_block,
            .buffer_image_height = size.height,
            .image_subresource = .{ .base_level = 0, .base_layer = 0, .num_layers = 1 },
            .image_offset = .{},
            .image_extent = size,
        });
        return copies;
    }
    const num_layers: u32 = @intCast(info.resources.layers);
    const tile_size = default_block_size(info.format);
    var host_offset: u32 = 0;
    for (0..@as(usize, @intCast(info.resources.levels))) |level_index| {
        const level: i32 = @intCast(level_index);
        const level_size = adjust_mip_size_3d(size, level);
        const blocks_per_layer = num_blocks(level_size, tile_size);
        const host_bytes_per_level = blocks_per_layer * bytes_per_block * num_layers;
        copies.push(.{
            .buffer_offset = host_offset,
            .buffer_size = host_bytes_per_level,
            .buffer_row_length = level_size.width,
            .buffer_image_height = level_size.height,
            .image_subresource = .{ .base_level = level, .base_layer = 0, .num_layers = info.resources.layers },
            .image_offset = .{},
            .image_extent = level_size,
        });
        host_offset = host_offset + host_bytes_per_level;
    }
    return copies;
}

pub fn full_upload_swizzles(info: *const ImageInfo) list.List(types.SwizzleParameters) {
    var params: list.List(types.SwizzleParameters) = .{};
    const tile_size = default_block_size(info.format);
    if (info.type == .linear) {
        params.push(.{ .num_tiles = adjust_tile_size(info.size, tile_size), .block = .{}, .buffer_offset = 0, .level = 0 });
        return params;
    }
    const level_info = make_level_info(info);
    var guest_offset: u32 = 0;
    for (0..@as(usize, @intCast(info.resources.levels))) |level_index| {
        const level: u32 = @intCast(level_index);
        const level_size = adjust_mip_size_3d(info.size, @intCast(level));
        const tiles = adjust_tile_size(level_size, tile_size);
        const block = adjust_mip_block_size(tiles, level_info.block, level, level_info.num_levels);
        params.push(.{ .num_tiles = tiles, .block = block, .buffer_offset = guest_offset, .level = @intCast(level) });
        guest_offset = guest_offset + calculate_level_size(&level_info, level);
    }
    return params;
}

test "level sizes match Eden static asserts" {
    const a = LevelInfo{ .size = .{ .width = 1920, .height = 1080, .depth = 1 }, .block = .{ .width = 0, .height = 2, .depth = 0 }, .tile_size = .{ .width = 1, .height = 1 }, .bpp_log2 = 2, .tile_width_spacing = 0, .num_levels = 1 };
    try std.testing.expectEqual(@as(u32, 0x7f8000), calculate_level_size(&a, 0));
    const b = LevelInfo{ .size = .{ .width = 32, .height = 32, .depth = 1 }, .block = .{ .width = 0, .height = 0, .depth = 4 }, .tile_size = .{ .width = 1, .height = 1 }, .bpp_log2 = 4, .tile_width_spacing = 0, .num_levels = 1 };
    try std.testing.expectEqual(@as(u32, 0x40000), calculate_level_size(&b, 0));
    const c = LevelInfo{ .size = .{ .width = 128, .height = 8, .depth = 1 }, .block = .{ .width = 0, .height = 4, .depth = 0 }, .tile_size = .{ .width = 1, .height = 1 }, .bpp_log2 = 4, .tile_width_spacing = 0, .num_levels = 1 };
    try std.testing.expectEqual(@as(u32, 0x40000), calculate_level_size(&c, 0));
    try std.testing.expectEqual(@as(u32, 0x2afc00), calculate_level_offset(.R8_SINT, .{ .width = 1920, .height = 1080, .depth = 1 }, .{ .width = 0, .height = 2, .depth = 0 }, 0, 7));
    try std.testing.expectEqual(@as(u32, 0x50d200), calculate_level_offset(.ASTC_2D_12X12_UNORM, .{ .width = 8192, .height = 4096, .depth = 1 }, .{ .width = 0, .height = 2, .depth = 0 }, 0, 12));
    const rgba_sizes = [_]u32{ 0, 0x400000, 0x500000, 0x540000, 0x550000, 0x554000, 0x555000, 0x555400, 0x555600, 0x555800 };
    for (rgba_sizes, 0..) |expected, level| {
        try std.testing.expectEqual(expected, calculate_level_offset(.A8B8G8R8_UNORM, .{ .width = 1024, .height = 1024, .depth = 1 }, .{ .width = 0, .height = 4, .depth = 0 }, 0, @intCast(level)));
    }
    try std.testing.expectEqual(@as(u32, 0x50d800), validate_layer_size(.ASTC_2D_12X12_UNORM, 8192, 4096, 2, 0, 12));
    try std.testing.expectEqual(@as(u32, 0x556000), validate_layer_size(.A8B8G8R8_UNORM, 1024, 1024, 2, 0, 10));
    try std.testing.expectEqual(@as(u32, 0x6000), validate_layer_size(.BC3_UNORM, 128, 128, 2, 0, 8));
    try std.testing.expectEqual(@as(u32, 0x190000), validate_layer_size(.A8B8G8R8_UNORM, 518, 572, 4, 3, 1));
    try std.testing.expectEqual(@as(u32, 0x160000), validate_layer_size(.BC5_UNORM, 1024, 1024, 3, 4, 11));
}

fn validate_layer_size(format: PixelFormat, width: u32, height: u32, block_height: u32, tile_width_spacing: u32, level: u32) u32 {
    const size = Extent3D{ .width = width, .height = height, .depth = 1 };
    const block = Extent3D{ .width = 0, .height = block_height, .depth = 0 };
    const offset = calculate_level_offset(format, size, block, tile_width_spacing, level);
    return align_layer_size(offset, size, block, surface.default_block_height(format), tile_width_spacing);
}
