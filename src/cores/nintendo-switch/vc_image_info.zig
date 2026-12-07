const types = @import("vc_types.zig");
const surface = @import("vc_surface.zig");
const texture = @import("vc_texture.zig");
const samples = @import("vc_samples.zig");
const lookup = @import("vc_format_lookup.zig");
const util = @import("vc_util.zig");

const PixelFormat = surface.PixelFormat;

pub const RESCALE_HEIGHT_THRESHOLD: u32 = 288;
pub const DOWNSCALE_HEIGHT_THRESHOLD: u32 = 512;

pub const USE_REACTIVE_FLUSHING: bool = true;

pub const TileMode = struct {
    block_width: u32 = 0,
    block_height: u32 = 0,
    block_depth: u32 = 0,
    is_pitch_linear: bool = false,
    define_depth_size: bool = false,
};

pub const RenderTargetConfig = struct {
    format: u32 = 0,
    tile_mode: TileMode = .{},
    width: u32 = 0,
    height: u32 = 0,
    depth: u32 = 0,
    array_pitch: u32 = 0,
};

pub const ZetaConfig = struct {
    format: u32 = 0,
    tile_mode: TileMode = .{},
    array_pitch: u32 = 0,
};

pub const ZetaSize = struct {
    width: u32 = 0,
    height: u32 = 0,
    depth: u32 = 0,
    array_size_is_one: bool = false,
};

pub const Fermi2DSurface = struct {
    format: u32 = 0,
    pitch_layout: bool = false,
    layer: u32 = 0,
    pitch: u32 = 0,
    width: u32 = 0,
    height: u32 = 0,
    block_width: u32 = 0,
    block_height: u32 = 0,
    block_depth: u32 = 0,
};

pub const DmaImageOperand = struct {
    bytes_per_pixel: u32 = 0,
    block_width: u32 = 0,
    block_height: u32 = 0,
    block_depth: u32 = 0,
    width: u32 = 0,
    height: u32 = 0,
    depth: u32 = 0,
};

pub const ImageInfo = struct {
    format: PixelFormat = .invalid,
    type: types.ImageType = .e1d,
    resources: types.SubresourceExtent = .{},
    size: types.Extent3D = .{ .width = 1, .height = 1, .depth = 1 },
    block: types.Extent3D = .{},
    pitch: u32 = 0,
    layer_stride: u32 = 0,
    maybe_unaligned_layer_stride: u32 = 0,
    num_samples: u32 = 1,
    tile_width_spacing: u32 = 0,
    rescaleable: bool = false,
    downscaleable: bool = false,
    forced_flushed: bool = false,
    dma_downloaded: bool = false,
    is_sparse: bool = false,

    pub fn from_tic(config: *const texture.TICEntry) ImageInfo {
        var info = ImageInfo{};
        info.forced_flushed = config.is_pitch_linear() and !USE_REACTIVE_FLUSHING;
        info.dma_downloaded = info.forced_flushed;
        info.format = lookup.pixel_format_from_texture_info(config.format(), config.r_type(), config.g_type(), config.b_type(), config.a_type(), config.srgb_conversion() != 0);
        info.num_samples = samples.num_samples(config.msaa_mode());
        info.resources.levels = @intCast(config.max_mip_level() + 1);
        if (config.is_pitch_linear()) {
            info.pitch = config.pitch();
        } else if (config.is_block_linear()) {
            info.block = .{ .width = config.block_width(), .height = config.block_height(), .depth = config.block_depth() };
        }
        info.rescaleable = false;
        info.is_sparse = config.is_sparse() != 0;
        info.tile_width_spacing = config.tile_width_spacing();

        var tex_type = config.texture_type();
        if (config.depth() > 1 or config.base_layer() != 0) {
            if (tex_type == @backingInt(texture.TextureType.texture_1d)) {
                tex_type = @backingInt(texture.TextureType.texture_1d_array);
            } else if (tex_type == @backingInt(texture.TextureType.texture_2d)) {
                tex_type = @backingInt(texture.TextureType.texture_2d_array);
            } else if (tex_type == @backingInt(texture.TextureType.texture_cubemap)) {
                tex_type = @backingInt(texture.TextureType.texture_cube_array);
            }
        }
        const base_layer: i32 = @intCast(config.base_layer());
        const depth: i32 = @intCast(config.depth());
        switch (tex_type) {
            0 => {
                info.type = .e1d;
                info.size.width = config.width();
                info.resources.layers = 1;
            },
            4 => {
                info.type = .e1d;
                info.size.width = config.width();
                info.resources.layers = base_layer + depth;
            },
            1, 7 => {
                info.type = if (config.is_pitch_linear()) .linear else .e2d;
                info.rescaleable = !config.is_pitch_linear();
                info.size.width = config.width();
                info.size.height = config.height();
                info.resources.layers = base_layer + 1;
            },
            5 => {
                info.type = .e2d;
                info.rescaleable = true;
                info.size.width = config.width();
                info.size.height = config.height();
                info.resources.layers = base_layer + depth;
            },
            3 => {
                info.type = .e2d;
                info.size.width = config.width();
                info.size.height = config.height();
                info.resources.layers = base_layer + 6;
            },
            8 => {
                info.type = .e2d;
                info.size.width = config.width();
                info.size.height = config.height();
                info.resources.layers = base_layer + depth * 6;
            },
            2 => {
                info.type = .e3d;
                info.size.width = config.width();
                info.size.height = config.height();
                info.size.depth = config.depth();
                info.resources.layers = 1;
            },
            6 => {
                info.type = .buffer;
                info.size.width = config.width();
                info.resources.layers = 1;
            },
            else => @panic("texture type error"),
        }
        if (info.num_samples > 1) {
            info.size.width = info.size.width * samples.num_samples_x(config.msaa_mode());
            info.size.height = info.size.height * samples.num_samples_y(config.msaa_mode());
        }
        if (info.type != .linear) {
            info.layer_stride = util.calculate_layer_stride(&info);
            info.maybe_unaligned_layer_stride = util.calculate_layer_size(&info);
            info.rescaleable = info.rescaleable and info.block.depth == 0 and info.resources.levels == 1;
            info.rescaleable = info.rescaleable and (info.size.height > RESCALE_HEIGHT_THRESHOLD or surface.get_format_type(info.format) != .color_texture);
            info.downscaleable = info.size.height > DOWNSCALE_HEIGHT_THRESHOLD;
        }
        return info;
    }

    pub fn from_render_target(ct: *const RenderTargetConfig, msaa_mode: texture.MsaaMode) ImageInfo {
        var info = ImageInfo{};
        info.forced_flushed = ct.tile_mode.is_pitch_linear and !USE_REACTIVE_FLUSHING;
        info.dma_downloaded = info.forced_flushed;
        info.format = surface.pixel_format_from_render_target_format(ct.format);
        info.rescaleable = false;
        if (ct.tile_mode.is_pitch_linear) {
            info.type = .linear;
            info.pitch = ct.width;
            info.size = .{ .width = info.pitch / surface.bytes_per_block(info.format), .height = ct.height, .depth = 1 };
            return info;
        }
        info.size.width = ct.width;
        info.size.height = ct.height;
        info.layer_stride = ct.array_pitch * 4;
        info.maybe_unaligned_layer_stride = info.layer_stride;
        info.num_samples = samples.num_samples(msaa_mode);
        info.block = .{ .width = ct.tile_mode.block_width, .height = ct.tile_mode.block_height, .depth = ct.tile_mode.block_depth };
        if (ct.tile_mode.define_depth_size) {
            info.type = .e3d;
            info.size.depth = ct.depth;
        } else {
            info.rescaleable = info.block.depth == 0;
            info.rescaleable = info.rescaleable and info.size.height > RESCALE_HEIGHT_THRESHOLD;
            info.downscaleable = info.size.height > DOWNSCALE_HEIGHT_THRESHOLD;
            info.type = .e2d;
            info.resources.layers = @intCast(ct.depth);
        }
        return info;
    }

    pub fn from_zeta(zt: *const ZetaConfig, zt_size: *const ZetaSize, msaa_mode: texture.MsaaMode) ImageInfo {
        var info = ImageInfo{};
        info.forced_flushed = zt.tile_mode.is_pitch_linear and !USE_REACTIVE_FLUSHING;
        info.dma_downloaded = info.forced_flushed;
        info.format = surface.pixel_format_from_depth_format(zt.format);
        info.size.width = zt_size.width;
        info.size.height = zt_size.height;
        info.rescaleable = false;
        info.resources.levels = 1;
        info.layer_stride = zt.array_pitch * 4;
        info.maybe_unaligned_layer_stride = info.layer_stride;
        info.num_samples = samples.num_samples(msaa_mode);
        info.block = .{ .width = zt.tile_mode.block_width, .height = zt.tile_mode.block_height, .depth = zt.tile_mode.block_depth };
        if (zt.tile_mode.is_pitch_linear) {
            info.type = .linear;
            info.pitch = info.size.width * surface.bytes_per_block(info.format);
        } else if (zt.tile_mode.define_depth_size) {
            info.type = .e3d;
            info.size.depth = zt_size.depth;
        } else {
            info.rescaleable = info.block.depth == 0;
            info.downscaleable = info.size.height > 512;
            info.type = .e2d;
            if (zt_size.array_size_is_one) {
                info.resources.layers = 1;
            } else {
                info.resources.layers = @intCast(zt_size.depth);
            }
        }
        return info;
    }

    pub fn from_fermi_surface(config: *const Fermi2DSurface) ImageInfo {
        var info = ImageInfo{};
        info.forced_flushed = config.pitch_layout and !USE_REACTIVE_FLUSHING;
        info.dma_downloaded = info.forced_flushed;
        info.format = surface.pixel_format_from_render_target_format(config.format);
        info.rescaleable = false;
        if (config.pitch_layout) {
            info.type = .linear;
            info.size = .{ .width = config.pitch / surface.bytes_per_block(info.format), .height = config.height, .depth = 1 };
            info.pitch = config.pitch;
        } else {
            info.type = if (config.block_depth > 0) .e3d else .e2d;
            info.block = .{ .width = config.block_width, .height = config.block_height, .depth = config.block_depth };
            info.size = .{ .width = config.width, .height = config.height, .depth = 1 };
            info.rescaleable = info.block.depth == 0 and info.size.height > RESCALE_HEIGHT_THRESHOLD;
            info.downscaleable = info.size.height > DOWNSCALE_HEIGHT_THRESHOLD;
        }
        return info;
    }

    pub fn from_dma_operand(config: *const DmaImageOperand) ImageInfo {
        var info = ImageInfo{};
        info.format = byte_size_to_format(config.bytes_per_pixel);
        info.type = if (config.block_depth > 0) .e3d else .e2d;
        info.num_samples = 1;
        info.block = .{ .width = config.block_width, .height = config.block_height, .depth = config.block_depth };
        info.size = .{ .width = config.width, .height = config.height, .depth = config.depth };
        info.tile_width_spacing = 0;
        info.resources.levels = 1;
        info.resources.layers = 1;
        info.layer_stride = util.calculate_layer_stride(&info);
        info.maybe_unaligned_layer_stride = util.calculate_layer_size(&info);
        info.rescaleable = info.block.depth == 0 and info.size.height > RESCALE_HEIGHT_THRESHOLD;
        info.downscaleable = info.size.height > DOWNSCALE_HEIGHT_THRESHOLD;
        return info;
    }
};

fn byte_size_to_format(bytes_per_pixel: u32) PixelFormat {
    switch (bytes_per_pixel) {
        1 => return .R8_UINT,
        2 => return .R8G8_UINT,
        4 => return .A8B8G8R8_UINT,
        8 => return .R16G16B16A16_UINT,
        16 => return .R32G32B32A32_UINT,
        else => return .invalid,
    }
}
