const std = @import("std");

pub const TextureType = enum(u32) {
    texture_1d = 0,
    texture_2d = 1,
    texture_3d = 2,
    texture_cubemap = 3,
    texture_1d_array = 4,
    texture_2d_array = 5,
    texture_1d_buffer = 6,
    texture_2d_no_mipmap = 7,
    texture_cube_array = 8,
};

pub const HEADER_ONE_D_BUFFER: u32 = 0;
pub const HEADER_PITCH_COLOR_KEY: u32 = 1;
pub const HEADER_PITCH: u32 = 2;
pub const HEADER_BLOCK_LINEAR: u32 = 3;
pub const HEADER_BLOCK_LINEAR_COLOR_KEY: u32 = 4;

pub const COMPONENT_SNORM: u32 = 1;
pub const COMPONENT_UNORM: u32 = 2;
pub const COMPONENT_SINT: u32 = 3;
pub const COMPONENT_UINT: u32 = 4;
pub const COMPONENT_SNORM_FORCE_FP16: u32 = 5;
pub const COMPONENT_UNORM_FORCE_FP16: u32 = 6;
pub const COMPONENT_FLOAT: u32 = 7;

pub const MsaaMode = enum(u32) {
    msaa_1x1 = 0,
    msaa_2x1 = 1,
    msaa_2x2 = 2,
    msaa_4x2 = 3,
    msaa_4x2_d3d = 4,
    msaa_2x1_d3d = 5,
    msaa_4x4 = 6,
    msaa_2x2_vc4 = 8,
    msaa_2x2_vc12 = 9,
    msaa_4x2_vc8 = 10,
    msaa_4x2_vc24 = 11,
    _,
};

fn bits(word: u32, shift: u5, count: u5) u32 {
    const mask: u32 = if (count == 32) 0xFFFFFFFF else (@as(u32, 1) << count) - 1;
    return (word >> shift) & mask;
}

pub const TICEntry = struct {
    raw: [8]u32 = @splat(0),

    pub fn from_words(words: *const [8]u32) TICEntry {
        return .{ .raw = words.* };
    }

    pub fn eql(self: *const TICEntry, other: *const TICEntry) bool {
        return std.mem.eql(u32, &self.raw, &other.raw);
    }

    pub fn format(self: *const TICEntry) u32 {
        return bits(self.raw[0], 0, 7);
    }

    pub fn r_type(self: *const TICEntry) u32 {
        return bits(self.raw[0], 7, 3);
    }

    pub fn g_type(self: *const TICEntry) u32 {
        return bits(self.raw[0], 10, 3);
    }

    pub fn b_type(self: *const TICEntry) u32 {
        return bits(self.raw[0], 13, 3);
    }

    pub fn a_type(self: *const TICEntry) u32 {
        return bits(self.raw[0], 16, 3);
    }

    pub fn x_source(self: *const TICEntry) u32 {
        return bits(self.raw[0], 19, 3);
    }

    pub fn y_source(self: *const TICEntry) u32 {
        return bits(self.raw[0], 22, 3);
    }

    pub fn z_source(self: *const TICEntry) u32 {
        return bits(self.raw[0], 25, 3);
    }

    pub fn w_source(self: *const TICEntry) u32 {
        return bits(self.raw[0], 28, 3);
    }

    pub fn address(self: *const TICEntry) u64 {
        return (@as(u64, bits(self.raw[2], 0, 16)) << 32) | self.raw[1];
    }

    pub fn layer_base_3_7(self: *const TICEntry) u32 {
        return bits(self.raw[2], 16, 5);
    }

    pub fn header_version(self: *const TICEntry) u32 {
        return bits(self.raw[2], 21, 3);
    }

    pub fn load_store_hint(self: *const TICEntry) u32 {
        return bits(self.raw[2], 24, 1);
    }

    pub fn layer_base_8_10(self: *const TICEntry) u32 {
        return bits(self.raw[2], 29, 3);
    }

    pub fn block_width(self: *const TICEntry) u32 {
        return bits(self.raw[3], 0, 3);
    }

    pub fn block_height(self: *const TICEntry) u32 {
        return bits(self.raw[3], 3, 3);
    }

    pub fn block_depth(self: *const TICEntry) u32 {
        return bits(self.raw[3], 6, 3);
    }

    pub fn tile_width_spacing(self: *const TICEntry) u32 {
        return bits(self.raw[3], 10, 3);
    }

    pub fn pitch_high(self: *const TICEntry) u32 {
        return bits(self.raw[3], 0, 16);
    }

    pub fn use_header_opt_control(self: *const TICEntry) u32 {
        return bits(self.raw[3], 26, 1);
    }

    pub fn depth_texture(self: *const TICEntry) u32 {
        return bits(self.raw[3], 27, 1);
    }

    pub fn max_mip_level(self: *const TICEntry) u32 {
        return bits(self.raw[3], 28, 4);
    }

    pub fn buffer_high_width_minus_one(self: *const TICEntry) u32 {
        return bits(self.raw[3], 0, 16);
    }

    pub fn width_minus_one(self: *const TICEntry) u32 {
        return bits(self.raw[4], 0, 16);
    }

    pub fn layer_base_0_2(self: *const TICEntry) u32 {
        return bits(self.raw[4], 16, 3);
    }

    pub fn srgb_conversion(self: *const TICEntry) u32 {
        return bits(self.raw[4], 22, 1);
    }

    pub fn texture_type(self: *const TICEntry) u32 {
        return bits(self.raw[4], 23, 4);
    }

    pub fn border_size(self: *const TICEntry) u32 {
        return bits(self.raw[4], 29, 3);
    }

    pub fn buffer_low_width_minus_one(self: *const TICEntry) u32 {
        return bits(self.raw[4], 0, 16);
    }

    pub fn height_minus_1(self: *const TICEntry) u32 {
        return bits(self.raw[5], 0, 16);
    }

    pub fn depth_minus_1(self: *const TICEntry) u32 {
        return bits(self.raw[5], 16, 14);
    }

    pub fn is_sparse(self: *const TICEntry) u32 {
        return bits(self.raw[5], 30, 1);
    }

    pub fn normalized_coords(self: *const TICEntry) u32 {
        return bits(self.raw[5], 31, 1);
    }

    pub fn mip_lod_bias(self: *const TICEntry) u32 {
        return bits(self.raw[6], 6, 13);
    }

    pub fn max_anisotropy(self: *const TICEntry) u32 {
        return bits(self.raw[6], 27, 3);
    }

    pub fn res_min_mip_level(self: *const TICEntry) u32 {
        return bits(self.raw[7], 0, 4);
    }

    pub fn res_max_mip_level(self: *const TICEntry) u32 {
        return bits(self.raw[7], 4, 4);
    }

    pub fn msaa_mode(self: *const TICEntry) MsaaMode {
        return @fromBackingInt(@intCast(bits(self.raw[7], 8, 4)));
    }

    pub fn min_lod_clamp(self: *const TICEntry) u32 {
        return bits(self.raw[7], 12, 12);
    }

    pub fn pitch(self: *const TICEntry) u32 {
        return self.pitch_high() << 5;
    }

    pub fn width(self: *const TICEntry) u32 {
        if (self.header_version() != HEADER_ONE_D_BUFFER) {
            return self.width_minus_one() + 1;
        }
        return ((self.buffer_high_width_minus_one() << 16) | self.buffer_low_width_minus_one()) + 1;
    }

    pub fn height(self: *const TICEntry) u32 {
        return self.height_minus_1() + 1;
    }

    pub fn depth(self: *const TICEntry) u32 {
        return self.depth_minus_1() + 1;
    }

    pub fn base_layer(self: *const TICEntry) u32 {
        return self.layer_base_0_2() | (self.layer_base_3_7() << 3) | (self.layer_base_8_10() << 8);
    }

    pub fn is_block_linear(self: *const TICEntry) bool {
        return self.header_version() == HEADER_BLOCK_LINEAR or self.header_version() == HEADER_BLOCK_LINEAR_COLOR_KEY;
    }

    pub fn is_pitch_linear(self: *const TICEntry) bool {
        return self.header_version() == HEADER_PITCH or self.header_version() == HEADER_PITCH_COLOR_KEY;
    }

    pub fn is_buffer(self: *const TICEntry) bool {
        return self.header_version() == HEADER_ONE_D_BUFFER;
    }
};

pub const TSCEntry = struct {
    raw: [8]u32 = @splat(0),

    pub fn from_words(words: *const [8]u32) TSCEntry {
        return .{ .raw = words.* };
    }

    pub fn eql(self: *const TSCEntry, other: *const TSCEntry) bool {
        return std.mem.eql(u32, &self.raw, &other.raw);
    }

    pub fn wrap_u(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 0, 3);
    }

    pub fn wrap_v(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 3, 3);
    }

    pub fn wrap_p(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 6, 3);
    }

    pub fn depth_compare_enabled(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 9, 1);
    }

    pub fn depth_compare_func(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 10, 3);
    }

    pub fn srgb_conversion(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 13, 1);
    }

    pub fn max_anisotropy_raw(self: *const TSCEntry) u32 {
        return bits(self.raw[0], 20, 3);
    }

    pub fn mag_filter(self: *const TSCEntry) u32 {
        return bits(self.raw[1], 0, 2);
    }

    pub fn min_filter(self: *const TSCEntry) u32 {
        return bits(self.raw[1], 4, 2);
    }

    pub fn mipmap_filter(self: *const TSCEntry) u32 {
        return bits(self.raw[1], 6, 2);
    }

    pub fn reduction_filter(self: *const TSCEntry) u32 {
        return bits(self.raw[1], 10, 2);
    }

    pub fn mip_lod_bias(self: *const TSCEntry) u32 {
        return bits(self.raw[1], 12, 13);
    }

    pub fn min_lod_clamp(self: *const TSCEntry) u32 {
        return bits(self.raw[2], 0, 12);
    }

    pub fn max_lod_clamp(self: *const TSCEntry) u32 {
        return bits(self.raw[2], 12, 12);
    }

    pub fn min_lod(self: *const TSCEntry) f32 {
        return @as(f32, @floatFromInt(self.min_lod_clamp())) / 256.0;
    }

    pub fn max_lod(self: *const TSCEntry) f32 {
        return @as(f32, @floatFromInt(self.max_lod_clamp())) / 256.0;
    }

    pub fn lod_bias(self: *const TSCEntry) f32 {
        const mask: u32 = 1 << 12;
        const value: i32 = @bitCast((self.mip_lod_bias() ^ mask) -% mask);
        return @as(f32, @floatFromInt(value)) / 256.0;
    }

    pub fn border_color(self: *const TSCEntry) [4]f32 {
        return .{ @bitCast(self.raw[4]), @bitCast(self.raw[5]), @bitCast(self.raw[6]), @bitCast(self.raw[7]) };
    }

    pub fn srgb_border_color(self: *const TSCEntry) [4]f32 {
        return .{ srgb_to_linear(bits(self.raw[2], 24, 8)), srgb_to_linear(bits(self.raw[3], 12, 8)), srgb_to_linear(bits(self.raw[3], 20, 8)), @bitCast(self.raw[7]) };
    }

    pub fn max_anisotropy(self: *const TSCEntry) f32 {
        const suitable_mipmap_filter = self.mipmap_filter() != 1;
        const regular_lods = self.min_lod_clamp() == 0 and self.max_lod_clamp() >= 256;
        const bilinear_filter = self.min_filter() == 2 and self.reduction_filter() == 0;
        if (self.max_anisotropy_raw() == 0 and (!suitable_mipmap_filter or !regular_lods or !bilinear_filter or self.depth_compare_enabled() != 0)) {
            return 1.0;
        }
        return @floatFromInt(@as(u32, 1) << @intCast(self.max_anisotropy_raw()));
    }
};

fn srgb_to_linear(value: u32) f32 {
    const encoded = @as(f32, @floatFromInt(value)) / 255.0;
    if (encoded <= 0.04045) {
        return encoded / 12.92;
    }
    return std.math.pow(f32, (encoded + 0.055) / 1.055, 2.4);
}
