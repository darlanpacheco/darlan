const types = @import("vc_types.zig");
const surface = @import("vc_surface.zig");
const texture = @import("vc_texture.zig");
const lookup = @import("vc_format_lookup.zig");
const compat = @import("vc_compat.zig");
const image_info = @import("vc_image_info.zig");

const PixelFormat = surface.PixelFormat;

pub const RENDER_TARGET_SWIZZLE: u8 = 255;

pub const SWIZZLE_R: u8 = 2;
pub const SWIZZLE_G: u8 = 3;
pub const SWIZZLE_B: u8 = 4;
pub const SWIZZLE_A: u8 = 5;

pub const ImageViewInfo = struct {
    type: types.ImageViewType = .e1d,
    format: PixelFormat = .A8B8G8R8_UNORM,
    range: types.SubresourceRange = .{},
    x_source: u8 = SWIZZLE_R,
    y_source: u8 = SWIZZLE_G,
    z_source: u8 = SWIZZLE_B,
    w_source: u8 = SWIZZLE_A,

    pub fn from_tic(config: *const texture.TICEntry, base_layer: i32) ImageViewInfo {
        var info = ImageViewInfo{};
        info.format = lookup.pixel_format_from_texture_info(config.format(), config.r_type(), config.g_type(), config.b_type(), config.a_type(), config.srgb_conversion() != 0);
        info.x_source = @intCast(config.x_source());
        info.y_source = @intCast(config.y_source());
        info.z_source = @intCast(config.z_source());
        info.w_source = @intCast(config.w_source());
        info.range.base = .{ .level = @intCast(config.res_min_mip_level()), .layer = base_layer };
        info.range.extent.levels = @as(i32, @intCast(config.res_max_mip_level())) - @as(i32, @intCast(config.res_min_mip_level())) + 1;
        var tex_type = config.texture_type();
        if (config.depth() > 1 or base_layer != 0) {
            if (tex_type == 0) {
                tex_type = 4;
            } else if (tex_type == 1) {
                tex_type = 5;
            } else if (tex_type == 3) {
                tex_type = 8;
            }
        }
        const depth: i32 = @intCast(config.depth());
        switch (tex_type) {
            0 => info.type = .e1d,
            4 => {
                info.type = .e1d_array;
                info.range.extent.layers = depth;
            },
            1, 7 => info.type = if (config.normalized_coords() != 0) .e2d else .rect,
            5 => {
                info.type = .e2d_array;
                info.range.extent.layers = depth;
            },
            3 => {
                info.type = .cube;
                info.range.extent.layers = 6;
            },
            8 => {
                info.type = .cube_array;
                info.range.extent.layers = depth * 6;
            },
            2 => info.type = .e3d,
            6 => info.type = .buffer,
            else => @panic("texture type error"),
        }
        return info;
    }

    pub fn from_type(view_type: types.ImageViewType, format: PixelFormat, range: types.SubresourceRange) ImageViewInfo {
        return .{ .type = view_type, .format = format, .range = range, .x_source = RENDER_TARGET_SWIZZLE, .y_source = RENDER_TARGET_SWIZZLE, .z_source = RENDER_TARGET_SWIZZLE, .w_source = RENDER_TARGET_SWIZZLE };
    }

    pub fn is_render_target(self: *const ImageViewInfo) bool {
        return self.x_source == RENDER_TARGET_SWIZZLE and self.y_source == RENDER_TARGET_SWIZZLE and self.z_source == RENDER_TARGET_SWIZZLE and self.w_source == RENDER_TARGET_SWIZZLE;
    }

    pub fn eql(self: *const ImageViewInfo, other: *const ImageViewInfo) bool {
        return self.type == other.type and self.format == other.format and self.range.base.level == other.range.base.level and self.range.base.layer == other.range.base.layer and self.range.extent.levels == other.range.extent.levels and self.range.extent.layers == other.range.extent.layers and self.x_source == other.x_source and self.y_source == other.y_source and self.z_source == other.z_source and self.w_source == other.w_source;
    }
};

pub const VIEW_FLAG_PREEMPTIVE_DOWNLOAD: u16 = 1 << 0;
pub const VIEW_FLAG_STRONG: u16 = 1 << 1;
pub const VIEW_FLAG_SLICE: u16 = 1 << 2;

pub const ImageViewBase = struct {
    image_id: u32 = types.INVALID_ID,
    gpu_addr: u64 = 0,
    format: PixelFormat = .A8B8G8R8_UNORM,
    type: types.ImageViewType = .e1d,
    range: types.SubresourceRange = .{},
    size: types.Extent3D = .{},
    flags: u16 = 0,
    invalidation_tick: u64 = 0,
    modification_tick: u64 = 0,

    pub fn init(info: *const ImageViewInfo, image: *const image_info.ImageInfo, image_id: u32, addr: u64) ImageViewBase {
        var view = ImageViewBase{};
        view.image_id = image_id;
        view.gpu_addr = addr;
        view.format = info.format;
        view.type = info.type;
        view.range = info.range;
        const level: u5 = @intCast(@min(info.range.base.level, 31));
        view.size = .{ .width = @max(image.size.width >> level, 1), .height = @max(image.size.height >> level, 1), .depth = @max(image.size.depth >> level, 1) };
        if (image.forced_flushed) {
            view.flags = view.flags | VIEW_FLAG_PREEMPTIVE_DOWNLOAD;
        }
        if (image.type == .e3d and info.type != .e3d) {
            view.flags = view.flags | VIEW_FLAG_SLICE;
        }
        return view;
    }

    pub fn init_buffer(info: *const image_info.ImageInfo, addr: u64) ImageViewBase {
        return .{ .image_id = types.NULL_ID, .gpu_addr = addr, .format = info.format, .type = .buffer, .size = .{ .width = info.size.width, .height = 1, .depth = 1 } };
    }

    pub fn is_buffer(self: *const ImageViewBase) bool {
        return self.type == .buffer;
    }

    pub fn supports_anisotropy(self: *const ImageViewBase) bool {
        const has_mips = self.range.extent.levels > 1;
        const is_2d = self.type == .e2d or self.type == .e2d_array;
        if (!has_mips or !is_2d) {
            return false;
        }
        switch (self.format) {
            .R8_UNORM, .R8_SNORM, .R8_SINT, .R8_UINT, .BC4_UNORM, .BC4_SNORM, .BC5_UNORM, .BC5_SNORM, .R32G32_FLOAT, .R32G32_SINT, .R32_FLOAT, .R16_FLOAT, .R16_UNORM, .R16_SNORM, .R16_UINT, .R16_SINT, .R16G16_UNORM, .R16G16_FLOAT, .R16G16_UINT, .R16G16_SINT, .R16G16_SNORM, .R8G8_UNORM, .R8G8_SNORM, .R8G8_SINT, .R8G8_UINT, .R32G32_UINT, .R32_UINT, .R32_SINT, .G4R4_UNORM, .D32_FLOAT, .D16_UNORM, .X8_D24_UNORM, .S8_UINT, .D24_UNORM_S8_UINT, .S8_UINT_D24_UNORM, .D32_FLOAT_S8_UINT => return false,
            else => return true,
        }
    }
};
