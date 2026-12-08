pub const PixelFormat = enum(u32) {
    A8B8G8R8_UNORM,
    A8B8G8R8_SNORM,
    A8B8G8R8_SINT,
    A8B8G8R8_UINT,
    R5G6B5_UNORM,
    B5G6R5_UNORM,
    A1R5G5B5_UNORM,
    A2B10G10R10_UNORM,
    A2B10G10R10_UINT,
    A2R10G10B10_UNORM,
    A1B5G5R5_UNORM,
    A5B5G5R1_UNORM,
    R8_UNORM,
    R8_SNORM,
    R8_SINT,
    R8_UINT,
    R16G16B16A16_FLOAT,
    R16G16B16A16_UNORM,
    R16G16B16A16_SNORM,
    R16G16B16A16_SINT,
    R16G16B16A16_UINT,
    B10G11R11_FLOAT,
    R32G32B32A32_UINT,
    BC1_RGBA_UNORM,
    BC2_UNORM,
    BC3_UNORM,
    BC4_UNORM,
    BC4_SNORM,
    BC5_UNORM,
    BC5_SNORM,
    BC7_UNORM,
    BC6H_UFLOAT,
    BC6H_SFLOAT,
    ASTC_2D_4X4_UNORM,
    B8G8R8A8_UNORM,
    R32G32B32A32_FLOAT,
    R32G32B32A32_SINT,
    R32G32_FLOAT,
    R32G32_SINT,
    R32_FLOAT,
    R16_FLOAT,
    R16_UNORM,
    R16_SNORM,
    R16_UINT,
    R16_SINT,
    R16G16_UNORM,
    R16G16_FLOAT,
    R16G16_UINT,
    R16G16_SINT,
    R16G16_SNORM,
    R32G32B32_FLOAT,
    A8B8G8R8_SRGB,
    R8G8_UNORM,
    R8G8_SNORM,
    R8G8_SINT,
    R8G8_UINT,
    R32G32_UINT,
    R16G16B16X16_FLOAT,
    R32_UINT,
    R32_SINT,
    ASTC_2D_8X8_UNORM,
    ASTC_2D_8X5_UNORM,
    ASTC_2D_5X4_UNORM,
    B8G8R8A8_SRGB,
    BC1_RGBA_SRGB,
    BC2_SRGB,
    BC3_SRGB,
    BC7_SRGB,
    A4B4G4R4_UNORM,
    G4R4_UNORM,
    ASTC_2D_4X4_SRGB,
    ASTC_2D_8X8_SRGB,
    ASTC_2D_8X5_SRGB,
    ASTC_2D_5X4_SRGB,
    ASTC_2D_5X5_UNORM,
    ASTC_2D_5X5_SRGB,
    ASTC_2D_10X8_UNORM,
    ASTC_2D_10X8_SRGB,
    ASTC_2D_6X6_UNORM,
    ASTC_2D_6X6_SRGB,
    ASTC_2D_10X6_UNORM,
    ASTC_2D_10X6_SRGB,
    ASTC_2D_10X5_UNORM,
    ASTC_2D_10X5_SRGB,
    ASTC_2D_10X10_UNORM,
    ASTC_2D_10X10_SRGB,
    ASTC_2D_12X10_UNORM,
    ASTC_2D_12X10_SRGB,
    ASTC_2D_12X12_UNORM,
    ASTC_2D_12X12_SRGB,
    ASTC_2D_8X6_UNORM,
    ASTC_2D_8X6_SRGB,
    ASTC_2D_6X5_UNORM,
    ASTC_2D_6X5_SRGB,
    E5B9G9R9_FLOAT,
    ETC2_RGB_UNORM,
    ETC2_RGBA_UNORM,
    ETC2_RGB_PTA_UNORM,
    ETC2_RGB_SRGB,
    ETC2_RGBA_SRGB,
    ETC2_RGB_PTA_SRGB,
    EAC_R11_UNORM,
    EAC_R11_SNORM,
    EAC_R11G11_UNORM,
    EAC_R11G11_SNORM,
    D32_FLOAT,
    D16_UNORM,
    X8_D24_UNORM,
    S8_UINT,
    D24_UNORM_S8_UINT,
    S8_UINT_D24_UNORM,
    D32_FLOAT_S8_UINT,
    invalid = 255,
};

pub const MAX_COLOR_FORMAT: u32 = 105;
pub const MAX_DEPTH_FORMAT: u32 = 108;
pub const MAX_STENCIL_FORMAT: u32 = 109;
pub const MAX_DEPTH_STENCIL_FORMAT: u32 = 112;
pub const PIXEL_FORMAT_COUNT: u32 = 112;

const block_width_table = [_]u32{ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 8, 8, 5, 1, 4, 4, 4, 4, 1, 1, 4, 8, 8, 5, 5, 5, 10, 10, 6, 6, 10, 10, 10, 10, 10, 10, 12, 12, 12, 12, 8, 8, 6, 6, 1, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 1, 1, 1, 1, 1, 1, 1 };
const block_height_table = [_]u32{ 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 8, 5, 4, 1, 4, 4, 4, 4, 1, 1, 4, 8, 5, 4, 5, 5, 8, 8, 6, 6, 6, 6, 5, 5, 10, 10, 10, 10, 12, 12, 6, 6, 5, 5, 1, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 1, 1, 1, 1, 1, 1, 1 };
const bits_table = [_]u32{ 32, 32, 32, 32, 16, 16, 16, 32, 32, 32, 16, 16, 8, 8, 8, 8, 64, 64, 64, 64, 64, 32, 128, 64, 128, 128, 64, 64, 128, 128, 128, 128, 128, 128, 32, 128, 128, 64, 64, 32, 16, 16, 16, 16, 16, 32, 32, 32, 32, 32, 96, 32, 16, 16, 16, 16, 64, 64, 32, 32, 128, 128, 128, 32, 64, 128, 128, 128, 16, 8, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 128, 32, 64, 128, 64, 64, 128, 64, 64, 64, 128, 128, 32, 16, 32, 8, 32, 32, 64 };

pub fn default_block_width(format: PixelFormat) u32 {
    return block_width_table[@backingInt(format)];
}

pub fn default_block_height(format: PixelFormat) u32 {
    return block_height_table[@backingInt(format)];
}

pub fn bits_per_block(format: PixelFormat) u32 {
    return bits_table[@backingInt(format)];
}

pub fn bytes_per_block(format: PixelFormat) u32 {
    return bits_per_block(format) / 8;
}

pub const SurfaceType = enum(u32) { color_texture, depth, stencil, depth_stencil, invalid };

pub const SurfaceTarget = enum(u32) { texture_1d, texture_buffer, texture_2d, texture_3d, texture_1d_array, texture_2d_array, texture_cubemap, texture_cube_array };

pub fn get_format_type(format: PixelFormat) SurfaceType {
    const index = @backingInt(format);
    if (index < MAX_COLOR_FORMAT) {
        return .color_texture;
    }
    if (index < MAX_DEPTH_FORMAT) {
        return .depth;
    }
    if (index < MAX_STENCIL_FORMAT) {
        return .stencil;
    }
    if (index < MAX_DEPTH_STENCIL_FORMAT) {
        return .depth_stencil;
    }
    @panic("pixel format type error");
}

pub fn has_alpha(format: PixelFormat) bool {
    switch (format) {
        .A8B8G8R8_UNORM, .A8B8G8R8_SNORM, .A8B8G8R8_SINT, .A8B8G8R8_UINT, .A1R5G5B5_UNORM, .A2B10G10R10_UNORM, .A2B10G10R10_UINT, .A2R10G10B10_UNORM, .A1B5G5R5_UNORM, .A5B5G5R1_UNORM, .R16G16B16A16_FLOAT, .R16G16B16A16_UNORM, .R16G16B16A16_SNORM, .R16G16B16A16_SINT, .R16G16B16A16_UINT, .R32G32B32A32_UINT, .BC1_RGBA_UNORM, .B8G8R8A8_UNORM, .R32G32B32A32_FLOAT, .R32G32B32A32_SINT, .A8B8G8R8_SRGB, .B8G8R8A8_SRGB, .BC1_RGBA_SRGB, .A4B4G4R4_UNORM, .BC2_SRGB, .BC2_UNORM, .BC3_SRGB, .BC3_UNORM, .BC7_SRGB, .BC7_UNORM => return true,
        else => return false,
    }
}

pub fn is_astc(format: PixelFormat) bool {
    switch (format) {
        .ASTC_2D_4X4_UNORM, .ASTC_2D_5X4_UNORM, .ASTC_2D_5X5_UNORM, .ASTC_2D_8X8_UNORM, .ASTC_2D_8X5_UNORM, .ASTC_2D_4X4_SRGB, .ASTC_2D_5X4_SRGB, .ASTC_2D_5X5_SRGB, .ASTC_2D_8X8_SRGB, .ASTC_2D_8X5_SRGB, .ASTC_2D_10X8_UNORM, .ASTC_2D_10X8_SRGB, .ASTC_2D_6X6_UNORM, .ASTC_2D_6X6_SRGB, .ASTC_2D_10X6_UNORM, .ASTC_2D_10X6_SRGB, .ASTC_2D_10X5_UNORM, .ASTC_2D_10X5_SRGB, .ASTC_2D_10X10_UNORM, .ASTC_2D_10X10_SRGB, .ASTC_2D_12X10_UNORM, .ASTC_2D_12X10_SRGB, .ASTC_2D_12X12_UNORM, .ASTC_2D_12X12_SRGB, .ASTC_2D_8X6_UNORM, .ASTC_2D_8X6_SRGB, .ASTC_2D_6X5_UNORM, .ASTC_2D_6X5_SRGB => return true,
        else => return false,
    }
}

pub fn is_bcn(format: PixelFormat) bool {
    switch (format) {
        .BC1_RGBA_UNORM, .BC2_UNORM, .BC3_UNORM, .BC4_UNORM, .BC4_SNORM, .BC5_UNORM, .BC5_SNORM, .BC1_RGBA_SRGB, .BC2_SRGB, .BC3_SRGB, .BC7_UNORM, .BC6H_UFLOAT, .BC6H_SFLOAT, .BC7_SRGB => return true,
        else => return false,
    }
}

pub fn is_etc2(format: PixelFormat) bool {
    switch (format) {
        .ETC2_RGB_UNORM, .ETC2_RGBA_UNORM, .ETC2_RGB_PTA_UNORM, .ETC2_RGB_SRGB, .ETC2_RGBA_SRGB, .ETC2_RGB_PTA_SRGB, .EAC_R11_UNORM, .EAC_R11_SNORM, .EAC_R11G11_UNORM, .EAC_R11G11_SNORM => return true,
        else => return false,
    }
}

pub fn is_srgb(format: PixelFormat) bool {
    switch (format) {
        .A8B8G8R8_SRGB, .B8G8R8A8_SRGB, .BC1_RGBA_SRGB, .BC2_SRGB, .BC3_SRGB, .BC7_SRGB, .ETC2_RGB_SRGB, .ETC2_RGBA_SRGB, .ETC2_RGB_PTA_SRGB, .ASTC_2D_4X4_SRGB, .ASTC_2D_8X8_SRGB, .ASTC_2D_8X5_SRGB, .ASTC_2D_5X4_SRGB, .ASTC_2D_5X5_SRGB, .ASTC_2D_10X6_SRGB, .ASTC_2D_10X8_SRGB, .ASTC_2D_6X6_SRGB, .ASTC_2D_10X5_SRGB, .ASTC_2D_10X10_SRGB, .ASTC_2D_12X12_SRGB, .ASTC_2D_12X10_SRGB, .ASTC_2D_8X6_SRGB, .ASTC_2D_6X5_SRGB => return true,
        else => return false,
    }
}

pub fn is_integer(format: PixelFormat) bool {
    switch (format) {
        .A8B8G8R8_SINT, .A8B8G8R8_UINT, .A2B10G10R10_UINT, .R8_SINT, .R8_UINT, .R16G16B16A16_SINT, .R16G16B16A16_UINT, .R32G32B32A32_UINT, .R32G32B32A32_SINT, .R32G32_SINT, .R16_UINT, .R16_SINT, .R16G16_UINT, .R16G16_SINT, .R8G8_SINT, .R8G8_UINT, .R32G32_UINT, .R32_UINT, .R32_SINT => return true,
        else => return false,
    }
}

pub fn is_signed_integer(format: PixelFormat) bool {
    switch (format) {
        .A8B8G8R8_SINT, .R8_SINT, .R16G16B16A16_SINT, .R32G32B32A32_SINT, .R32G32_SINT, .R16_SINT, .R16G16_SINT, .R8G8_SINT, .R32_SINT => return true,
        else => return false,
    }
}

pub fn pixel_component_size_bits_integer(format: PixelFormat) u32 {
    switch (format) {
        .A8B8G8R8_SINT, .A8B8G8R8_UINT, .R8_SINT, .R8_UINT, .R8G8_SINT, .R8G8_UINT => return 8,
        .A2B10G10R10_UINT => return 10,
        .R16G16B16A16_SINT, .R16G16B16A16_UINT, .R16_UINT, .R16_SINT, .R16G16_UINT, .R16G16_SINT => return 16,
        .R32G32B32A32_UINT, .R32G32B32A32_SINT, .R32G32_SINT, .R32G32_UINT, .R32_UINT, .R32_SINT => return 32,
        else => return 0,
    }
}

pub fn pixel_format_from_render_target_format(format: u32) PixelFormat {
    switch (format) {
        0xC0, 0xC3 => return .R32G32B32A32_FLOAT,
        0xC1, 0xC4 => return .R32G32B32A32_SINT,
        0xC2, 0xC5 => return .R32G32B32A32_UINT,
        0xC6 => return .R16G16B16A16_UNORM,
        0xC7 => return .R16G16B16A16_SNORM,
        0xC8 => return .R16G16B16A16_SINT,
        0xC9 => return .R16G16B16A16_UINT,
        0xCA => return .R16G16B16A16_FLOAT,
        0xCB => return .R32G32_FLOAT,
        0xCC => return .R32G32_SINT,
        0xCD => return .R32G32_UINT,
        0xCE => return .R16G16B16X16_FLOAT,
        0xCF, 0xE6 => return .B8G8R8A8_UNORM,
        0xD0, 0xE7 => return .B8G8R8A8_SRGB,
        0xD1 => return .A2B10G10R10_UNORM,
        0xD2 => return .A2B10G10R10_UINT,
        0xDF => return .A2R10G10B10_UNORM,
        0xD5, 0xF9 => return .A8B8G8R8_UNORM,
        0xD6, 0xFA => return .A8B8G8R8_SRGB,
        0xD7 => return .A8B8G8R8_SNORM,
        0xD8 => return .A8B8G8R8_SINT,
        0xD9 => return .A8B8G8R8_UINT,
        0xDA => return .R16G16_UNORM,
        0xDB => return .R16G16_SNORM,
        0xDC => return .R16G16_SINT,
        0xDD => return .R16G16_UINT,
        0xDE => return .R16G16_FLOAT,
        0xE0 => return .B10G11R11_FLOAT,
        0xE3 => return .R32_SINT,
        0xE4 => return .R32_UINT,
        0xE5 => return .R32_FLOAT,
        0xE8 => return .R5G6B5_UNORM,
        0xE9, 0xF8 => return .A1R5G5B5_UNORM,
        0xEA => return .R8G8_UNORM,
        0xEB => return .R8G8_SNORM,
        0xEC => return .R8G8_SINT,
        0xED => return .R8G8_UINT,
        0xEE => return .R16_UNORM,
        0xEF => return .R16_SNORM,
        0xF0 => return .R16_SINT,
        0xF1 => return .R16_UINT,
        0xF2 => return .R16_FLOAT,
        0xF3 => return .R8_UNORM,
        0xF4 => return .R8_SNORM,
        0xF5 => return .R8_SINT,
        0xF6 => return .R8_UINT,
        else => return .A8B8G8R8_UNORM,
    }
}

pub fn pixel_format_from_depth_format(format: u32) PixelFormat {
    switch (format) {
        0x14 => return .S8_UINT_D24_UNORM,
        0x16 => return .D24_UNORM_S8_UINT,
        0xA => return .D32_FLOAT,
        0x13 => return .D16_UNORM,
        0x17 => return .S8_UINT,
        0x19 => return .D32_FLOAT_S8_UINT,
        0x15 => return .X8_D24_UNORM,
        else => return .S8_UINT_D24_UNORM,
    }
}

pub fn get_astc_block_size(format: PixelFormat) [2]u32 {
    return .{ default_block_width(format), default_block_height(format) };
}

pub fn transcoded_astc_size(base_size: u64, format: PixelFormat) u64 {
    const base_block_size = @as(u64, default_block_width(format)) * default_block_height(format) * 4;
    return (base_size * base_block_size) / bytes_per_block(format);
}
