// Vulkan side of the texture cache: port of renderer_vulkan/vk_texture_cache.cpp (Image, ImageView,
// MakeImageCreateInfo, UploadMemory, DownloadMemory, CopyImage). Implements vc_texture_cache.Hooks.
// Images live in VK_IMAGE_LAYOUT_GENERAL like Eden's, so every transfer brackets itself with barriers.
const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const surface = @import("vc_surface.zig");
const types = @import("vc_types.zig");
const dev = @import("vc_device_formats.zig");
const image_info = @import("vc_image_info.zig");
const image_base = @import("vc_image_base.zig");
const image_view = @import("vc_image_view.zig");
const blit = @import("vc_blit_image.zig");

const PixelFormat = surface.PixelFormat;
const ImageInfo = image_info.ImageInfo;

pub const HostImage = struct {
    handle: vulkan.VkImage = null,
    memory: vulkan.VkDeviceMemory = null,
    format: vulkan.VkFormat = 0,
    aspect_mask: u32 = 0,
    usage: u32 = 0,
    levels: u32 = 1,
    layers: u32 = 1,
    pixel_format: PixelFormat = .invalid,
    samples: u32 = 1,
    width: u32 = 1,
    height: u32 = 1,
    depth: u32 = 1,
};

pub const VIEW_TYPES = 9;

pub const HostView = struct {
    // Indexed by Shader::TextureType order of Eden: Color1D, ColorArray1D, Color2D, ColorArray2D,
    // Color3D, ColorCube, ColorArrayCube (see the view_slot constants).
    views: [7]vulkan.VkImageView = @splat(null),
    render_target: vulkan.VkImageView = null,
    image: vulkan.VkImage = null,
    format: vulkan.VkFormat = 0,
    aspect_mask: u32 = 0,
    range: types.SubresourceRange = .{},
    swizzle: vulkan.VkComponentMapping = .{ .r = 0, .g = 0, .b = 0, .a = 0 },
};

pub const SLOT_1D = 0;
pub const SLOT_ARRAY_1D = 1;
pub const SLOT_2D = 2;
pub const SLOT_ARRAY_2D = 3;
pub const SLOT_3D = 4;
pub const SLOT_CUBE = 5;
pub const SLOT_ARRAY_CUBE = 6;

fn convert_image_type(image_type: types.ImageType) vulkan.VkImageType {
    return switch (image_type) {
        .e1d => vulkan.VK_IMAGE_TYPE_1D,
        .e2d, .linear => vulkan.VK_IMAGE_TYPE_2D,
        .e3d => vulkan.VK_IMAGE_TYPE_3D,
        .buffer => @panic("image type error"),
    };
}

fn convert_sample_count(count: u32) vulkan.VkSampleCountFlagBits {
    return switch (count) {
        1 => vulkan.VK_SAMPLE_COUNT_1_BIT,
        2 => vulkan.VK_SAMPLE_COUNT_2_BIT,
        4 => vulkan.VK_SAMPLE_COUNT_4_BIT,
        8 => vulkan.VK_SAMPLE_COUNT_8_BIT,
        16 => vulkan.VK_SAMPLE_COUNT_16_BIT,
        else => @panic("sample count error"),
    };
}

fn image_usage_flags(info: dev.FormatInfo, format: PixelFormat, allow_storage: bool) u32 {
    var usage: u32 = vulkan.VK_IMAGE_USAGE_TRANSFER_SRC_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT;
    if (info.attachable) {
        switch (surface.get_format_type(format)) {
            .color_texture => usage |= vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
            .depth, .stencil, .depth_stencil => usage |= vulkan.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT,
            else => @panic("surface type error"),
        }
    }
    if (info.storage and allow_storage) {
        usage |= vulkan.VK_IMAGE_USAGE_STORAGE_BIT;
    }
    return usage;
}

pub fn image_aspect_mask(format: PixelFormat) u32 {
    return switch (surface.get_format_type(format)) {
        .color_texture => vulkan.VK_IMAGE_ASPECT_COLOR_BIT,
        .depth => vulkan.VK_IMAGE_ASPECT_DEPTH_BIT,
        .stencil => vulkan.VK_IMAGE_ASPECT_STENCIL_BIT,
        .depth_stencil => vulkan.VK_IMAGE_ASPECT_DEPTH_BIT | vulkan.VK_IMAGE_ASPECT_STENCIL_BIT,
        else => @panic("surface type error"),
    };
}

// SwizzleSource values of Eden: Zero 0, R 2, G 3, B 4, A 5, OneInt 6, OneFloat 7.
fn component_swizzle(source: u8) vulkan.VkComponentSwizzle {
    return switch (source) {
        0 => vulkan.VK_COMPONENT_SWIZZLE_ZERO,
        image_view.SWIZZLE_R => vulkan.VK_COMPONENT_SWIZZLE_R,
        image_view.SWIZZLE_G => vulkan.VK_COMPONENT_SWIZZLE_G,
        image_view.SWIZZLE_B => vulkan.VK_COMPONENT_SWIZZLE_B,
        image_view.SWIZZLE_A => vulkan.VK_COMPONENT_SWIZZLE_A,
        6, 7 => vulkan.VK_COMPONENT_SWIZZLE_ONE,
        else => @panic("swizzle error"),
    };
}

fn convert_green_red(value: u8) u8 {
    return if (value == image_view.SWIZZLE_G) image_view.SWIZZLE_R else value;
}

fn swap_blue_red(value: u8) u8 {
    return switch (value) {
        image_view.SWIZZLE_R => image_view.SWIZZLE_B,
        image_view.SWIZZLE_B => image_view.SWIZZLE_R,
        else => value,
    };
}

fn swap_green_red(value: u8) u8 {
    return switch (value) {
        image_view.SWIZZLE_R => image_view.SWIZZLE_G,
        image_view.SWIZZLE_G => image_view.SWIZZLE_R,
        else => value,
    };
}

// SwapSpecial of Eden: A5B5G5R1 is stored with the alpha bit in the lowest position.
fn swap_special(value: u8) u8 {
    return switch (value) {
        image_view.SWIZZLE_R => image_view.SWIZZLE_A,
        image_view.SWIZZLE_G => image_view.SWIZZLE_B,
        image_view.SWIZZLE_B => image_view.SWIZZLE_G,
        image_view.SWIZZLE_A => image_view.SWIZZLE_R,
        else => value,
    };
}

fn try_transform_swizzle_if_needed(format: PixelFormat, swizzle: *[4]u8, emulate_bgr565: bool, emulate_a4b4g4r4: bool) void {
    switch (format) {
        .A1B5G5R5_UNORM => for (swizzle) |*s| {
            s.* = swap_blue_red(s.*);
        },
        .B5G6R5_UNORM => if (emulate_bgr565) {
            for (swizzle) |*s| {
                s.* = swap_blue_red(s.*);
            }
        },
        .A5B5G5R1_UNORM => for (swizzle) |*s| {
            s.* = swap_special(s.*);
        },
        .G4R4_UNORM => for (swizzle) |*s| {
            s.* = swap_green_red(s.*);
        },
        .A4B4G4R4_UNORM => if (emulate_a4b4g4r4) {
            std.mem.reverse(u8, swizzle);
        },
        else => {},
    }
}

fn image_view_aspect_mask(info: *const image_view.ImageViewInfo) u32 {
    if (info.is_render_target()) {
        return image_aspect_mask(info.format);
    }
    const sources = [4]u8{ info.x_source, info.y_source, info.z_source, info.w_source };
    var any_r = false;
    for (sources) |s| {
        if (s == image_view.SWIZZLE_R) any_r = true;
    }
    return switch (info.format) {
        .D24_UNORM_S8_UINT, .D32_FLOAT_S8_UINT => if (any_r) vulkan.VK_IMAGE_ASPECT_DEPTH_BIT else vulkan.VK_IMAGE_ASPECT_STENCIL_BIT,
        .S8_UINT_D24_UNORM => if (any_r) vulkan.VK_IMAGE_ASPECT_STENCIL_BIT else vulkan.VK_IMAGE_ASPECT_DEPTH_BIT,
        .D16_UNORM, .D32_FLOAT, .X8_D24_UNORM => vulkan.VK_IMAGE_ASPECT_DEPTH_BIT,
        .S8_UINT => vulkan.VK_IMAGE_ASPECT_STENCIL_BIT,
        else => vulkan.VK_IMAGE_ASPECT_COLOR_BIT,
    };
}

// Eden: !device.IsExt4444FormatsSupported() / MustEmulateBGR565. This port assumes the Vulkan 1.3
// devices we run on support VK_EXT_4444_formats and B5G6R5 natively; it is queried below.
fn must_emulate_bgr565() bool {
    return !dev.is_format_supported(vulkan.VK_FORMAT_B5G6R5_UNORM_PACK16, vulkan.VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT, .optimal);
}

fn ext_4444_supported() bool {
    return dev.is_format_supported(vulkan.VK_FORMAT_A4B4G4R4_UNORM_PACK16_EXT, vulkan.VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT, .optimal);
}

fn make_image_create_info(info: *const ImageInfo) vulkan.VkImageCreateInfo {
    const format_info = dev.surface_format(.optimal, false, info.format);
    // Eden adds the view formats of the image (MUTABLE_FORMAT with a format list); every image here may be viewed in sibling formats.
    var flags: u32 = vulkan.VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT | vulkan.VK_IMAGE_CREATE_EXTENDED_USAGE_BIT;
    if (info.type == .e2d and info.resources.layers >= 6 and info.size.width == info.size.height) {
        flags |= vulkan.VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT;
    }
    if (info.type == .e3d) {
        flags |= vulkan.VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT;
    }
    var create = std.mem.zeroes(vulkan.VkImageCreateInfo);
    create.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    create.flags = flags;
    create.imageType = convert_image_type(info.type);
    create.format = format_info.format;
    // Multisampled images are stored with the sample grid folded into the size (SamplesLog2 of Eden);
    // this port keeps the guest size and the real sample count, see EDEN.md.
    create.extent = .{ .width = info.size.width, .height = info.size.height, .depth = info.size.depth };
    create.mipLevels = @intCast(info.resources.levels);
    create.arrayLayers = @intCast(info.resources.layers);
    create.samples = convert_sample_count(info.num_samples);
    create.tiling = vulkan.VK_IMAGE_TILING_OPTIMAL;
    create.usage = image_usage_flags(format_info, info.format, info.num_samples == 1);
    create.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    create.initialLayout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED;
    return create;
}

fn full_range(image: *const HostImage) vulkan.VkImageSubresourceRange {
    return .{ .aspectMask = image.aspect_mask, .baseMipLevel = 0, .levelCount = image.levels, .baseArrayLayer = 0, .layerCount = image.layers };
}

fn barrier(image: *const HostImage, old_layout: vulkan.VkImageLayout, new_layout: vulkan.VkImageLayout, src_access: u32, dst_access: u32) void {
    var b = std.mem.zeroes(vulkan.VkImageMemoryBarrier);
    b.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    b.srcAccessMask = src_access;
    b.dstAccessMask = dst_access;
    b.oldLayout = old_layout;
    b.newLayout = new_layout;
    b.srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    b.dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    b.image = image.handle;
    b.subresourceRange = full_range(image);
    vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, null, 0, null, 1, &b);
}

const ALL_WRITES: u32 = vulkan.VK_ACCESS_SHADER_WRITE_BIT | vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT | vulkan.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT | vulkan.VK_ACCESS_TRANSFER_WRITE_BIT;
const ALL_ACCESS: u32 = ALL_WRITES | vulkan.VK_ACCESS_SHADER_READ_BIT | vulkan.VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | vulkan.VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT | vulkan.VK_ACCESS_TRANSFER_READ_BIT;

pub fn create_image(info: *const ImageInfo) *HostImage {
    const host = std.heap.page_allocator.create(HostImage) catch @panic("memory error");
    host.* = .{};
    host.pixel_format = info.format;
    host.samples = info.num_samples;
    host.width = info.size.width;
    host.height = info.size.height;
    host.depth = info.size.depth;
    host.levels = @intCast(info.resources.levels);
    host.layers = @intCast(info.resources.layers);
    host.aspect_mask = image_aspect_mask(info.format);
    var create = make_image_create_info(info);
    host.format = create.format;
    host.usage = create.usage;
    vk.check(vk.f.create_image.?(vk.device, &create, null, &host.handle), "Vulkan image error");
    var requirements: vulkan.VkMemoryRequirements = undefined;
    vk.f.get_image_memory_requirements.?(vk.device, host.handle, &requirements);
    var allocate = std.mem.zeroes(vulkan.VkMemoryAllocateInfo);
    allocate.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate.allocationSize = requirements.size;
    allocate.memoryTypeIndex = vk.find_memory_type(requirements.memoryTypeBits, vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    vk.check(vk.f.allocate_memory.?(vk.device, &allocate, null, &host.memory), "Vulkan image memory error");
    vk.check(vk.f.bind_image_memory.?(vk.device, host.handle, host.memory, 0), "Vulkan image bind error");
    // TransitionImageLayout: every image lives in GENERAL.
    vk.begin();
    barrier(host, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, vulkan.VK_IMAGE_LAYOUT_GENERAL, 0, ALL_ACCESS);
    return host;
}

pub fn destroy_image(host: *HostImage) void {
    vk.f.destroy_image.?(vk.device, host.handle, null);
    vk.f.free_memory.?(vk.device, host.memory, null);
    std.heap.page_allocator.destroy(host);
}

fn view_type_of(slot: usize) vulkan.VkImageViewType {
    return switch (slot) {
        SLOT_1D => vulkan.VK_IMAGE_VIEW_TYPE_1D,
        SLOT_ARRAY_1D => vulkan.VK_IMAGE_VIEW_TYPE_1D_ARRAY,
        SLOT_2D => vulkan.VK_IMAGE_VIEW_TYPE_2D,
        SLOT_ARRAY_2D => vulkan.VK_IMAGE_VIEW_TYPE_2D_ARRAY,
        SLOT_3D => vulkan.VK_IMAGE_VIEW_TYPE_3D,
        SLOT_CUBE => vulkan.VK_IMAGE_VIEW_TYPE_CUBE,
        else => vulkan.VK_IMAGE_VIEW_TYPE_CUBE_ARRAY,
    };
}

// ImageView::ImageView(runtime, info, image_id, image) of Eden.
pub fn create_view(info: *const image_view.ImageViewInfo, image: *const HostImage) *HostView {
    const host = std.heap.page_allocator.create(HostView) catch @panic("memory error");
    host.* = .{};
    const aspect_mask = image_view_aspect_mask(info);
    var swizzle = [4]u8{ image_view.SWIZZLE_R, image_view.SWIZZLE_G, image_view.SWIZZLE_B, image_view.SWIZZLE_A };
    if (!info.is_render_target()) {
        swizzle = .{ info.x_source, info.y_source, info.z_source, info.w_source };
        try_transform_swizzle_if_needed(info.format, &swizzle, must_emulate_bgr565(), !ext_4444_supported());
        if ((aspect_mask & (vulkan.VK_IMAGE_ASPECT_DEPTH_BIT | vulkan.VK_IMAGE_ASPECT_STENCIL_BIT)) != 0) {
            for (&swizzle) |*s| {
                s.* = convert_green_red(s.*);
                // SanitizeDepthStencilSwizzle: swizzle One is not supported on depth/stencil views.
                if (s.* == 6 or s.* == 7) s.* = 0;
            }
        }
    }
    const format_info = dev.surface_format(.optimal, true, info.format);
    host.image = image.handle;
    host.format = format_info.format;
    host.aspect_mask = aspect_mask;
    host.range = info.range;
    host.swizzle = .{ .r = component_swizzle(swizzle[0]), .g = component_swizzle(swizzle[1]), .b = component_swizzle(swizzle[2]), .a = component_swizzle(swizzle[3]) };

    const requested = image_usage_flags(format_info, info.format, true);
    var usage_info = std.mem.zeroes(vulkan.VkImageViewUsageCreateInfo);
    usage_info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO;
    usage_info.usage = requested & image.usage;

    var create = std.mem.zeroes(vulkan.VkImageViewCreateInfo);
    create.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    create.pNext = &usage_info;
    create.image = image.handle;
    create.format = format_info.format;
    create.components = host.swizzle;
    create.subresourceRange = .{
        .aspectMask = aspect_mask,
        .baseMipLevel = @intCast(info.range.base.level),
        .levelCount = @intCast(info.range.extent.levels),
        .baseArrayLayer = @intCast(info.range.base.layer),
        .layerCount = @intCast(info.range.extent.layers),
    };

    switch (info.type) {
        .e1d, .e1d_array => {
            host.views[SLOT_1D] = make_view(&create, SLOT_1D, 1);
            host.views[SLOT_ARRAY_1D] = make_view(&create, SLOT_ARRAY_1D, null);
            host.render_target = host.views[SLOT_ARRAY_1D];
        },
        .e2d, .e2d_array, .rect => {
            host.views[SLOT_2D] = make_view(&create, SLOT_2D, 1);
            host.views[SLOT_ARRAY_2D] = make_view(&create, SLOT_ARRAY_2D, null);
            host.render_target = host.views[SLOT_ARRAY_2D];
        },
        .e3d => {
            host.views[SLOT_3D] = make_view(&create, SLOT_3D, null);
            host.render_target = host.views[SLOT_3D];
        },
        .cube, .cube_array => {
            host.views[SLOT_CUBE] = make_view(&create, SLOT_CUBE, 6);
            host.views[SLOT_ARRAY_CUBE] = make_view(&create, SLOT_ARRAY_CUBE, null);
        },
        .buffer => @panic("buffer view error"),
    }
    return host;
}

fn make_view(base: *const vulkan.VkImageViewCreateInfo, slot: usize, layers: ?u32) vulkan.VkImageView {
    var create = base.*;
    create.viewType = view_type_of(slot);
    if (layers) |count| {
        create.subresourceRange.layerCount = count;
    }
    var handle: vulkan.VkImageView = null;
    vk.check(vk.f.create_image_view.?(vk.device, &create, null, &handle), "Vulkan image view error");
    return handle;
}

pub fn destroy_view(host: *HostView) void {
    for (host.views) |handle| {
        if (handle != null) {
            vk.f.destroy_image_view.?(vk.device, handle, null);
        }
    }
    std.heap.page_allocator.destroy(host);
}

// Submitting goes through the renderer (it owns the ring and descriptor pool of each command buffer).
fn default_finish() void {
    vk.submit();
    vk.wait_all();
}

pub var finish_fn: *const fn () void = &default_finish;

// Staging buffer shared by uploads and downloads (Eden: StagingBufferPool).
var staging: ?vk.Buffer = null;

fn staging_buffer(size: usize) *vk.Buffer {
    if (staging) |*existing| {
        if (existing.size >= size) {
            return existing;
        }
        finish_fn();
        vk.f.destroy_buffer.?(vk.device, existing.handle, null);
        vk.f.free_memory.?(vk.device, existing.memory, null);
    }
    var wanted: usize = 1 << 20;
    while (wanted < size) wanted <<= 1;
    staging = vk.create_buffer(wanted, vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    return &staging.?;
}

fn make_buffer_image_copies(host: *const HostImage, copies: []const types.BufferImageCopy, out: []vulkan.VkBufferImageCopy) void {
    for (copies, 0..) |copy, index| {
        out[index] = .{
            .bufferOffset = copy.buffer_offset,
            .bufferRowLength = copy.buffer_row_length,
            .bufferImageHeight = copy.buffer_image_height,
            .imageSubresource = .{
                .aspectMask = host.aspect_mask,
                .mipLevel = @intCast(copy.image_subresource.base_level),
                .baseArrayLayer = @intCast(copy.image_subresource.base_layer),
                .layerCount = @intCast(copy.image_subresource.num_layers),
            },
            .imageOffset = .{ .x = copy.image_offset.x, .y = copy.image_offset.y, .z = copy.image_offset.z },
            .imageExtent = .{ .width = copy.image_extent.width, .height = copy.image_extent.height, .depth = copy.image_extent.depth },
        };
    }
}

const MAX_COPIES = 4096;
var copy_scratch: [MAX_COPIES]vulkan.VkBufferImageCopy = undefined;

pub fn upload(host: *const HostImage, copies: []const types.BufferImageCopy, data: []const u8) void {
    if (copies.len > MAX_COPIES) @panic("upload copies error");
    const buffer = staging_buffer(data.len);
    // Earlier work may still read the staging buffer: the single command buffer order covers it,
    // but a previous submit could be in flight, so wait for it before overwriting.
    finish_fn();
    @memcpy(buffer.mapped[0..data.len], data);
    make_buffer_image_copies(host, copies, copy_scratch[0..copies.len]);
    vk.begin();
    barrier(host, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, ALL_WRITES, vulkan.VK_ACCESS_TRANSFER_WRITE_BIT);
    vk.f.cmd_copy_buffer_to_image.?(vk.cmd, buffer.handle, host.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, @intCast(copies.len), &copy_scratch);
    barrier(host, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_ACCESS_TRANSFER_WRITE_BIT, ALL_ACCESS);
}

pub fn download(host: *const HostImage, copies: []const types.BufferImageCopy, out: []u8) void {
    if (copies.len > MAX_COPIES) @panic("download copies error");
    const buffer = staging_buffer(out.len);
    make_buffer_image_copies(host, copies, copy_scratch[0..copies.len]);
    vk.begin();
    barrier(host, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, ALL_WRITES, vulkan.VK_ACCESS_TRANSFER_READ_BIT);
    vk.f.cmd_copy_image_to_buffer.?(vk.cmd, host.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer.handle, @intCast(copies.len), &copy_scratch);
    barrier(host, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_GENERAL, 0, ALL_ACCESS);
    finish_fn();
    @memcpy(out, buffer.mapped[0..out.len]);
}

// TextureCacheRuntime::CopyImage for size compatible formats.
pub fn copy_image(dst: *const HostImage, src: *const HostImage, copies: []const types.ImageCopy) void {
    if (copies.len > MAX_COPIES) @panic("copy copies error");
    // As per the size-compatible formats section of Vulkan, copy images that are not size compatible through ReinterpretImage.
    if (surface.bytes_per_block(src.pixel_format) != surface.bytes_per_block(dst.pixel_format)) {
        const bpp_src = surface.bytes_per_block(src.pixel_format) / surface.default_block_width(src.pixel_format);
        const bpp_dst = surface.bytes_per_block(dst.pixel_format) / surface.default_block_width(dst.pixel_format);
        // Copy the whole image, clamped to the texels the source can provide.
        const one_copy = [1]types.ImageCopy{.{
            .extent = .{
                .width = @min(dst.width, src.width * bpp_src / bpp_dst),
                .height = @min(dst.height, src.height),
                .depth = @min(dst.depth, src.depth),
            },
        }};
        return reinterpret_image(dst, src, &one_copy);
    }
    const aspect = dst.aspect_mask;
    var vk_copies: [256]vulkan.VkImageCopy = undefined;
    var done: usize = 0;
    vk.begin();
    barrier(src, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, ALL_WRITES, vulkan.VK_ACCESS_TRANSFER_READ_BIT);
    barrier(dst, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, ALL_WRITES, vulkan.VK_ACCESS_TRANSFER_WRITE_BIT);
    while (done < copies.len) {
        const count = @min(copies.len - done, vk_copies.len);
        for (copies[done .. done + count], 0..) |copy, index| {
            vk_copies[index] = .{
                .srcSubresource = .{ .aspectMask = aspect, .mipLevel = @intCast(copy.src_subresource.base_level), .baseArrayLayer = @intCast(copy.src_subresource.base_layer), .layerCount = @intCast(copy.src_subresource.num_layers) },
                .srcOffset = .{ .x = copy.src_offset.x, .y = copy.src_offset.y, .z = copy.src_offset.z },
                .dstSubresource = .{ .aspectMask = aspect, .mipLevel = @intCast(copy.dst_subresource.base_level), .baseArrayLayer = @intCast(copy.dst_subresource.base_layer), .layerCount = @intCast(copy.dst_subresource.num_layers) },
                .dstOffset = .{ .x = copy.dst_offset.x, .y = copy.dst_offset.y, .z = copy.dst_offset.z },
                .extent = .{ .width = copy.extent.width, .height = copy.extent.height, .depth = copy.extent.depth },
            };
        }
        vk.f.cmd_copy_image.?(vk.cmd, src.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, dst.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, @intCast(count), &vk_copies);
        done += count;
    }
    barrier(src, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_GENERAL, 0, ALL_ACCESS);
    barrier(dst, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_ACCESS_TRANSFER_WRITE_BIT, ALL_ACCESS);
}

// TextureCacheRuntime::ShouldReinterpret: without VK_EXT_shader_stencil_export depth/stencil formats cannot be converted by shaders.
pub fn should_reinterpret(dst: *const HostImage, src: *const HostImage) bool {
    if (!blit.stencil_export_supported and (surface.get_format_type(dst.pixel_format) == .depth_stencil or surface.get_format_type(src.pixel_format) == .depth_stencil)) {
        return true;
    }
    return dst.pixel_format == .D32_FLOAT_S8_UINT or src.pixel_format == .D32_FLOAT_S8_UINT;
}

// Temporary buffer for ReinterpretImage (GetTemporaryBuffer: one buffer per power of two).
var temporary: ?vk.Buffer = null;

fn temporary_buffer(size: usize) *vk.Buffer {
    if (temporary) |*existing| {
        if (existing.size >= size) {
            return existing;
        }
        finish_fn();
        vk.f.destroy_buffer.?(vk.device, existing.handle, null);
        vk.f.free_memory.?(vk.device, existing.memory, null);
    }
    var wanted: usize = 1 << 16;
    while (wanted < size) wanted <<= 1;
    temporary = vk.create_buffer(wanted, vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    return &temporary.?;
}

fn image_copy_to_buffer_image(copy: types.ImageCopy, is_src: bool, aspect: u32) vulkan.VkBufferImageCopy {
    const layers = if (is_src) copy.src_subresource else copy.dst_subresource;
    const offset = if (is_src) copy.src_offset else copy.dst_offset;
    return .{
        .bufferOffset = 0,
        .bufferRowLength = 0,
        .bufferImageHeight = 0,
        .imageSubresource = .{ .aspectMask = aspect, .mipLevel = @intCast(layers.base_level), .baseArrayLayer = @intCast(layers.base_layer), .layerCount = @intCast(layers.num_layers) },
        .imageOffset = .{ .x = offset.x, .y = offset.y, .z = offset.z },
        .imageExtent = .{ .width = copy.extent.width, .height = copy.extent.height, .depth = copy.extent.depth },
    };
}

// TextureCacheRuntime::ReinterpretImage: copies through a buffer, so the texels are reinterpreted bit by bit.
pub fn reinterpret_image(dst: *const HostImage, src: *const HostImage, copies: []const types.ImageCopy) void {
    if (copies.len > MAX_COPIES) @panic("reinterpret copies error");
    var in_copies: [256]vulkan.VkBufferImageCopy = undefined;
    var out_copies: [256]vulkan.VkBufferImageCopy = undefined;
    const count = @min(copies.len, in_copies.len);
    const bpp_in = surface.bytes_per_block(src.pixel_format) / surface.default_block_width(src.pixel_format);
    const bpp_out = surface.bytes_per_block(dst.pixel_format) / surface.default_block_width(dst.pixel_format);
    const img_bpp = surface.bytes_per_block(dst.pixel_format);
    var total_size: usize = 0;
    for (copies[0..count], 0..) |copy, index| {
        var scaled = copy;
        scaled.src_offset.x = @intCast(bpp_out * @as(u32, @intCast(copy.src_offset.x)) / bpp_in);
        scaled.extent.width = bpp_out * copy.extent.width / bpp_in;
        in_copies[index] = image_copy_to_buffer_image(scaled, true, src.aspect_mask);
        out_copies[index] = image_copy_to_buffer_image(copy, false, dst.aspect_mask);
        total_size += copy.extent.width * copy.extent.height * copy.extent.depth * img_bpp;
    }
    const buffer = temporary_buffer(@max(total_size, 16));
    vk.begin();
    barrier(src, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, ALL_WRITES, vulkan.VK_ACCESS_TRANSFER_READ_BIT);
    vk.f.cmd_copy_image_to_buffer.?(vk.cmd, src.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer.handle, @intCast(count), &in_copies);
    barrier(src, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_ACCESS_TRANSFER_READ_BIT, ALL_ACCESS);
    barrier(dst, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, ALL_WRITES, vulkan.VK_ACCESS_TRANSFER_WRITE_BIT);
    vk.f.cmd_copy_buffer_to_image.?(vk.cmd, buffer.handle, dst.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, @intCast(count), &out_copies);
    barrier(dst, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_ACCESS_TRANSFER_WRITE_BIT, ALL_ACCESS);
}

// TextureCache::CopyImage for formats of different surface type: shader conversion, or ReinterpretImage when shaders cannot.
pub fn copy_image_convert(dst: *const HostImage, src: *const HostImage, copies: []const types.ImageCopy) void {
    if (should_reinterpret(dst, src)) {
        return reinterpret_image(dst, src, copies);
    }
    for (copies) |copy| {
        blit.convert_image(dst, src, copy);
    }
}

pub fn finish() void {
    finish_fn();
    blit.release_temporaries();
}

test "analyze" {
    std.testing.refAllDecls(@This());
}
