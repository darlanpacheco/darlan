const std = @import("std");
const types = @import("vc_types.zig");
const surface = @import("vc_surface.zig");
const list = @import("vc_list.zig");
const image_info = @import("vc_image_info.zig");
const image_view = @import("vc_image_view.zig");
const util = @import("vc_util.zig");

pub const FLAG_ACCELERATED_UPLOAD: u32 = 1 << 0;
pub const FLAG_CONVERTED: u32 = 1 << 1;
pub const FLAG_CPU_MODIFIED: u32 = 1 << 2;
pub const FLAG_GPU_MODIFIED: u32 = 1 << 3;
pub const FLAG_TRACKED: u32 = 1 << 4;
pub const FLAG_STRONG: u32 = 1 << 5;
pub const FLAG_REGISTERED: u32 = 1 << 6;
pub const FLAG_PICKED: u32 = 1 << 7;
pub const FLAG_REMAPPED: u32 = 1 << 8;
pub const FLAG_SPARSE: u32 = 1 << 9;
pub const FLAG_BAD_OVERLAP: u32 = 1 << 10;
pub const FLAG_ALIAS: u32 = 1 << 11;
pub const FLAG_COSTLY_LOAD: u32 = 1 << 12;
pub const FLAG_RESCALED: u32 = 1 << 13;
pub const FLAG_CHECKING_RESCALABLE: u32 = 1 << 14;
pub const FLAG_IS_RESCALABLE: u32 = 1 << 15;
pub const FLAG_ASYNCHRONOUS_DECODE: u32 = 1 << 16;
pub const FLAG_IS_DECODING: u32 = 1 << 17;

const ImageInfo = image_info.ImageInfo;
const Extent3D = types.Extent3D;

pub const AliasedImage = struct {
    copies: list.List(types.ImageCopy) = .{},
    id: u32 = types.INVALID_ID,
};

pub const ImageBase = struct {
    info: ImageInfo = .{},
    guest_size_bytes: u32 = 0,
    unswizzled_size_bytes: u32 = 0,
    converted_size_bytes: u32 = 0,
    scale_rating: u32 = 0,
    scale_tick: u64 = 0,
    has_scaled: bool = false,
    channel: usize = 0,
    flags: u32 = FLAG_CPU_MODIFIED,
    gpu_addr: u64 = 0,
    cpu_addr: u64 = 0,
    cpu_addr_end: u64 = 0,
    modification_tick: u64 = 0,
    lru_index: usize = std.math.maxInt(usize),
    mip_level_offsets: util.LevelArray = @splat(0),
    image_view_infos: list.List(image_view.ImageViewInfo) = .{},
    image_view_ids: list.List(u32) = .{},
    slice_offsets: list.List(u32) = .{},
    slice_subresources: list.List(types.SubresourceBase) = .{},
    aliased_images: list.List(AliasedImage) = .{},
    overlapping_images: list.List(u32) = .{},
    map_view_id: u32 = types.INVALID_ID,

    pub fn init(info: *const ImageInfo, gpu_addr: u64, cpu_addr: u64) ImageBase {
        var image = ImageBase{};
        image.info = info.*;
        image.guest_size_bytes = util.calculate_guest_size_in_bytes(info);
        image.unswizzled_size_bytes = util.calculate_unswizzled_size_bytes(info);
        image.converted_size_bytes = util.calculate_converted_size_bytes(info);
        image.gpu_addr = gpu_addr;
        image.cpu_addr = cpu_addr;
        image.cpu_addr_end = cpu_addr + image.guest_size_bytes;
        image.mip_level_offsets = util.calculate_mip_level_offsets(info);
        if (info.type == .e3d) {
            image.slice_offsets = util.calculate_slice_offsets(info);
            image.slice_subresources = util.calculate_slice_subresources(info);
        }
        return image;
    }

    pub fn init_null() ImageBase {
        return .{};
    }

    pub fn deinit(self: *ImageBase) void {
        self.image_view_infos.deinit();
        self.image_view_ids.deinit();
        self.slice_offsets.deinit();
        self.slice_subresources.deinit();
        for (0..self.aliased_images.len) |i| {
            self.aliased_images.items[i].copies.deinit();
        }
        self.aliased_images.deinit();
        self.overlapping_images.deinit();
    }

    pub fn try_find_base(self: *const ImageBase, other_addr: u64) util.OptionalBase {
        if (other_addr < self.gpu_addr) {
            return .{};
        }
        const diff: u32 = @truncate(other_addr - self.gpu_addr);
        if (diff > self.guest_size_bytes) {
            return .{};
        }
        if (self.info.type != .e3d) {
            var layer: i32 = 0;
            var mip_offset: u32 = 0;
            if (self.info.layer_stride == 0) {
                mip_offset = diff;
            } else {
                layer = @intCast(diff / self.info.layer_stride);
                mip_offset = diff % self.info.layer_stride;
            }
            var found: i32 = -1;
            for (0..@as(usize, @intCast(self.info.resources.levels))) |i| {
                if (self.mip_level_offsets[i] == mip_offset) {
                    found = @intCast(i);
                    break;
                }
            }
            if (layer > self.info.resources.layers or found < 0) {
                return .{};
            }
            return .{ .valid = true, .value = .{ .level = found, .layer = layer } };
        }
        for (0..self.slice_offsets.len) |i| {
            if (self.slice_offsets.items[i] == diff) {
                return .{ .valid = true, .value = self.slice_subresources.items[i] };
            }
        }
        return .{};
    }

    pub fn find_view(self: *const ImageBase, view_info: *const image_view.ImageViewInfo) u32 {
        for (0..self.image_view_infos.len) |i| {
            if (self.image_view_infos.items[i].eql(view_info)) {
                return self.image_view_ids.items[i];
            }
        }
        return types.INVALID_ID;
    }

    pub fn insert_view(self: *ImageBase, view_info: *const image_view.ImageViewInfo, image_view_id: u32) void {
        self.image_view_infos.push(view_info.*);
        self.image_view_ids.push(image_view_id);
    }

    pub fn is_safe_gpu_copy(self: *const ImageBase) bool {
        if ((self.flags & FLAG_GPU_MODIFIED) == 0) {
            return false;
        }
        if ((self.flags & FLAG_CPU_MODIFIED) != 0) {
            return false;
        }
        return true;
    }

    pub fn overlaps(self: *const ImageBase, overlap_cpu_addr: u64, overlap_size: u64) bool {
        const overlap_end = overlap_cpu_addr + overlap_size;
        return self.cpu_addr < overlap_end and overlap_cpu_addr < self.cpu_addr_end;
    }

    pub fn overlaps_gpu(self: *const ImageBase, overlap_gpu_addr: u64, overlap_size: u64) bool {
        const overlap_end = overlap_gpu_addr + overlap_size;
        const gpu_addr_end = self.gpu_addr + self.guest_size_bytes;
        return self.gpu_addr < overlap_end and overlap_gpu_addr < gpu_addr_end;
    }

    pub fn check_bad_overlap_state(self: *ImageBase) void {
        if ((self.flags & FLAG_BAD_OVERLAP) == 0) {
            return;
        }
        if (self.overlapping_images.len != 0) {
            return;
        }
        self.flags = self.flags & ~FLAG_BAD_OVERLAP;
    }

    pub fn check_alias_state(self: *ImageBase) void {
        if ((self.flags & FLAG_ALIAS) == 0) {
            return;
        }
        if (self.aliased_images.len != 0) {
            return;
        }
        self.flags = self.flags & ~FLAG_ALIAS;
    }

    pub fn has_scaled_flag(self: *const ImageBase) bool {
        return self.has_scaled;
    }
};

pub const ImageMapView = struct {
    gpu_addr: u64 = 0,
    cpu_addr: u64 = 0,
    size: usize = 0,
    image_id: u32 = types.INVALID_ID,
    picked: bool = false,

    pub fn init(gpu_addr: u64, cpu_addr: u64, size: usize, image_id: u32) ImageMapView {
        return .{ .gpu_addr = gpu_addr, .cpu_addr = cpu_addr, .size = size, .image_id = image_id };
    }

    pub fn overlaps(self: *const ImageMapView, overlap_cpu_addr: u64, overlap_size: u64) bool {
        const overlap_end = overlap_cpu_addr + overlap_size;
        const cpu_addr_end = self.cpu_addr + self.size;
        return self.cpu_addr < overlap_end and overlap_cpu_addr < cpu_addr_end;
    }

    pub fn overlaps_gpu(self: *const ImageMapView, overlap_gpu_addr: u64, overlap_size: u64) bool {
        const overlap_end = overlap_gpu_addr + overlap_size;
        const gpu_addr_end = self.gpu_addr + self.size;
        return self.gpu_addr < overlap_end and overlap_gpu_addr < gpu_addr_end;
    }
};

pub const ImageAllocBase = struct {
    images: list.List(u32) = .{},
};

fn validate_layers(layers: *const types.SubresourceLayers, info: *const ImageInfo) bool {
    return layers.base_level < info.resources.levels and layers.base_layer + layers.num_layers <= info.resources.layers;
}

fn validate_copy(copy: *const types.ImageCopy, dst: *const ImageInfo, src: *const ImageInfo) bool {
    const src_size = util.mip_size(src.size, @intCast(copy.src_subresource.base_level));
    const dst_size = util.mip_size(dst.size, @intCast(copy.dst_subresource.base_level));
    if (!validate_layers(&copy.src_subresource, src)) {
        return false;
    }
    if (!validate_layers(&copy.dst_subresource, dst)) {
        return false;
    }
    if (@as(i64, copy.src_offset.x) + copy.extent.width > src_size.width or @as(i64, copy.src_offset.y) + copy.extent.height > src_size.height or @as(i64, copy.src_offset.z) + copy.extent.depth > src_size.depth) {
        return false;
    }
    if (@as(i64, copy.dst_offset.x) + copy.extent.width > dst_size.width or @as(i64, copy.dst_offset.y) + copy.extent.height > dst_size.height or @as(i64, copy.dst_offset.z) + copy.extent.depth > dst_size.depth) {
        return false;
    }
    return true;
}

fn div_ceil(value: u32, divisor: u32) u32 {
    return (value + divisor - 1) / divisor;
}

pub fn add_image_alias(lhs: *ImageBase, rhs: *ImageBase, lhs_id: u32, rhs_id: u32) bool {
    const options = types.RELAXED_SIZE | types.RELAXED_FORMAT;
    var base = util.OptionalBase{};
    if (lhs.info.type == .linear) {
        base = .{ .valid = true, .value = .{ .level = 0, .layer = 0 } };
    } else {
        base = util.find_subresource(&rhs.info, lhs, rhs.gpu_addr, options, false, true);
    }
    if (!base.valid) {
        return false;
    }
    const lhs_format = lhs.info.format;
    const rhs_format = rhs.info.format;
    const lhs_block = types.Extent2D{ .width = surface.default_block_width(lhs_format), .height = surface.default_block_height(lhs_format) };
    const rhs_block = types.Extent2D{ .width = surface.default_block_width(rhs_format), .height = surface.default_block_height(rhs_format) };
    const is_lhs_compressed = lhs_block.width > 1 or lhs_block.height > 1;
    const is_rhs_compressed = rhs_block.width > 1 or rhs_block.height > 1;
    const lhs_mips = lhs.info.resources.levels;
    const rhs_mips = rhs.info.resources.levels;
    const num_mips = @min(lhs_mips - base.value.level, rhs_mips);
    var lhs_alias = AliasedImage{};
    var rhs_alias = AliasedImage{};
    lhs_alias.id = rhs_id;
    rhs_alias.id = lhs_id;
    for (0..@as(usize, @intCast(@max(num_mips, 0)))) |mip_index| {
        const mip_level: i32 = @intCast(mip_index);
        var lhs_size = util.mip_size(lhs.info.size, @intCast(base.value.level + mip_level));
        var rhs_size = util.mip_size(rhs.info.size, @intCast(mip_level));
        if (is_lhs_compressed) {
            lhs_size.width = div_ceil(lhs_size.width, lhs_block.width);
            lhs_size.height = div_ceil(lhs_size.height, lhs_block.height);
        }
        if (is_rhs_compressed) {
            rhs_size.width = div_ceil(rhs_size.width, rhs_block.width);
            rhs_size.height = div_ceil(rhs_size.height, rhs_block.height);
        }
        const copy_size = Extent3D{ .width = @min(lhs_size.width, rhs_size.width), .height = @min(lhs_size.height, rhs_size.height), .depth = @min(lhs_size.depth, rhs_size.depth) };
        if (copy_size.width == 0 or copy_size.height == 0) {
            continue;
        }
        const is_lhs_3d = lhs.info.type == .e3d;
        const is_rhs_3d = rhs.info.type == .e3d;
        const lhs_offset = types.Offset3D{ .x = 0, .y = 0, .z = 0 };
        const rhs_offset = types.Offset3D{ .x = 0, .y = 0, .z = if (is_rhs_3d) base.value.layer else 0 };
        const lhs_layers: i32 = if (is_lhs_3d) 1 else lhs.info.resources.layers - base.value.layer;
        const rhs_layers: i32 = if (is_rhs_3d) 1 else rhs.info.resources.layers;
        const num_layers = @min(lhs_layers, rhs_layers);
        const lhs_subresource = types.SubresourceLayers{ .base_level = mip_level, .base_layer = 0, .num_layers = num_layers };
        const rhs_subresource = types.SubresourceLayers{ .base_level = base.value.level + mip_level, .base_layer = if (is_rhs_3d) 0 else base.value.layer, .num_layers = num_layers };
        const to_lhs_copy = types.ImageCopy{ .src_subresource = lhs_subresource, .dst_subresource = rhs_subresource, .src_offset = lhs_offset, .dst_offset = rhs_offset, .extent = copy_size };
        const to_rhs_copy = types.ImageCopy{ .src_subresource = rhs_subresource, .dst_subresource = lhs_subresource, .src_offset = rhs_offset, .dst_offset = lhs_offset, .extent = copy_size };
        lhs_alias.copies.push(to_lhs_copy);
        rhs_alias.copies.push(to_rhs_copy);
        if (!validate_copy(&to_lhs_copy, &lhs.info, &rhs.info) or !validate_copy(&to_rhs_copy, &rhs.info, &lhs.info)) {
            @panic("image alias copy error");
        }
    }
    if (lhs_alias.copies.len == 0) {
        lhs_alias.copies.deinit();
        rhs_alias.copies.deinit();
        return false;
    }
    lhs.aliased_images.push(lhs_alias);
    rhs.aliased_images.push(rhs_alias);
    lhs.flags = lhs.flags & ~FLAG_IS_RESCALABLE;
    rhs.flags = rhs.flags & ~FLAG_IS_RESCALABLE;
    return true;
}
