// Port of the format part of vulkan_common/vulkan_device.cpp (GetSupportedFormat, alternatives,
// ComputeIsOptimalAstcSupported) and of SurfaceFormat in renderer_vulkan/maxwell_to_vk.cpp.
const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const surface = @import("vc_surface.zig");
const to_vk = @import("vc_maxwell_to_vk.zig");

const PixelFormat = surface.PixelFormat;

pub const FormatType = enum { linear, optimal, buffer };

pub const FormatInfo = struct { format: vulkan.VkFormat, attachable: bool, storage: bool };

// Eden settings fixed in this port (see EDEN.md): astc_recompression = Uncompressed.

var features: vulkan.VkPhysicalDeviceFeatures = undefined;
var optimal_astc_supported = false;
var ready = false;

const Cached = struct { id: vulkan.VkFormat, props: vulkan.VkFormatProperties };
var cache: [256]Cached = undefined;
var cache_len: usize = 0;

fn format_properties(format: vulkan.VkFormat) vulkan.VkFormatProperties {
    var index: usize = 0;
    while (index < cache_len) : (index += 1) {
        if (cache[index].id == format) {
            return cache[index].props;
        }
    }
    var props: vulkan.VkFormatProperties = undefined;
    vk.f.get_physical_device_format_properties.?(vk.physical_device, format, &props);
    if (cache_len < cache.len) {
        cache[cache_len] = .{ .id = format, .props = props };
        cache_len += 1;
    }
    return props;
}

fn format_features(props: vulkan.VkFormatProperties, format_type: FormatType) u32 {
    return switch (format_type) {
        .linear => props.linearTilingFeatures,
        .optimal => props.optimalTilingFeatures,
        .buffer => props.bufferFeatures,
    };
}

pub fn is_format_supported(wanted: vulkan.VkFormat, usage: u32, format_type: FormatType) bool {
    const supported = format_features(format_properties(wanted), format_type);
    return (supported & usage) == usage;
}

const ASTC_FORMATS = [_]vulkan.VkFormat{
    vulkan.VK_FORMAT_ASTC_4x4_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_4x4_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_5x4_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_5x4_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_5x5_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_5x5_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_6x5_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_6x5_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_6x6_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_6x6_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_8x5_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_8x5_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_8x6_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_8x6_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_8x8_UNORM_BLOCK,   vulkan.VK_FORMAT_ASTC_8x8_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_10x5_UNORM_BLOCK,  vulkan.VK_FORMAT_ASTC_10x5_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_10x6_UNORM_BLOCK,  vulkan.VK_FORMAT_ASTC_10x6_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_10x8_UNORM_BLOCK,  vulkan.VK_FORMAT_ASTC_10x8_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_10x10_UNORM_BLOCK, vulkan.VK_FORMAT_ASTC_10x10_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_12x10_UNORM_BLOCK, vulkan.VK_FORMAT_ASTC_12x10_SRGB_BLOCK,
    vulkan.VK_FORMAT_ASTC_12x12_UNORM_BLOCK, vulkan.VK_FORMAT_ASTC_12x12_SRGB_BLOCK,
};

fn compute_is_optimal_astc_supported() bool {
    if (features.textureCompressionASTC_LDR == 0) {
        return false;
    }
    const usage: u32 = vulkan.VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT | vulkan.VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT |
        vulkan.VK_FORMAT_FEATURE_TRANSFER_SRC_BIT | vulkan.VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
    for (ASTC_FORMATS) |format| {
        if ((format_properties(format).optimalTilingFeatures & usage) != usage) {
            return false;
        }
    }
    return true;
}

pub fn init() void {
    vk.f.get_physical_device_features.?(vk.physical_device, &features);
    optimal_astc_supported = compute_is_optimal_astc_supported();
    ready = true;
}

pub fn is_optimal_astc_supported() bool {
    return optimal_astc_supported;
}

pub fn is_optimal_bcn_supported() bool {
    return features.textureCompressionBC != 0;
}

pub fn is_optimal_etc2_supported() bool {
    return features.textureCompressionETC2 != 0;
}

// Alternatives:: tables of vulkan_device.cpp, zero terminated like Eden.
fn format_alternatives(format: vulkan.VkFormat) ?[]const vulkan.VkFormat {
    return switch (format) {
        vulkan.VK_FORMAT_S8_UINT => &.{ vulkan.VK_FORMAT_D16_UNORM_S8_UINT, vulkan.VK_FORMAT_D24_UNORM_S8_UINT, vulkan.VK_FORMAT_D32_SFLOAT_S8_UINT },
        vulkan.VK_FORMAT_D24_UNORM_S8_UINT => &.{ vulkan.VK_FORMAT_D32_SFLOAT_S8_UINT, vulkan.VK_FORMAT_D16_UNORM_S8_UINT },
        vulkan.VK_FORMAT_X8_D24_UNORM_PACK32 => &.{ vulkan.VK_FORMAT_D32_SFLOAT, vulkan.VK_FORMAT_D16_UNORM },
        vulkan.VK_FORMAT_D16_UNORM_S8_UINT => &.{ vulkan.VK_FORMAT_D24_UNORM_S8_UINT, vulkan.VK_FORMAT_D32_SFLOAT_S8_UINT },
        vulkan.VK_FORMAT_B5G6R5_UNORM_PACK16 => &.{vulkan.VK_FORMAT_R5G6B5_UNORM_PACK16},
        vulkan.VK_FORMAT_R4G4_UNORM_PACK8 => &.{vulkan.VK_FORMAT_R8_UNORM},
        vulkan.VK_FORMAT_R16G16B16_SFLOAT => &.{vulkan.VK_FORMAT_R16G16B16A16_SFLOAT},
        vulkan.VK_FORMAT_R16G16B16_SSCALED => &.{vulkan.VK_FORMAT_R16G16B16A16_SSCALED},
        vulkan.VK_FORMAT_R8G8B8_SSCALED => &.{vulkan.VK_FORMAT_R8G8B8A8_SSCALED},
        vulkan.VK_FORMAT_R32G32B32_SFLOAT => &.{vulkan.VK_FORMAT_R32G32B32A32_SFLOAT},
        vulkan.VK_FORMAT_A4B4G4R4_UNORM_PACK16_EXT => &.{vulkan.VK_FORMAT_R4G4B4A4_UNORM_PACK16},
        vulkan.VK_FORMAT_B10G11R11_UFLOAT_PACK32 => &.{ vulkan.VK_FORMAT_R16G16B16A16_SFLOAT, vulkan.VK_FORMAT_A8B8G8R8_SRGB_PACK32 },
        else => null,
    };
}

pub fn get_supported_format(wanted: vulkan.VkFormat, usage: u32, format_type: FormatType) vulkan.VkFormat {
    if (is_format_supported(wanted, usage, format_type)) {
        return wanted;
    }
    if (format_alternatives(wanted)) |list| {
        for (list) |alternative| {
            if (is_format_supported(alternative, usage, format_type)) {
                return alternative;
            }
        }
    }
    // Eden logs an error and returns the wanted format.
    return wanted;
}

fn is_zeta_format(pixel_format: PixelFormat) bool {
    const value = @backingInt(pixel_format);
    return value >= surface.MAX_COLOR_FORMAT and value < surface.MAX_DEPTH_STENCIL_FORMAT;
}

// maxwell_to_vk.cpp SurfaceFormat.
pub fn surface_format(format_type: FormatType, with_srgb: bool, pixel_format: PixelFormat) FormatInfo {
    var tuple = to_vk.surface_format_tuple(pixel_format);
    const is_srgb = with_srgb and surface.is_srgb(pixel_format);

    // Transcode on hardware that doesn't support ASTC natively (astc_recompression = Uncompressed).
    if (!is_optimal_astc_supported() and surface.is_astc(pixel_format)) {
        if (is_srgb) {
            tuple.format = vulkan.VK_FORMAT_A8B8G8R8_SRGB_PACK32;
        } else {
            tuple.format = vulkan.VK_FORMAT_A8B8G8R8_UNORM_PACK32;
            tuple.usage |= to_vk.USAGE_STORAGE;
        }
    }
    if (!is_optimal_bcn_supported() and surface.is_bcn(pixel_format)) {
        tuple.format = switch (pixel_format) {
            .BC4_SNORM => vulkan.VK_FORMAT_R8_SNORM,
            .BC4_UNORM => vulkan.VK_FORMAT_R8_UNORM,
            .BC5_SNORM => vulkan.VK_FORMAT_R8G8_SNORM,
            .BC5_UNORM => vulkan.VK_FORMAT_R8G8_UNORM,
            .BC6H_SFLOAT, .BC6H_UFLOAT => vulkan.VK_FORMAT_R16G16B16A16_SFLOAT,
            else => if (is_srgb) vulkan.VK_FORMAT_A8B8G8R8_SRGB_PACK32 else vulkan.VK_FORMAT_A8B8G8R8_UNORM_PACK32,
        };
    } else if (!is_optimal_etc2_supported() and surface.is_etc2(pixel_format)) {
        tuple.format = switch (pixel_format) {
            .EAC_R11_SNORM => vulkan.VK_FORMAT_R8_SNORM,
            .EAC_R11_UNORM => vulkan.VK_FORMAT_R8_UNORM,
            .EAC_R11G11_SNORM => vulkan.VK_FORMAT_R8G8_SNORM,
            .EAC_R11G11_UNORM => vulkan.VK_FORMAT_R8G8_UNORM,
            else => if (is_srgb) vulkan.VK_FORMAT_A8B8G8R8_SRGB_PACK32 else vulkan.VK_FORMAT_A8B8G8R8_UNORM_PACK32,
        };
    }

    const attachable = (tuple.usage & to_vk.USAGE_ATTACHABLE) != 0;
    const storage = (tuple.usage & to_vk.USAGE_STORAGE) != 0;
    var usage: u32 = 0;
    switch (format_type) {
        .buffer => usage = vulkan.VK_FORMAT_FEATURE_STORAGE_TEXEL_BUFFER_BIT | vulkan.VK_FORMAT_FEATURE_UNIFORM_TEXEL_BUFFER_BIT,
        .linear, .optimal => {
            usage = vulkan.VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT | vulkan.VK_FORMAT_FEATURE_TRANSFER_DST_BIT | vulkan.VK_FORMAT_FEATURE_TRANSFER_SRC_BIT;
            if (attachable) {
                usage |= if (is_zeta_format(pixel_format)) vulkan.VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT else vulkan.VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT;
            }
            if (storage) {
                usage |= vulkan.VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT;
            }
        },
    }
    return .{ .format = get_supported_format(tuple.format, usage, format_type), .attachable = attachable, .storage = storage };
}

test "analyze" {
    std.testing.refAllDecls(@This());
}
