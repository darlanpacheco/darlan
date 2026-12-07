const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const memory_module = @import("memory.zig");
const kernel = @import("kernel.zig");
const nvdrv = @import("nvdrv.zig");
const shader = @import("shader.zig");
const spirv_module = @import("spirv.zig");
const global_memory = @import("global_memory_pass.zig");
const position_pass = @import("position_pass.zig");
const blocklinear = @import("blocklinear.zig");
const astc = @import("astc.zig");
const vc = @import("vc_runtime.zig");
const vc_vk = @import("vc_vk_texture.zig");
const vc_info = @import("vc_image_info.zig");
const vc_texture = @import("vc_texture.zig");
const vc_surface = @import("vc_surface.zig");

const TARGET_SLOTS: usize = 128;
const TEXTURE_SLOTS: usize = 128;
const SHADER_SLOTS: usize = 64;
const PIPELINE_SLOTS: usize = 128;
const SAMPLER_SLOTS: usize = 32;
const RING_SIZE: usize = 256 << 20;
const RING_PART: usize = RING_SIZE / vk.SLOTS;
const BATCH_DRAWS: u32 = 512;
var batch_draws: u32 = 0;
const MAX_ATTRIBUTES: usize = 32;
const SPIRV_WORDS: usize = 1 << 15;

pub const Regs = [0x1000]u32;

pub var draws_done: u64 = 0;
pub var debug_check: bool = false;
pub var debug_prints: u32 = 0;
pub var debug_dump: u64 = 0;
pub var color_draws: u64 = 0;
pub var first_color: [6]u64 = @splat(0);
pub var debug_white: bool = false;
const white_words = [_]u32{ 0x07230203, 0x00010600, 0x00070000, 0x0000000b, 0x00000000, 0x00020011, 0x00000001, 0x0003000e, 0x00000000, 0x00000001, 0x0006000f, 0x00000004, 0x00000001, 0x6e69616d, 0x00000000, 0x00000002, 0x00030010, 0x00000001, 0x00000007, 0x00040047, 0x00000002, 0x0000001e, 0x00000000, 0x00020013, 0x00000003, 0x00030021, 0x00000004, 0x00000003, 0x00030016, 0x00000005, 0x00000020, 0x00040017, 0x00000006, 0x00000005, 0x00000004, 0x00040020, 0x00000007, 0x00000003, 0x00000006, 0x0004003b, 0x00000007, 0x00000002, 0x00000003, 0x0004002b, 0x00000005, 0x00000008, 0x3f800000, 0x0007002c, 0x00000006, 0x00000009, 0x00000008, 0x00000008, 0x00000008, 0x00000008, 0x00050036, 0x00000003, 0x00000001, 0x00000000, 0x00000004, 0x000200f8, 0x0000000a, 0x0003003e, 0x00000002, 0x00000009, 0x000100fd, 0x00010038 };
pub var debug_start: u64 = 0;
pub var debug_tex: [6]u64 = @splat(0);
pub var debug_tex_set: bool = false;
pub var debug_regs: [24]u32 = @splat(0);
pub var debug_log: [40][16]u64 = @splat(@splat(0));
pub var draws_skipped: u64 = 0;
pub var unsupported: u64 = 0;
pub var bad_format: u32 = 0;
pub var skip_reasons: [8]u64 = @splat(0);
pub var rt_misses: [6][8]u32 = @splat(@splat(0));
pub var rt_miss_count: usize = 0;
pub var rt_reuse: u64 = 0;
pub var format_misses: [128]u32 = @splat(0);
pub var bad_tic: [8]u32 = @splat(0);

// Faithful video_core port (vc_*.zig) in use (default on, VC=0 turns it off).
pub var use_cache = false;

const Target = struct {
    cached: bool = false,
    depth_format: vulkan.VkFormat = 0,
    depth_view: vulkan.VkImageView = null,
    depth_stencil: bool = false,
    depth_image: vulkan.VkImage = null,
    color_count: u32 = 1,
    color_formats: [8]vulkan.VkFormat = @splat(0),
    color_views: [8]vulkan.VkImageView = @splat(null),
    depth_aspect: u32 = 0,
    used: bool = false,
    gpu: u64 = 0,
    format: u32 = 0,
    image: vk.Image = undefined,
    dbg_draws: u32 = 0,
    dbg_vp: [4]f32 = .{ 0, 0, 0, 0 },
    dbg_count: u32 = 0,
    last_use: u64 = 0,
    stale: bool = false,
    cpu_start: u64 = 0,
    cpu_end: u64 = 0,
};

var target_clock: u64 = 0;

fn rt_pixel_bytes(format: u32) u64 {
    switch (format) {
        0xC0 => return 16,
        0xC6, 0xC7, 0xCA, 0xCE, 0xCB => return 8,
        0xEA, 0xEB, 0xEE, 0xEF, 0xF2 => return 2,
        0xF3, 0xF4, 0xF7 => return 1,
        else => return 4,
    }
}

fn arm_target(target: *Target) void {
    target.stale = false;
    const size = @as(u64, target.image.width) * target.image.height * rt_pixel_bytes(target.format);
    if (nvdrv.gpu_to_cpu(target.gpu)) |cpu| {
        target.cpu_start = cpu & ~@as(u64, 0xFFF);
        target.cpu_end = cpu + size;
        kernel.memory.watch_range(cpu, size);
    } else {
        target.cpu_start = 0;
        target.cpu_end = 0;
    }
}

const Texture = struct {
    used: bool = false,
    gpu: u64 = 0,
    width: u32 = 0,
    height: u32 = 0,
    format: u32 = 0,
    swizzle: u32 = 0,
    hash: u64 = 0,
    dirty: bool = true,
    cpu_start: u64 = 0,
    cpu_end: u64 = 0,
    image: vk.Image = undefined,
};

var texture_scratch: [64 * 1024 * 1024]u8 = undefined;

const Compiled = struct {
    used: bool = false,
    gpu: u64 = 0,
    hash: u64 = 0,
    module: vulkan.VkShaderModule = null,
    info: shader.Info = .{},
    serial: u64 = 0,
    last_use: u64 = 0,
    viewport_transform: bool = true,
};

var shader_clock: u64 = 0;
var shader_serial: u64 = 0;
var pipeline_clock: u64 = 0;

const PipelineEntry = struct {
    used: bool = false,
    key: u64 = 0,
    last_use: u64 = 0,
    pipeline: vulkan.VkPipeline = null,
    layout: vulkan.VkPipelineLayout = null,
    set_layouts: [2]vulkan.VkDescriptorSetLayout = .{ null, null },
};

const SamplerEntry = struct {
    used: bool = false,
    key: u64 = 0,
    sampler: vulkan.VkSampler = null,
};

pub const CbufBinding = struct { address: u64 = 0, size: u32 = 0, enabled: bool = false };

pub var cbuf_binding: [5][18]CbufBinding = @splat(@splat(.{}));

var targets: [TARGET_SLOTS]Target = @splat(.{});
var textures: [TEXTURE_SLOTS]Texture = @splat(.{});
var shaders: [SHADER_SLOTS]Compiled = @splat(.{});
var pipelines: [PIPELINE_SLOTS]PipelineEntry = @splat(.{});
var samplers: [SAMPLER_SLOTS]SamplerEntry = @splat(.{});
var ring: vk.Buffer = undefined;
var ring_used: usize = 0;
var descriptor_pools: [vk.SLOTS]vulkan.VkDescriptorPool = @splat(null);
var pool_dirty: [vk.SLOTS]bool = @splat(false);
var spirv: [SPIRV_WORDS]u32 = undefined;
var code_bytes: [0x1000]u8 = undefined;
var started = false;

pub fn start(context: *const vk.Context) void {
    vk.start(context);
    memory_module.watch_hook = &on_cpu_write;
    // The faithful video_core port is the default; VC=0 selects the old stop-gap path.
    const disabled = if (std.c.getenv("VC")) |value| value[0] == '0' else false;
    if (!disabled) {
        use_cache = true;
        vc_vk.finish_fn = &finish;
        vc.start();
    }
    ring = vk.create_buffer(RING_SIZE, vulkan.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_INDEX_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    var sizes: [3]vulkan.VkDescriptorPoolSize = undefined;
    sizes[0] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, .descriptorCount = BATCH_DRAWS * 36 };
    sizes[1] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = BATCH_DRAWS * shader.MAX_TEXTURES };
    sizes[2] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = BATCH_DRAWS * 32 };
    var info = std.mem.zeroes(vulkan.VkDescriptorPoolCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    info.maxSets = BATCH_DRAWS * 2;
    info.poolSizeCount = 3;
    info.pPoolSizes = &sizes;
    for (0..vk.SLOTS) |i| {
        vk.check(vk.f.create_descriptor_pool.?(vk.device, &info, null, &descriptor_pools[i]), "Vulkan descriptor pool error");
    }
    started = true;
}

pub fn flush() void {
    if (vk.recording) {
        pool_dirty[vk.current] = true;
    }
    vk.submit();
    ring_used = vk.current * RING_PART;
    batch_draws = 0;
}

fn finish() void {
    flush();
    vk.wait_all();
}

fn ring_alloc(size: usize, alignment: usize) usize {
    const start_offset = (ring_used + alignment - 1) / alignment * alignment;
    if (start_offset + size > (vk.current + 1) * RING_PART) {
        @panic("Vulkan ring error");
    }
    ring_used = start_offset + size;
    return start_offset;
}

fn guest_read(gpu: u64, out: []u8) bool {
    var done: usize = 0;
    for (0..out.len / 4096 + 2) |_| {
        if (done >= out.len) {
            break;
        }
        const cpu = if (nvdrv.gpu_to_cpu(gpu + done)) |found| found else return false;
        const room = 4096 - ((gpu + done) & 4095);
        const part: usize = @intCast(@min(room, out.len - done));
        if (!kernel.memory.read_bytes(cpu, out[done .. done + part])) {
            return false;
        }
        done = done + part;
    }
    return true;
}

const Writeback = struct { gpu: u64, ring_offset: usize, size: usize };
var writebacks: [32]Writeback = undefined;
var writeback_count: usize = 0;

fn guest_write(gpu: u64, data: []const u8) void {
    var done: usize = 0;
    for (0..data.len / 4096 + 2) |_| {
        if (done >= data.len) {
            break;
        }
        const cpu = if (nvdrv.gpu_to_cpu(gpu + done)) |found| found else return;
        const room = 4096 - ((gpu + done) & 4095);
        const part: usize = @intCast(@min(room, data.len - done));
        _ = kernel.memory.write_bytes(cpu, data[done .. done + part]);
        done = done + part;
    }
}

fn rt_vulkan_format(format: u32) vulkan.VkFormat {
    switch (format) {
        0xCF => return vulkan.VK_FORMAT_B8G8R8A8_UNORM,
        0xD0 => return vulkan.VK_FORMAT_B8G8R8A8_SRGB,
        0xD6 => return vulkan.VK_FORMAT_R8G8B8A8_SRGB,
        0xC0 => return vulkan.VK_FORMAT_R32G32B32A32_SFLOAT,
        0xC6 => return vulkan.VK_FORMAT_R16G16B16A16_UNORM,
        0xC7 => return vulkan.VK_FORMAT_R16G16B16A16_SNORM,
        0xCA, 0xCE => return vulkan.VK_FORMAT_R16G16B16A16_SFLOAT,
        0xCB => return vulkan.VK_FORMAT_R32G32_SFLOAT,
        0xD1 => return vulkan.VK_FORMAT_A2B10G10R10_UNORM_PACK32,
        0xD7 => return vulkan.VK_FORMAT_R8G8B8A8_SNORM,
        0xDA => return vulkan.VK_FORMAT_R16G16_UNORM,
        0xDB => return vulkan.VK_FORMAT_R16G16_SNORM,
        0xDE => return vulkan.VK_FORMAT_R16G16_SFLOAT,
        0xDF => return vulkan.VK_FORMAT_A2R10G10B10_UNORM_PACK32,
        0xE0 => return vulkan.VK_FORMAT_B10G11R11_UFLOAT_PACK32,
        0xE5 => return vulkan.VK_FORMAT_R32_SFLOAT,
        0xE6 => return vulkan.VK_FORMAT_B8G8R8A8_UNORM,
        0xE7 => return vulkan.VK_FORMAT_B8G8R8A8_SRGB,
        0xEA => return vulkan.VK_FORMAT_R8G8_UNORM,
        0xEB => return vulkan.VK_FORMAT_R8G8_SNORM,
        0xEE => return vulkan.VK_FORMAT_R16_UNORM,
        0xEF => return vulkan.VK_FORMAT_R16_SNORM,
        0xF2 => return vulkan.VK_FORMAT_R16_SFLOAT,
        0xF3, 0xF7 => return vulkan.VK_FORMAT_R8_UNORM,
        0xF4 => return vulkan.VK_FORMAT_R8_SNORM,
        else => return vulkan.VK_FORMAT_R8G8B8A8_UNORM,
    }
}

fn target_for(r: *const Regs, index: u32) ?*Target {
    const base = 0x200 + index * 16;
    const gpu = (@as(u64, r[base]) << 32) | r[base + 1];
    const width = r[base + 2];
    const height = r[base + 3];
    const format = r[base + 4];
    if (gpu == 0 or width == 0 or height == 0 or width > 8192 or height > 8192 or format == 0) {
        if (rt_miss_count < 6) {
            rt_misses[rt_miss_count] = .{ r[base], r[base + 1], width, height, format, r[0x487], index, 0 };
            rt_miss_count = rt_miss_count + 1;
        }
        return null;
    }
    target_clock = target_clock + 1;
    for (0..TARGET_SLOTS) |i| {
        if (targets[i].used and targets[i].gpu == gpu and targets[i].image.width == width and targets[i].image.height == height and targets[i].format == format) {
            targets[i].last_use = target_clock;
            if (targets[i].stale) {
                arm_target(&targets[i]);
            }
            return &targets[i];
        }
    }
    var slot: usize = 0;
    var found_free = false;
    for (0..TARGET_SLOTS) |i| {
        if (!targets[i].used) {
            slot = i;
            found_free = true;
            break;
        }
    }
    if (!found_free) {
        for (0..TARGET_SLOTS) |i| {
            if (targets[i].last_use < targets[slot].last_use) {
                slot = i;
            }
        }
        finish();
        vk.destroy_image(&targets[slot].image);
        targets[slot] = .{};
    }
    targets[slot].used = true;
    targets[slot].gpu = gpu;
    targets[slot].format = format;
    targets[slot].last_use = target_clock;
    targets[slot].image = vk.create_image(width, height, rt_vulkan_format(format), vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_SRC_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT);
    arm_target(&targets[slot]);
    return &targets[slot];
}

var cached_target: Target = .{ .cached = true };
var cached_view: usize = 0;

fn rt_config(r: *const Regs, index: u32) vc_info.RenderTargetConfig {
    const base = 0x200 + index * 16;
    const tile = r[base + 5];
    return .{
        .format = r[base + 4],
        .tile_mode = .{
            .block_width = tile & 0xF,
            .block_height = (tile >> 4) & 0xF,
            .block_depth = (tile >> 8) & 0xF,
            .is_pitch_linear = ((tile >> 12) & 1) != 0,
            .define_depth_size = ((tile >> 16) & 1) != 0,
        },
        .width = r[base + 2],
        .height = r[base + 3],
        .depth = r[base + 6] & 0xFFFF,
        .array_pitch = r[base + 7],
    };
}

// UpdateRenderTargets, through the faithful texture cache.
fn cache_target_for(r: *const Regs, index: u32) ?*Target {
    const base = 0x200 + index * 16;
    const gpu = (@as(u64, r[base]) << 32) | r[base + 1];
    const config = rt_config(r, index);
    if (gpu == 0 or config.width == 0 or config.height == 0 or config.format == 0) {
        return null;
    }
    const msaa: vc_texture.MsaaMode = @fromBackingInt(@intCast(r[0x574]));
    const view_id = vc.cache.find_color_buffer(&config, msaa, gpu);
    if (view_id == 0 or view_id == 0xFFFFFFFF) {
        return null;
    }
    vc.cache.prepare_image_view(view_id, true, false);
    const view: *vc_vk.HostView = @ptrFromInt(vc.cache.view_host(view_id));
    const image: *vc_vk.HostImage = @ptrFromInt(vc.cache.view_image_host(view_id));
    const info = &vc.cache.view_base(view_id).size;
    cached_view = view_id;
    cached_target.used = true;
    cached_target.gpu = gpu;
    cached_target.format = config.format;
    cached_target.image = .{
        .handle = image.handle,
        .memory = image.memory,
        .view = view.render_target,
        .format = view.format,
        .width = info.width,
        .height = info.height,
        .layout = vulkan.VK_IMAGE_LAYOUT_GENERAL,
    };
    cached_target.depth_format = 0;
    cached_target.depth_view = null;
    cached_target.depth_stencil = false;
    cache_depth_for(r, msaa);
    // The other color buffers of rt_control.count (FindColorBuffer(index) for index < count).
    const count: u32 = std.math.clamp(r[0x487] & 0xF, 1, 8);
    cached_target.color_count = count;
    cached_target.color_formats = @splat(0);
    cached_target.color_views = @splat(null);
    cached_target.color_formats[0] = view.format;
    cached_target.color_views[0] = view.render_target;
    for (1..count) |i| {
        const extra = rt_config(r, @intCast(i));
        const extra_gpu = (@as(u64, r[0x200 + i * 16]) << 32) | r[0x200 + i * 16 + 1];
        if (extra_gpu == 0 or extra.width == 0 or extra.height == 0 or extra.format == 0) {
            continue;
        }
        const extra_id = vc.cache.find_color_buffer(&extra, msaa, extra_gpu);
        if (extra_id == 0 or extra_id == 0xFFFFFFFF) {
            continue;
        }
        vc.cache.prepare_image_view(extra_id, true, false);
        const extra_view: *vc_vk.HostView = @ptrFromInt(vc.cache.view_host(extra_id));
        cached_target.color_formats[i] = extra_view.format;
        cached_target.color_views[i] = extra_view.render_target;
    }
    return &cached_target;
}

// TextureCache::FindDepthBuffer: zeta_enable, zeta config and zeta size registers.
fn cache_depth_for(r: *const Regs, msaa: vc_texture.MsaaMode) void {
    if ((r[0x54E] & 1) == 0) {
        return;
    }
    const gpu = (@as(u64, r[0x3F8]) << 32) | r[0x3F9];
    if (gpu == 0) {
        return;
    }
    const tile = r[0x3FB];
    const zeta = vc_info.ZetaConfig{
        .format = r[0x3FA],
        .tile_mode = .{
            .block_width = tile & 0xF,
            .block_height = (tile >> 4) & 0xF,
            .block_depth = (tile >> 8) & 0xF,
            .is_pitch_linear = ((tile >> 12) & 1) != 0,
            .define_depth_size = ((tile >> 16) & 1) != 0,
        },
        .array_pitch = r[0x3FC],
    };
    const size = vc_info.ZetaSize{
        .width = r[0x48A],
        .height = r[0x48B],
        .depth = r[0x48C] & 0xFFFF,
        .array_size_is_one = ((r[0x48C] >> 16) & 1) != 0,
    };
    const view_id = vc.cache.find_depth_buffer(&zeta, &size, msaa, gpu);
    if (view_id == 0 or view_id == 0xFFFFFFFF) {
        return;
    }
    vc.cache.prepare_image_view(view_id, true, false);
    const view: *vc_vk.HostView = @ptrFromInt(vc.cache.view_host(view_id));
    cached_target.depth_format = view.format;
    cached_target.depth_view = view.render_target;
    cached_target.depth_stencil = (view.aspect_mask & vulkan.VK_IMAGE_ASPECT_STENCIL_BIT) != 0;
    cached_target.depth_image = view.image;
    cached_target.depth_aspect = view.aspect_mask;
}

fn compare_op(value: u32) vulkan.VkCompareOp {
    const index = if (value >= 0x200) value - 0x200 else if (value >= 1) value - 1 else 7;
    return switch (index) {
        0 => vulkan.VK_COMPARE_OP_NEVER,
        1 => vulkan.VK_COMPARE_OP_LESS,
        2 => vulkan.VK_COMPARE_OP_EQUAL,
        3 => vulkan.VK_COMPARE_OP_LESS_OR_EQUAL,
        4 => vulkan.VK_COMPARE_OP_GREATER,
        5 => vulkan.VK_COMPARE_OP_NOT_EQUAL,
        6 => vulkan.VK_COMPARE_OP_GREATER_OR_EQUAL,
        else => vulkan.VK_COMPARE_OP_ALWAYS,
    };
}

fn stencil_op(value: u32) vulkan.VkStencilOp {
    return switch (value) {
        1, 0x1E00 => vulkan.VK_STENCIL_OP_KEEP,
        2, 0 => vulkan.VK_STENCIL_OP_ZERO,
        3, 0x1E01 => vulkan.VK_STENCIL_OP_REPLACE,
        4, 0x1E02 => vulkan.VK_STENCIL_OP_INCREMENT_AND_CLAMP,
        5, 0x1E03 => vulkan.VK_STENCIL_OP_DECREMENT_AND_CLAMP,
        6, 0x150A => vulkan.VK_STENCIL_OP_INVERT,
        7, 0x8507 => vulkan.VK_STENCIL_OP_INCREMENT_AND_WRAP,
        8, 0x8508 => vulkan.VK_STENCIL_OP_DECREMENT_AND_WRAP,
        else => vulkan.VK_STENCIL_OP_KEEP,
    };
}

fn stencil_state(r: *const Regs, back: bool) vulkan.VkStencilOpState {
    const two_side = (r[0x565] & 1) != 0;
    const use_back = back and two_side;
    const op: usize = if (use_back) 0x566 else 0x4E1;
    const ref: usize = if (use_back) 0x3D5 else 0x4E5;
    const mask_index: usize = if (use_back) 0x3D6 else 0x4E7;
    const func_mask: usize = if (use_back) 0x3D7 else 0x4E6;
    return .{
        .failOp = stencil_op(r[op]),
        .depthFailOp = stencil_op(r[op + 1]),
        .passOp = stencil_op(r[op + 2]),
        .compareOp = compare_op(r[op + 3]),
        .compareMask = r[func_mask],
        .writeMask = r[mask_index],
        .reference = r[ref],
    };
}

fn to_layout(target: *Target, layout: vulkan.VkImageLayout) void {
    if (!target.cached) {
        vk.transition(&target.image, layout);
    }
}

pub fn clear(r: *const Regs, argument: u32) void {
    if (!started or (argument & (if (use_cache) @as(u32, 0x3F) else 0x3C)) == 0) {
        return;
    }
    if (use_cache) {
        vc.lock();
    }
    defer if (use_cache) vc.unlock();
    const target = (if (use_cache) cache_target_for(r, (argument >> 6) & 0xF) else target_for(r, (argument >> 6) & 0xF)) orelse return;
    var color = vulkan.VkClearColorValue{ .float32 = .{ @bitCast(r[0x360]), @bitCast(r[0x361]), @bitCast(r[0x362]), @bitCast(r[0x363]) } };
    var range = vulkan.VkImageSubresourceRange{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = 0, .layerCount = 1 };
    vk.begin();
    if (target.cached and target.depth_image != null and (argument & 3) != 0) {
        // Clear depth (bit 0) and stencil (bit 1) of the bound zeta buffer.
        var aspect: u32 = 0;
        if ((argument & 1) != 0) aspect |= vulkan.VK_IMAGE_ASPECT_DEPTH_BIT;
        if ((argument & 2) != 0) aspect |= vulkan.VK_IMAGE_ASPECT_STENCIL_BIT;
        aspect &= target.depth_aspect;
        if (aspect != 0) {
            var value = vulkan.VkClearDepthStencilValue{ .depth = @bitCast(r[0x364]), .stencil = r[0x368] };
            var depth_range = vulkan.VkImageSubresourceRange{ .aspectMask = aspect, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = 0, .layerCount = 1 };
            vk.f.cmd_clear_depth_stencil_image.?(vk.cmd, target.depth_image, vulkan.VK_IMAGE_LAYOUT_GENERAL, &value, 1, &depth_range);
        }
    }
    if ((argument & 0x3C) == 0) {
        return;
    }
    const clear_layout: vulkan.VkImageLayout = if (target.cached) vulkan.VK_IMAGE_LAYOUT_GENERAL else vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    to_layout(target, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
    vk.f.cmd_clear_color_image.?(vk.cmd, target.image.handle, clear_layout, &color, 1, &range);
}

fn hash_bytes(bytes: []const u8) u64 {
    var value: u64 = 0xCBF29CE484222325;
    for (bytes) |byte| {
        value = (value ^ byte) *% 0x100000001B3;
    }
    return value;
}

fn compiled_shader(r: *const Regs, gpu: u64, stage: u32) ?*Compiled {
    if (!guest_read(gpu, &code_bytes)) {
        return null;
    }
    const hash = hash_bytes(&code_bytes);
    const viewport_transform = stage != shader.STAGE_VERTEX or (r[0x64B] & 1) != 0;
    shader_clock = shader_clock + 1;
    for (0..SHADER_SLOTS) |i| {
        if (shaders[i].used and shaders[i].gpu == gpu and shaders[i].hash == hash and shaders[i].viewport_transform == viewport_transform) {
            shaders[i].last_use = shader_clock;
            return &shaders[i];
        }
    }
    var victim: usize = 0;
    var oldest: u64 = std.math.maxInt(u64);
    for (0..SHADER_SLOTS) |i| {
        if (!shaders[i].used) {
            victim = i;
            oldest = 0;
            break;
        }
        if (shaders[i].last_use < oldest) {
            oldest = shaders[i].last_use;
            victim = i;
        }
    }
    if (shaders[victim].used) {
        finish();
        vk.f.destroy_shader_module.?(vk.device, shaders[victim].module, null);
        shaders[victim] = .{};
    }
    for (victim..victim + 1) |i| {
        if (!shaders[i].used) {
            var words: [0x1000 / 8]u64 = undefined;
            for (0..words.len) |k| {
                words[k] = std.mem.readInt(u64, code_bytes[k * 8 ..][0..8], .little);
            }
            position_pass.viewport_transform_enabled = viewport_transform;
            const info = shader.translate(&words, stage, &spirv);
            shader_serial = shader_serial + 1;
            shaders[i] = .{ .used = true, .gpu = gpu, .hash = hash, .serial = shader_serial, .last_use = shader_clock, .viewport_transform = viewport_transform, .module = if (debug_white and stage == shader.STAGE_FRAGMENT) vk.create_shader_module(&white_words) else vk.create_shader_module(spirv[0..info.words]), .info = info };
            if (info.unsupported != 0) {
                if (debug_check) {
                    for (0..info.missing_count) |m| {
                        std.debug.print("MISSING gpu={x} stage={} insn={x:0>16}\n", .{ gpu, stage, info.missing[m] });
                    }
                }
                unsupported = unsupported + info.unsupported;
            }
            return &shaders[i];
        }
    }
    return null;
}

const FormatInfo = struct { format: vulkan.VkFormat, bytes: u32, block: u32, block_h: u32 = 0, astc: bool = false };

fn astc_dimensions(code: u32) [2]u32 {
    return switch (code) {
        0x40 => .{ 4, 4 },
        0x41 => .{ 5, 5 },
        0x42 => .{ 6, 6 },
        0x44 => .{ 8, 8 },
        0x45 => .{ 10, 10 },
        0x46 => .{ 12, 12 },
        0x50 => .{ 5, 4 },
        0x51 => .{ 6, 5 },
        0x52 => .{ 8, 6 },
        0x53 => .{ 10, 8 },
        0x54 => .{ 12, 10 },
        0x55 => .{ 8, 5 },
        0x56 => .{ 10, 5 },
        else => .{ 10, 6 },
    };
}

fn texture_format(code: u32, srgb: bool, kind: u32) ?FormatInfo {
    const float = kind == 7;
    switch (code) {
        0x01 => return .{ .format = vulkan.VK_FORMAT_R32G32B32A32_SFLOAT, .bytes = 16, .block = 1 },
        0x03 => return .{ .format = if (float) vulkan.VK_FORMAT_R16G16B16A16_SFLOAT else if (kind == 1) vulkan.VK_FORMAT_R16G16B16A16_SNORM else vulkan.VK_FORMAT_R16G16B16A16_UNORM, .bytes = 8, .block = 1 },
        0x04 => return .{ .format = vulkan.VK_FORMAT_R32G32_SFLOAT, .bytes = 8, .block = 1 },
        0x0C => return .{ .format = if (float) vulkan.VK_FORMAT_R16G16_SFLOAT else vulkan.VK_FORMAT_R16G16_UNORM, .bytes = 4, .block = 1 },
        0x0F => return .{ .format = vulkan.VK_FORMAT_R32_SFLOAT, .bytes = 4, .block = 1 },
        0x1B => return .{ .format = if (float) vulkan.VK_FORMAT_R16_SFLOAT else vulkan.VK_FORMAT_R16_UNORM, .bytes = 2, .block = 1 },
        0x15 => return .{ .format = vulkan.VK_FORMAT_R5G6B5_UNORM_PACK16, .bytes = 2, .block = 1 },
        0x14 => return .{ .format = vulkan.VK_FORMAT_A1R5G5B5_UNORM_PACK16, .bytes = 2, .block = 1 },
        0x12 => return .{ .format = vulkan.VK_FORMAT_R4G4B4A4_UNORM_PACK16, .bytes = 2, .block = 1 },
        0x09 => return .{ .format = vulkan.VK_FORMAT_A2B10G10R10_UNORM_PACK32, .bytes = 4, .block = 1 },
        0x21 => return .{ .format = vulkan.VK_FORMAT_B10G11R11_UFLOAT_PACK32, .bytes = 4, .block = 1 },
        0x08, 0x07 => return .{ .format = if (srgb) vulkan.VK_FORMAT_R8G8B8A8_SRGB else vulkan.VK_FORMAT_R8G8B8A8_UNORM, .bytes = 4, .block = 1 },
        0x1D => return .{ .format = vulkan.VK_FORMAT_R8_UNORM, .bytes = 1, .block = 1 },
        0x18 => return .{ .format = vulkan.VK_FORMAT_R8G8_UNORM, .bytes = 2, .block = 1 },
        0x40, 0x41, 0x42, 0x44, 0x45, 0x46, 0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57 => {
            const dims = astc_dimensions(code);
            return .{ .format = if (srgb) vulkan.VK_FORMAT_R8G8B8A8_SRGB else vulkan.VK_FORMAT_R8G8B8A8_UNORM, .bytes = 16, .block = dims[0], .block_h = dims[1], .astc = true };
        },
        0x24 => return .{ .format = if (srgb) vulkan.VK_FORMAT_BC1_RGBA_SRGB_BLOCK else vulkan.VK_FORMAT_BC1_RGBA_UNORM_BLOCK, .bytes = 8, .block = 4 },
        0x25 => return .{ .format = if (srgb) vulkan.VK_FORMAT_BC2_SRGB_BLOCK else vulkan.VK_FORMAT_BC2_UNORM_BLOCK, .bytes = 16, .block = 4 },
        0x26 => return .{ .format = if (srgb) vulkan.VK_FORMAT_BC3_SRGB_BLOCK else vulkan.VK_FORMAT_BC3_UNORM_BLOCK, .bytes = 16, .block = 4 },
        0x27 => return .{ .format = vulkan.VK_FORMAT_BC4_UNORM_BLOCK, .bytes = 8, .block = 4 },
        0x28 => return .{ .format = vulkan.VK_FORMAT_BC5_UNORM_BLOCK, .bytes = 16, .block = 4 },
        0x17 => return .{ .format = if (srgb) vulkan.VK_FORMAT_BC7_SRGB_BLOCK else vulkan.VK_FORMAT_BC7_UNORM_BLOCK, .bytes = 16, .block = 4 },
        else => return null,
    }
}

fn component(source: u32) vulkan.VkComponentSwizzle {
    switch (source) {
        0 => return vulkan.VK_COMPONENT_SWIZZLE_ZERO,
        2 => return vulkan.VK_COMPONENT_SWIZZLE_R,
        3 => return vulkan.VK_COMPONENT_SWIZZLE_G,
        4 => return vulkan.VK_COMPONENT_SWIZZLE_B,
        5 => return vulkan.VK_COMPONENT_SWIZZLE_A,
        else => return vulkan.VK_COMPONENT_SWIZZLE_ONE,
    }
}

fn on_cpu_write(page: u64) void {
    if (use_cache) {
        vc.notify_cpu_write(page);
    }
    for (0..TARGET_SLOTS) |i| {
        if (targets[i].used and targets[i].cpu_end != 0 and page >= targets[i].cpu_start and page < targets[i].cpu_end) {
            targets[i].stale = true;
        }
    }
    for (0..TEXTURE_SLOTS) |i| {
        if (textures[i].used and page >= textures[i].cpu_start and page < textures[i].cpu_end) {
            textures[i].dirty = true;
        }
    }
}

fn texture_image(words: *const [8]u32) ?*vk.Image {
    const tex_started = vk.clock_ns();
    defer prof_tex_ns = prof_tex_ns + (vk.clock_ns() - tex_started);
    const format_code = words[0] & 0x7F;
    const address = (@as(u64, words[2] & 0xFFFF) << 32) | words[1];
    const width = (words[4] & 0xFFFF) + 1;
    const height = (words[5] & 0xFFFF) + 1;
    const version = (words[2] >> 21) & 7;
    const srgb = ((words[4] >> 22) & 1) != 0;
    const info = if (texture_format(format_code, srgb, (words[0] >> 7) & 7)) |found| found else {
        unsupported = unsupported + 1;
        bad_format = format_code;
        format_misses[format_code] = format_misses[format_code] + 1;
        bad_tic = words.*;
        return null;
    };
    const swizzle = (words[0] >> 19) & 0xFFF;
    const blocks_wide = (width + info.block - 1) / info.block;
    const block_h = if (info.block_h != 0) info.block_h else info.block;
    const blocks_high = (height + block_h - 1) / block_h;
    const total = if (info.astc) @as(usize, width) * height * 4 else @as(usize, blocks_wide) * blocks_high * info.bytes;
    if (nvdrv.gpu_to_cpu(address) == null) {
        return null;
    }

    for (0..TARGET_SLOTS) |i| {
        if (targets[i].used and !targets[i].stale and targets[i].gpu == address and targets[i].image.width == width and targets[i].image.height == height) {
            vk.transition(&targets[i].image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
            target_clock = target_clock + 1;
            targets[i].last_use = target_clock;
            rt_reuse = rt_reuse + 1;
            if (debug_check and !debug_tex_set) {
                debug_tex_set = true;
                debug_tex = .{ width, height, format_code, i, 1, address };
            }
            return &targets[i].image;
        }
    }

    var slot: ?*Texture = null;
    for (0..TEXTURE_SLOTS) |i| {
        if (textures[i].used and textures[i].gpu == address and textures[i].width == width and textures[i].height == height and textures[i].format == format_code and textures[i].swizzle == swizzle) {
            slot = &textures[i];
            break;
        }
    }
    if (slot == null) {
        for (0..TEXTURE_SLOTS) |i| {
            if (!textures[i].used) {
                textures[i] = .{ .used = true, .gpu = address, .width = width, .height = height, .format = format_code, .swizzle = swizzle };
                textures[i].image = vk.create_image_swizzled(width, height, info.format, vulkan.VK_IMAGE_USAGE_SAMPLED_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT, component((swizzle >> 0) & 7), component((swizzle >> 3) & 7), component((swizzle >> 6) & 7), component((swizzle >> 9) & 7));
                slot = &textures[i];
                break;
            }
        }
    }
    const texture = if (slot) |found| found else return null;

    if (!texture.dirty and texture.image.layout != vulkan.VK_IMAGE_LAYOUT_UNDEFINED) {
        return &texture.image;
    }

    const block_height_log2 = (words[3] >> 3) & 7;
    const pitch = (words[3] & 0xFFFF) * 32;
    const width_bytes = blocks_wide * info.bytes;
    var raw_size: usize = 0;
    if (version == 3) {
        raw_size = @intCast(blocklinear.address(blocks_wide - 1, blocks_high - 1, info.bytes, width_bytes, block_height_log2) + info.bytes);
    } else {
        raw_size = @as(usize, pitch) * (blocks_high - 1) + width_bytes;
    }
    if (raw_size > texture_scratch.len) {
        return null;
    }
    if (nvdrv.gpu_to_cpu(address)) |cpu_address| {
        texture.cpu_start = cpu_address & ~@as(u64, 0xFFF);
        texture.cpu_end = cpu_address + raw_size;
        texture.dirty = false;
        kernel.memory.watch_range(cpu_address, raw_size);
    }
    if (!guest_read(address, texture_scratch[0..raw_size])) {
        return null;
    }
    var hash: u64 = 0xCBF29CE484222325 ^ raw_size;
    for (0..raw_size / 8) |k| {
        hash = (hash ^ std.mem.readInt(u64, texture_scratch[k * 8 ..][0..8], .little)) *% 0x9E3779B97F4A7C15;
        hash = hash ^ (hash >> 29);
    }
    for (raw_size / 8 * 8..raw_size) |k| {
        hash = (hash ^ texture_scratch[k]) *% 0x100000001B3;
    }
    if (hash == texture.hash and texture.image.layout != vulkan.VK_IMAGE_LAYOUT_UNDEFINED) {
        return &texture.image;
    }
    texture.hash = hash;

    const offset = ring_alloc(total, 256);
    const out = ring.mapped + offset;
    for (0..blocks_high) |by| {
        for (0..blocks_wide) |bx| {
            var source: usize = 0;
            if (version == 3) {
                source = @intCast(blocklinear.address(@intCast(bx), @intCast(by), info.bytes, width_bytes, block_height_log2));
            } else {
                source = by * pitch + bx * info.bytes;
            }
            const destination = (by * blocks_wide + bx) * info.bytes;
            if (info.astc) {
                var pixels: [144]u32 = undefined;
                astc.decode_block(texture_scratch[source..][0..16], info.block, block_h, &pixels);
                for (0..block_h) |py| {
                    const y = by * block_h + py;
                    if (y >= height) {
                        break;
                    }
                    for (0..info.block) |px| {
                        const x = bx * info.block + px;
                        if (x >= width) {
                            break;
                        }
                        std.mem.writeInt(u32, out[(y * width + x) * 4 ..][0..4], pixels[py * info.block + px], .little);
                    }
                }
            } else {
                @memcpy(out[destination .. destination + info.bytes], texture_scratch[source .. source + info.bytes]);
            }
        }
    }
    if (debug_dump != 0 and address == debug_dump and info.astc) {
        const file = std.c.fopen("/tmp/texdump.rgba", "wb");
        if (file) |f| {
            _ = std.c.fwrite(out, 1, @as(usize, width) * height * 4, f);
            _ = std.c.fclose(f);
        }
        std.debug.print("DUMPED {}x{}\n", .{ width, height });
    }
    vk.transition(&texture.image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
    var region = std.mem.zeroes(vulkan.VkBufferImageCopy);
    region.bufferOffset = offset;
    region.imageSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = 0, .baseArrayLayer = 0, .layerCount = 1 };
    region.imageExtent = .{ .width = width, .height = height, .depth = 1 };
    vk.f.cmd_copy_buffer_to_image.?(vk.cmd, ring.handle, texture.image.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
    vk.transition(&texture.image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    return &texture.image;
}

// MaxwellToVK::Sampler::WrapMode. Order: Wrap, Mirror, ClampToEdge, Border, Clamp, MirrorOnceClampToEdge, MirrorOnceBorder, MirrorOnceClampOGL.
fn wrap_mode(value: u32, mag_filter: u32) vulkan.VkSamplerAddressMode {
    switch (value) {
        0 => return vulkan.VK_SAMPLER_ADDRESS_MODE_REPEAT,
        1 => return vulkan.VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT,
        3 => return vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER,
        4 => return if (mag_filter == 1) vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE else vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER,
        5, 6, 7 => return vulkan.VK_SAMPLER_ADDRESS_MODE_MIRROR_CLAMP_TO_EDGE,
        else => return vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
    }
}

// DepthCompareFunc: Never, Less, Equal, LessEqual, Greater, NotEqual, GreaterEqual, Always.
fn depth_compare_op(value: u32) vulkan.VkCompareOp {
    const table = [8]vulkan.VkCompareOp{
        vulkan.VK_COMPARE_OP_NEVER,
        vulkan.VK_COMPARE_OP_LESS,
        vulkan.VK_COMPARE_OP_EQUAL,
        vulkan.VK_COMPARE_OP_LESS_OR_EQUAL,
        vulkan.VK_COMPARE_OP_GREATER,
        vulkan.VK_COMPARE_OP_NOT_EQUAL,
        vulkan.VK_COMPARE_OP_GREATER_OR_EQUAL,
        vulkan.VK_COMPARE_OP_ALWAYS,
    };
    return table[value & 7];
}

// ConvertBorderColor of Eden (no VK_EXT_custom_border_color).
fn border_color_enum(words: *const [8]u32) vulkan.VkBorderColor {
    const red: f32 = @bitCast(words[4]);
    const green: f32 = @bitCast(words[5]);
    const blue: f32 = @bitCast(words[6]);
    const alpha: f32 = @bitCast(words[7]);
    if (red == 0 and green == 0 and blue == 0) {
        return if (alpha == 0) vulkan.VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK else vulkan.VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK;
    }
    if (red == 1 and green == 1 and blue == 1 and alpha == 1) {
        return vulkan.VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE;
    }
    return vulkan.VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK;
}

var anisotropy_supported: i32 = -1;

// Sampler::Sampler of vk_texture_cache.cpp from the guest TSC (no minmax reduction, no custom border color, no extra anisotropy).
fn sampler_for(words: *const [8]u32, force_nearest: bool) vulkan.VkSampler {
    var key: u64 = 0xCBF29CE484222325;
    for (words) |word| {
        key = (key ^ word) *% 0x100000001B3;
    }
    key = (key ^ @intFromBool(force_nearest)) *% 0x100000001B3;
    for (0..SAMPLER_SLOTS) |i| {
        if (samplers[i].used and samplers[i].key == key) {
            return samplers[i].sampler;
        }
    }
    for (0..SAMPLER_SLOTS) |i| {
        if (!samplers[i].used) {
            if (anisotropy_supported < 0) {
                var features: vulkan.VkPhysicalDeviceFeatures = undefined;
                vk.f.get_physical_device_features.?(vk.physical_device, &features);
                anisotropy_supported = if (features.samplerAnisotropy == vulkan.VK_TRUE) 1 else 0;
            }
            const mag = words[1] & 3;
            const min = (words[1] >> 4) & 3;
            const mipmap = (words[1] >> 6) & 3;
            var info = std.mem.zeroes(vulkan.VkSamplerCreateInfo);
            info.sType = vulkan.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
            info.magFilter = if (mag == 1) vulkan.VK_FILTER_NEAREST else vulkan.VK_FILTER_LINEAR;
            info.minFilter = if (min == 1) vulkan.VK_FILTER_NEAREST else vulkan.VK_FILTER_LINEAR;
            info.mipmapMode = if (mipmap == 3) vulkan.VK_SAMPLER_MIPMAP_MODE_LINEAR else vulkan.VK_SAMPLER_MIPMAP_MODE_NEAREST;
            info.addressModeU = wrap_mode(words[0] & 7, mag);
            info.addressModeV = wrap_mode((words[0] >> 3) & 7, mag);
            info.addressModeW = wrap_mode((words[0] >> 6) & 7, mag);
            const bias_raw: u32 = (words[1] >> 12) & 0x1FFF;
            const bias: i32 = @as(i32, @intCast(bias_raw ^ 0x1000)) - 0x1000;
            info.mipLodBias = @as(f32, @floatFromInt(bias)) / 256.0;
            const anisotropy: f32 = @floatFromInt(@as(u32, 1) << @intCast((words[0] >> 20) & 7));
            info.anisotropyEnable = if (anisotropy > 1.0 and anisotropy_supported == 1) vulkan.VK_TRUE else vulkan.VK_FALSE;
            info.maxAnisotropy = @min(anisotropy, 16.0);
            info.compareEnable = if (((words[0] >> 9) & 1) != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
            info.compareOp = depth_compare_op((words[0] >> 10) & 7);
            info.minLod = 0.0;
            info.maxLod = 0.25;
            if (mipmap != 1 and mipmap != 0) {
                info.minLod = @as(f32, @floatFromInt(words[2] & 0xFFF)) / 256.0;
                info.maxLod = @as(f32, @floatFromInt((words[2] >> 12) & 0xFFF)) / 256.0;
            }
            info.borderColor = border_color_enum(words);
            // Sampler::Emplace: integer formats cannot be filtered.
            if (force_nearest) {
                info.magFilter = vulkan.VK_FILTER_NEAREST;
                info.minFilter = vulkan.VK_FILTER_NEAREST;
                info.mipmapMode = vulkan.VK_SAMPLER_MIPMAP_MODE_NEAREST;
                info.anisotropyEnable = vulkan.VK_FALSE;
                info.maxAnisotropy = 1.0;
            }
            // SamplerReduction: Min and Max reduction filters (VK_EXT_sampler_filter_minmax).
            const reduction = (words[1] >> 10) & 3;
            var reduction_info = std.mem.zeroes(vulkan.VkSamplerReductionModeCreateInfo);
            reduction_info.sType = vulkan.VK_STRUCTURE_TYPE_SAMPLER_REDUCTION_MODE_CREATE_INFO;
            if ((reduction == 1 or reduction == 2) and vk.features & vk.FEATURE_SAMPLER_MINMAX != 0 and !force_nearest) {
                reduction_info.reductionMode = if (reduction == 1) vulkan.VK_SAMPLER_REDUCTION_MODE_MIN else vulkan.VK_SAMPLER_REDUCTION_MODE_MAX;
                info.pNext = &reduction_info;
            }
            var sampler: vulkan.VkSampler = null;
            vk.check(vk.f.create_sampler.?(vk.device, &info, null, &sampler), "Vulkan sampler error");
            samplers[i] = .{ .used = true, .key = key, .sampler = sampler };
            return sampler;
        }
    }
    return samplers[0].sampler;
}

fn vertex_format(size: u32, kind: u32) vulkan.VkFormat {
    const float = kind == 7;
    const unorm = kind == 2;
    const snorm = kind == 1;
    const uint = kind == 4 or kind == 5;
    const sint = kind == 3 or kind == 6;
    switch (size) {
        0x01 => return vulkan.VK_FORMAT_R32G32B32A32_SFLOAT,
        0x02 => return if (float) vulkan.VK_FORMAT_R32G32B32_SFLOAT else if (uint) vulkan.VK_FORMAT_R32G32B32_UINT else vulkan.VK_FORMAT_R32G32B32_SINT,
        0x03 => return if (unorm) vulkan.VK_FORMAT_R16G16B16A16_UNORM else if (snorm) vulkan.VK_FORMAT_R16G16B16A16_SNORM else if (float) vulkan.VK_FORMAT_R16G16B16A16_SFLOAT else if (uint) vulkan.VK_FORMAT_R16G16B16A16_UINT else vulkan.VK_FORMAT_R16G16B16A16_SINT,
        0x04 => return if (float) vulkan.VK_FORMAT_R32G32_SFLOAT else if (uint) vulkan.VK_FORMAT_R32G32_UINT else vulkan.VK_FORMAT_R32G32_SINT,
        0x0A, 0x33 => return if (unorm) vulkan.VK_FORMAT_R8G8B8A8_UNORM else if (snorm) vulkan.VK_FORMAT_R8G8B8A8_SNORM else if (uint) vulkan.VK_FORMAT_R8G8B8A8_UINT else if (sint) vulkan.VK_FORMAT_R8G8B8A8_SINT else vulkan.VK_FORMAT_R8G8B8A8_UNORM,
        0x0F => return if (unorm) vulkan.VK_FORMAT_R16G16_UNORM else if (snorm) vulkan.VK_FORMAT_R16G16_SNORM else if (float) vulkan.VK_FORMAT_R16G16_SFLOAT else if (uint) vulkan.VK_FORMAT_R16G16_UINT else vulkan.VK_FORMAT_R16G16_SINT,
        0x12 => return if (float) vulkan.VK_FORMAT_R32_SFLOAT else if (uint) vulkan.VK_FORMAT_R32_UINT else vulkan.VK_FORMAT_R32_SINT,
        0x18 => return if (unorm) vulkan.VK_FORMAT_R8G8_UNORM else if (snorm) vulkan.VK_FORMAT_R8G8_SNORM else if (uint) vulkan.VK_FORMAT_R8G8_UINT else vulkan.VK_FORMAT_R8G8_SINT,
        0x1B => return if (unorm) vulkan.VK_FORMAT_R16_UNORM else if (snorm) vulkan.VK_FORMAT_R16_SNORM else if (float) vulkan.VK_FORMAT_R16_SFLOAT else if (uint) vulkan.VK_FORMAT_R16_UINT else vulkan.VK_FORMAT_R16_SINT,
        0x1D, 0x34 => return if (unorm) vulkan.VK_FORMAT_R8_UNORM else if (snorm) vulkan.VK_FORMAT_R8_SNORM else if (uint) vulkan.VK_FORMAT_R8_UINT else vulkan.VK_FORMAT_R8_SINT,
        else => return vulkan.VK_FORMAT_R32G32B32A32_SFLOAT,
    }
}

fn factor(value: u32) vulkan.VkBlendFactor {
    switch (value) {
        0x1, 0x4000 => return vulkan.VK_BLEND_FACTOR_ZERO,
        0x2, 0x4001 => return vulkan.VK_BLEND_FACTOR_ONE,
        0x3, 0x4300 => return vulkan.VK_BLEND_FACTOR_SRC_COLOR,
        0x4, 0x4301 => return vulkan.VK_BLEND_FACTOR_ONE_MINUS_SRC_COLOR,
        0x5, 0x4302 => return vulkan.VK_BLEND_FACTOR_SRC_ALPHA,
        0x6, 0x4303 => return vulkan.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        0x7, 0x4304 => return vulkan.VK_BLEND_FACTOR_DST_ALPHA,
        0x8, 0x4305 => return vulkan.VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA,
        0x9, 0x4306 => return vulkan.VK_BLEND_FACTOR_DST_COLOR,
        0xA, 0x4307 => return vulkan.VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR,
        0xB, 0x4308 => return vulkan.VK_BLEND_FACTOR_SRC_ALPHA_SATURATE,
        0xE, 0xC001 => return vulkan.VK_BLEND_FACTOR_CONSTANT_COLOR,
        0xF, 0xC002 => return vulkan.VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR,
        0xC003 => return vulkan.VK_BLEND_FACTOR_CONSTANT_ALPHA,
        0xC004 => return vulkan.VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA,
        else => return vulkan.VK_BLEND_FACTOR_ONE,
    }
}

fn equation(value: u32) vulkan.VkBlendOp {
    switch (value) {
        2, 0x800A => return vulkan.VK_BLEND_OP_SUBTRACT,
        3, 0x800B => return vulkan.VK_BLEND_OP_REVERSE_SUBTRACT,
        4, 0x8007 => return vulkan.VK_BLEND_OP_MIN,
        5, 0x8008 => return vulkan.VK_BLEND_OP_MAX,
        else => return vulkan.VK_BLEND_OP_ADD,
    }
}

fn topology(value: u32) vulkan.VkPrimitiveTopology {
    switch (value & 0xFFFF) {
        0 => return vulkan.VK_PRIMITIVE_TOPOLOGY_POINT_LIST,
        1 => return vulkan.VK_PRIMITIVE_TOPOLOGY_LINE_LIST,
        2, 3 => return vulkan.VK_PRIMITIVE_TOPOLOGY_LINE_STRIP,
        5 => return vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP,
        6, 9 => return vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_FAN,
        else => return vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
    }
}

const Layout = struct {
    attributes: [MAX_ATTRIBUTES]vulkan.VkVertexInputAttributeDescription = undefined,
    attribute_count: u32 = 0,
    bindings: [MAX_ATTRIBUTES]vulkan.VkVertexInputBindingDescription = undefined,
    binding_count: u32 = 0,
    key: u64 = 0xCBF29CE484222325,

    fn mix(self: *Layout, value: u64) void {
        self.key = (self.key ^ value) *% 0x100000001B3;
    }
};

fn descriptor_layout(info: *const shader.Info, stage_flag: vulkan.VkShaderStageFlags) vulkan.VkDescriptorSetLayout {
    var bindings: [18 + shader.MAX_TEXTURES + 16]vulkan.VkDescriptorSetLayoutBinding = undefined;
    var count: u32 = 0;
    for (0..18) |i| {
        if (((info.cbuf_mask >> @intCast(i)) & 1) != 0) {
            bindings[count] = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
            bindings[count].binding = @intCast(i);
            bindings[count].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
            bindings[count].descriptorCount = 1;
            bindings[count].stageFlags = stage_flag;
            count = count + 1;
        }
    }
    for (0..info.storage_count) |i| {
        bindings[count] = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
        bindings[count].binding = spirv_module.STORAGE_BINDING + @as(u32, @intCast(i));
        bindings[count].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        bindings[count].descriptorCount = 1;
        bindings[count].stageFlags = stage_flag;
        count = count + 1;
    }
    for (0..info.texture_count) |i| {
        bindings[count] = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
        bindings[count].binding = 32 + @as(u32, @intCast(i));
        bindings[count].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        bindings[count].descriptorCount = 1;
        bindings[count].stageFlags = stage_flag;
        count = count + 1;
    }
    var info_create = std.mem.zeroes(vulkan.VkDescriptorSetLayoutCreateInfo);
    info_create.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    info_create.bindingCount = count;
    info_create.pBindings = &bindings;
    var layout: vulkan.VkDescriptorSetLayout = null;
    vk.check(vk.f.create_descriptor_set_layout.?(vk.device, &info_create, null, &layout), "Vulkan set layout error");
    return layout;
}

fn pipeline_for(r: *const Regs, target: *const Target, vertex: *const Compiled, fragment: *const Compiled, layout: *const Layout, topology_value: u32) ?*PipelineEntry {
    var key: u64 = layout.key;
    key = (key ^ vertex.serial) *% 0x100000001B3;
    key = (key ^ fragment.serial) *% 0x100000001B3;
    key = (key ^ target.format) *% 0x100000001B3;
    key = (key ^ (topology_value & 0xFFFF)) *% 0x100000001B3;
    for (0..8) |i| {
        key = (key ^ r[0x4CF + i]) *% 0x100000001B3;
    }
    key = (key ^ r[0x4D8]) *% 0x100000001B3;
    key = (key ^ r[0x4B9]) *% 0x100000001B3;
    for (0..7) |i| {
        key = (key ^ r[0x780 + i]) *% 0x100000001B3;
    }
    key = (key ^ r[0x680]) *% 0x100000001B3;
    for ([_]usize{ 0x646, 0x647, 0x648, 0x4EB, 0x36B, 0x370, 0x371, 0x372, 0x56F, 0x61F, 0x55B, 0x4C7, 0x4C8, 0x4C9, 0x4CA, 0xDF, 0x64F, 0x66F, 0x671, 0x672, 0x591, 0x54F, 0x55C, 0x4EB }) |index| {
        key = (key ^ r[index]) *% 0x100000001B3;
    }
    if (target.cached) {
        key = (key ^ target.color_count) *% 0x100000001B3;
        for (1..target.color_count) |i| {
            key = (key ^ target.color_formats[i]) *% 0x100000001B3;
        }
        key = (key ^ r[0x3E4]) *% 0x100000001B3;
        for (1..8) |i| {
            key = (key ^ r[0x680 + i]) *% 0x100000001B3;
            key = (key ^ r[0x4D8 + i]) *% 0x100000001B3;
            for (0..7) |k| {
                key = (key ^ r[0x780 + i * 8 + k]) *% 0x100000001B3;
            }
        }
    }
    if (target.depth_format != 0) {
        key = (key ^ target.depth_format) *% 0x100000001B3;
        for ([_]usize{ 0x4B3, 0x4BA, 0x4C3, 0x4E0, 0x4E1, 0x4E2, 0x4E3, 0x4E4, 0x4E5, 0x4E6, 0x4E7, 0x565, 0x566, 0x567, 0x568, 0x569, 0x3D5, 0x3D6, 0x3D7 }) |index| {
            key = (key ^ r[index]) *% 0x100000001B3;
        }
    }
    pipeline_clock = pipeline_clock + 1;
    for (0..PIPELINE_SLOTS) |i| {
        if (pipelines[i].used and pipelines[i].key == key) {
            pipelines[i].last_use = pipeline_clock;
            return &pipelines[i];
        }
    }
    var pick: usize = 0;
    var pick_use: u64 = std.math.maxInt(u64);
    for (0..PIPELINE_SLOTS) |i| {
        if (!pipelines[i].used) {
            pick = i;
            break;
        }
        if (pipelines[i].last_use < pick_use) {
            pick_use = pipelines[i].last_use;
            pick = i;
        }
    }
    if (pipelines[pick].used) {
        finish();
        vk.f.destroy_pipeline.?(vk.device, pipelines[pick].pipeline, null);
        vk.f.destroy_pipeline_layout.?(vk.device, pipelines[pick].layout, null);
        pipelines[pick] = .{};
    }
    for (pick..pick + 1) |i| {
        const entry = &pipelines[i];
        entry.set_layouts[0] = descriptor_layout(&vertex.info, vulkan.VK_SHADER_STAGE_VERTEX_BIT);
        entry.set_layouts[1] = descriptor_layout(&fragment.info, vulkan.VK_SHADER_STAGE_FRAGMENT_BIT);
        var layout_info = std.mem.zeroes(vulkan.VkPipelineLayoutCreateInfo);
        layout_info.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
        layout_info.setLayoutCount = 2;
        layout_info.pSetLayouts = &entry.set_layouts;
        const render_area_range: vulkan.VkPushConstantRange = .{ .stageFlags = vulkan.VK_SHADER_STAGE_VERTEX_BIT, .offset = 0, .size = 16 };
        layout_info.pushConstantRangeCount = 1;
        layout_info.pPushConstantRanges = &render_area_range;
        vk.check(vk.f.create_pipeline_layout.?(vk.device, &layout_info, null, &entry.layout), "Vulkan pipeline layout error");

        var stages: [2]vulkan.VkPipelineShaderStageCreateInfo = undefined;
        stages[0] = std.mem.zeroes(vulkan.VkPipelineShaderStageCreateInfo);
        stages[0].sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        stages[0].stage = vulkan.VK_SHADER_STAGE_VERTEX_BIT;
        stages[0].module = vertex.module;
        stages[0].pName = "main";
        stages[1] = stages[0];
        stages[1].stage = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;
        stages[1].module = fragment.module;

        var vertex_input = std.mem.zeroes(vulkan.VkPipelineVertexInputStateCreateInfo);
        vertex_input.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
        vertex_input.vertexBindingDescriptionCount = layout.binding_count;
        vertex_input.pVertexBindingDescriptions = &layout.bindings;
        vertex_input.vertexAttributeDescriptionCount = layout.attribute_count;
        vertex_input.pVertexAttributeDescriptions = &layout.attributes;

        var assembly = std.mem.zeroes(vulkan.VkPipelineInputAssemblyStateCreateInfo);
        assembly.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
        assembly.topology = topology(topology_value);
        // SupportsPrimitiveRestart: list topologies cannot restart without VK_EXT_primitive_topology_list_restart.
        const restart_topology = assembly.topology != vulkan.VK_PRIMITIVE_TOPOLOGY_POINT_LIST and assembly.topology != vulkan.VK_PRIMITIVE_TOPOLOGY_LINE_LIST and assembly.topology != vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST and assembly.topology != vulkan.VK_PRIMITIVE_TOPOLOGY_LINE_LIST_WITH_ADJACENCY and assembly.topology != vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST_WITH_ADJACENCY and assembly.topology != vulkan.VK_PRIMITIVE_TOPOLOGY_PATCH_LIST;
        assembly.primitiveRestartEnable = if (r[0x591] != 0 and restart_topology) vulkan.VK_TRUE else vulkan.VK_FALSE;

        var viewport_state = std.mem.zeroes(vulkan.VkPipelineViewportStateCreateInfo);
        viewport_state.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
        viewport_state.viewportCount = 1;
        viewport_state.scissorCount = 1;

        var raster = std.mem.zeroes(vulkan.VkPipelineRasterizationStateCreateInfo);
        raster.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
        // MakePipeline rasterization state of vk_graphics_pipeline.cpp.
        const polygon_front = r[0x36B];
        raster.polygonMode = if (vk.features & vk.FEATURE_FILL_MODE_NON_SOLID == 0) vulkan.VK_POLYGON_MODE_FILL else switch (polygon_front) {
            0x1B00 => vulkan.VK_POLYGON_MODE_POINT,
            0x1B01 => vulkan.VK_POLYGON_MODE_LINE,
            else => vulkan.VK_POLYGON_MODE_FILL,
        };
        // MaxwellDepthClampClip without VK_EXT_depth_clip_enable: depth clamp replaces clipping on Z.
        const clip_geometry = (r[0x64F] >> 11) & 7;
        const clips_z = clip_geometry == 1 or clip_geometry == 3 or clip_geometry == 5;
        raster.depthClampEnable = if (!clips_z and vk.features & vk.FEATURE_DEPTH_CLAMP != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
        raster.rasterizerDiscardEnable = if (r[0xDF] == 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
        raster.cullMode = if ((r[0x646] & 1) != 0) switch (r[0x648]) {
            0x404 => vulkan.VK_CULL_MODE_FRONT_BIT,
            0x408 => vulkan.VK_CULL_MODE_FRONT_AND_BACK,
            else => vulkan.VK_CULL_MODE_BACK_BIT,
        } else vulkan.VK_CULL_MODE_NONE;
        var clockwise = r[0x647] == 0x900;
        if (((r[0x4EB] >> 4) & 1) != 0) {
            clockwise = !clockwise;
        }
        raster.frontFace = if (clockwise) vulkan.VK_FRONT_FACE_CLOCKWISE else vulkan.VK_FRONT_FACE_COUNTER_CLOCKWISE;
        const bias_enable_register: usize = switch (polygon_front) {
            0x1B00 => 0x370,
            0x1B01 => 0x371,
            else => 0x372,
        };
        raster.depthBiasEnable = if ((r[bias_enable_register] & 1) != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
        raster.depthBiasConstantFactor = @as(f32, @bitCast(r[0x56F])) / 2.0;
        raster.depthBiasClamp = @bitCast(r[0x61F]);
        raster.depthBiasSlopeFactor = @bitCast(r[0x55B]);
        raster.lineWidth = 1.0;

        var multisample = std.mem.zeroes(vulkan.VkPipelineMultisampleStateCreateInfo);
        multisample.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
        multisample.rasterizationSamples = vulkan.VK_SAMPLE_COUNT_1_BIT;
        multisample.alphaToCoverageEnable = if ((r[0x54F] & 1) != 0 and fragment.info.writes_color0) vulkan.VK_TRUE else vulkan.VK_FALSE;

        // FixedPipelineState::BlendingAttachment::Refresh for every color attachment.
        var attachments: [8]vulkan.VkPipelineColorBlendAttachmentState = undefined;
        const attachment_count: u32 = if (target.cached) target.color_count else 1;
        for (0..attachment_count) |ai| {
            const attachment = &attachments[ai];
            attachment.* = std.mem.zeroes(vulkan.VkPipelineColorBlendAttachmentState);
            const mask = if (target.cached and (r[0x3E4] & 1) != 0) r[0x680] else r[0x680 + ai];
            attachment.colorWriteMask = (if ((mask & 0x1) != 0) @as(u32, vulkan.VK_COLOR_COMPONENT_R_BIT) else 0) | (if ((mask & 0x10) != 0) @as(u32, vulkan.VK_COLOR_COMPONENT_G_BIT) else 0) | (if ((mask & 0x100) != 0) @as(u32, vulkan.VK_COLOR_COMPONENT_B_BIT) else 0) | (if ((mask & 0x1000) != 0) @as(u32, vulkan.VK_COLOR_COMPONENT_A_BIT) else 0);
            if (r[0x4D8 + ai] != 0) {
                const per_target = r[0x4B9] != 0;
                const t = 0x780 + ai * 8;
                const sep = if (per_target) r[t] else r[0x4CF];
                const color_op = if (per_target) r[t + 1] else r[0x4D0];
                const color_src = if (per_target) r[t + 2] else r[0x4D1];
                const color_dst = if (per_target) r[t + 3] else r[0x4D2];
                const alpha_op = if (per_target) r[t + 4] else r[0x4D3];
                const alpha_src = if (per_target) r[t + 5] else r[0x4D4];
                const alpha_dst = if (per_target) r[t + 6] else r[0x4D6];
                attachment.blendEnable = vulkan.VK_TRUE;
                attachment.colorBlendOp = equation(color_op);
                attachment.srcColorBlendFactor = factor(color_src);
                attachment.dstColorBlendFactor = factor(color_dst);
                if (sep != 0) {
                    attachment.alphaBlendOp = equation(alpha_op);
                    attachment.srcAlphaBlendFactor = factor(alpha_src);
                    attachment.dstAlphaBlendFactor = factor(alpha_dst);
                } else {
                    attachment.alphaBlendOp = attachment.colorBlendOp;
                    attachment.srcAlphaBlendFactor = attachment.srcColorBlendFactor;
                    attachment.dstAlphaBlendFactor = attachment.dstColorBlendFactor;
                }
            }
        }
        var blend = std.mem.zeroes(vulkan.VkPipelineColorBlendStateCreateInfo);
        blend.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
        blend.attachmentCount = attachment_count;
        blend.pAttachments = &attachments;
        blend.logicOpEnable = if (r[0x671] != 0 and vk.features & vk.FEATURE_LOGIC_OP != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
        blend.logicOp = @intCast((r[0x672] -% 0x1500) & 0xF);
        blend.blendConstants = .{ @bitCast(r[0x4C7]), @bitCast(r[0x4C8]), @bitCast(r[0x4C9]), @bitCast(r[0x4CA]) };

        const dynamic_states = [4]vulkan.VkDynamicState{ vulkan.VK_DYNAMIC_STATE_VIEWPORT, vulkan.VK_DYNAMIC_STATE_SCISSOR, vulkan.VK_DYNAMIC_STATE_LINE_WIDTH, vulkan.VK_DYNAMIC_STATE_DEPTH_BOUNDS };
        var dynamic = std.mem.zeroes(vulkan.VkPipelineDynamicStateCreateInfo);
        dynamic.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
        dynamic.dynamicStateCount = 4;
        dynamic.pDynamicStates = &dynamic_states;

        const color_format = target.image.format;
        var color_formats: [8]vulkan.VkFormat = @splat(color_format);
        if (target.cached) {
            color_formats = target.color_formats;
        }
        var rendering = std.mem.zeroes(vulkan.VkPipelineRenderingCreateInfo);
        rendering.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO;
        rendering.colorAttachmentCount = attachment_count;
        rendering.pColorAttachmentFormats = &color_formats;
        var depth_stencil = std.mem.zeroes(vulkan.VkPipelineDepthStencilStateCreateInfo);
        depth_stencil.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO;
        if (target.depth_format != 0) {
            rendering.depthAttachmentFormat = target.depth_format;
            if (target.depth_stencil) {
                rendering.stencilAttachmentFormat = target.depth_format;
            }
            depth_stencil.depthTestEnable = if ((r[0x4B3] & 1) != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
            depth_stencil.depthWriteEnable = if ((r[0x4BA] & 1) != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
            depth_stencil.depthCompareOp = compare_op(r[0x4C3]);
            if (target.depth_stencil and (r[0x4E0] & 1) != 0) {
                depth_stencil.stencilTestEnable = vulkan.VK_TRUE;
                depth_stencil.front = stencil_state(r, false);
                depth_stencil.back = stencil_state(r, true);
            }
            depth_stencil.depthBoundsTestEnable = if (r[0x66F] != 0 and vk.features & vk.FEATURE_DEPTH_BOUNDS != 0) vulkan.VK_TRUE else vulkan.VK_FALSE;
            depth_stencil.maxDepthBounds = 1.0;
        }

        var create = std.mem.zeroes(vulkan.VkGraphicsPipelineCreateInfo);
        create.sType = vulkan.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
        create.pNext = &rendering;
        create.stageCount = 2;
        create.pStages = &stages;
        create.pVertexInputState = &vertex_input;
        create.pInputAssemblyState = &assembly;
        create.pViewportState = &viewport_state;
        create.pRasterizationState = &raster;
        create.pMultisampleState = &multisample;
        create.pColorBlendState = &blend;
        create.pDepthStencilState = &depth_stencil;
        create.pDynamicState = &dynamic;
        create.layout = entry.layout;
        vk.check(vk.f.create_graphics_pipelines.?(vk.device, null, 1, &create, null, &entry.pipeline), "Vulkan pipeline error");
        entry.used = true;
        entry.key = key;
        entry.last_use = pipeline_clock;
        return entry;
    }
    return null;
}

fn bound_buffer(stage_index: usize, slot: usize) ?CbufBinding {
    const binding = cbuf_binding[stage_index][slot];
    if (!binding.enabled or binding.address == 0) {
        return null;
    }
    return binding;
}

pub var prof_draw_ns: u64 = 0;
pub var prof_tex_ns: u64 = 0;
pub var prof_cbuf_ns: u64 = 0;
pub var prof_vertex_ns: u64 = 0;
pub var prof_pipeline_ns: u64 = 0;

fn highest_index(items: anytype) u32 {
    const T = @TypeOf(items[0]);
    const lanes = 32 / @sizeOf(T);
    var best: @Vector(lanes, T) = @splat(0);
    for (0..items.len / lanes) |k| {
        const chunk: @Vector(lanes, T) = items[k * lanes ..][0..lanes].*;
        best = @max(best, chunk);
    }
    var result: u32 = @reduce(.Max, best);
    for (items[items.len / lanes * lanes ..]) |value| {
        result = @max(result, value);
    }
    return result;
}

const MAX_TEX = shader.MAX_TEXTURES;
var pre_views: [MAX_TEX]u32 = @splat(0);
var pre_tsc: [MAX_TEX][8]u32 = undefined;

// Reads the TIC/TSC of texture i of the fragment shader (handle from the bound constant buffer).
fn read_descriptors(r: *const Regs, fragment: *const Compiled, i: usize, tic: *[8]u32, tsc: *[8]u32) bool {
    const tic_base = (@as(u64, r[0x55D]) << 32) | r[0x55E];
    const tsc_base = (@as(u64, r[0x557]) << 32) | r[0x558];
    const texture_slot = r[0x982];
    var handle: u32 = 0;
    const encoded = fragment.info.texture_offsets[i];
    const handle_slot: usize = if ((encoded & 0x80000000) != 0) (encoded >> 16) & 0x1F else texture_slot;
    const handle_offset: u64 = if ((encoded & 0x80000000) != 0) encoded & 0xFFFF else encoded;
    if (bound_buffer(4, handle_slot)) |binding| {
        var bytes: [4]u8 = undefined;
        if (guest_read(binding.address + handle_offset, &bytes)) {
            handle = std.mem.readInt(u32, &bytes, .little);
        }
    }
    var tic_bytes: [32]u8 = undefined;
    var tsc_bytes: [32]u8 = undefined;
    if (!guest_read(tic_base + @as(u64, handle & 0xFFFFF) * 32, &tic_bytes) or !guest_read(tsc_base + @as(u64, (handle >> 20) & 0xFFF) * 32, &tsc_bytes)) {
        return false;
    }
    for (0..8) |k| {
        tic[k] = std.mem.readInt(u32, tic_bytes[k * 4 ..][0..4], .little);
        tsc[k] = std.mem.readInt(u32, tsc_bytes[k * 4 ..][0..4], .little);
    }
    return true;
}

// GetViewportState of vk_rasterizer.cpp (viewport 0, no resolution scaling, no NV viewport swizzle).
fn guest_viewport(r: *const Regs) vulkan.VkViewport {
    const lower_left = (r[0x4EB] & 1) != 0;
    const surface_width: f32 = @floatFromInt(@max(r[0x3FE] & 0xFFFF, 1));
    const surface_height_raw: u32 = r[0x3FE] >> 16;
    const surface_height: f32 = @floatFromInt(@max(surface_height_raw, 1));
    if ((r[0x64B] & 1) == 0) {
        // viewport_scale_offset_enabled == 0: the viewport is the surface clip rectangle.
        var y: f32 = @floatFromInt(r[0x3FD] >> 16);
        var height = surface_height;
        if (lower_left) {
            y += height;
            height = -height;
        }
        return .{ .x = @floatFromInt(r[0x3FD] & 0xFFFF), .y = y, .width = surface_width, .height = height, .minDepth = 0.0, .maxDepth = 1.0 };
    }
    const scale_x: f32 = @bitCast(r[0x280]);
    const scale_y: f32 = @bitCast(r[0x281]);
    const scale_z: f32 = @bitCast(r[0x282]);
    const translate_x: f32 = @bitCast(r[0x283]);
    const translate_y: f32 = @bitCast(r[0x284]);
    const translate_z: f32 = @bitCast(r[0x285]);
    const x = translate_x - scale_x;
    const width = scale_x * 2.0;
    var y = translate_y - scale_y;
    var height = scale_y * 2.0;
    // Without VK_NV_viewport_swizzle Eden negates Y when the guest swizzle says NegativeY.
    const y_negate = ((r[0x286] >> 4) & 7) == 3;
    if (lower_left) {
        const clip_height: f32 = @floatFromInt(surface_height_raw);
        const flip_height = if (height < clip_height) height else clip_height;
        y += flip_height;
        height = -height;
    }
    if (y_negate) {
        y += height;
        height = -height;
    }
    const reduce_z: f32 = if (r[0x35F] == 0) 1.0 else 0.0;
    return .{
        .x = x,
        .y = y,
        .width = if (width != 0.0) width else 1.0,
        .height = if (height != 0.0) height else 1.0,
        .minDepth = std.math.clamp(translate_z - scale_z * reduce_z, 0.0, 1.0),
        .maxDepth = std.math.clamp(translate_z + scale_z, 0.0, 1.0),
    };
}

// GetScissorState / UpdateScissorsState of vk_rasterizer.cpp (scissor 0, no resolution scaling).
fn guest_scissor(r: *const Regs) vulkan.VkRect2D {
    const lower_left = (r[0x4EB] & 1) != 0;
    const clip_height: i32 = @intCast(r[0x3FE] >> 16);
    if ((r[0x64B] & 1) == 0) {
        const x: i32 = @intCast(r[0x3FD] & 0xFFFF);
        const height: i32 = @intCast(@max(clip_height, 1));
        var y: i32 = @intCast(r[0x3FD] >> 16);
        if (lower_left) {
            y = clip_height - (y + height);
        }
        return .{ .offset = .{ .x = x, .y = y }, .extent = .{ .width = @max(r[0x3FE] & 0xFFFF, 1), .height = @intCast(height) } };
    }
    if ((r[0x380] & 1) == 0) {
        return .{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = 0x7FFFFFFF, .height = 0x7FFFFFFF } };
    }
    const min_x: i32 = @intCast(r[0x381] & 0xFFFF);
    const max_x: i32 = @intCast(r[0x381] >> 16);
    const src_min_y: i32 = @intCast(r[0x382] & 0xFFFF);
    const src_max_y: i32 = @intCast(r[0x382] >> 16);
    var min_y = if (lower_left) clip_height - src_max_y else src_min_y;
    var max_y = if (lower_left) clip_height - src_min_y else src_max_y;
    min_y = @max(min_y, 0);
    max_y = @max(max_y, 0);
    return .{ .offset = .{ .x = min_x, .y = min_y }, .extent = .{ .width = @intCast(@max(max_x - min_x, 0)), .height = @intCast(@max(max_y - min_y, 0)) } };
}

pub fn draw(r: *const Regs, indexed_request: bool) void {
    if (!started) {
        return;
    }
    if (use_cache) {
        vc.lock();
    }
    defer if (use_cache) vc.unlock();
    const draw_started = vk.clock_ns();
    defer prof_draw_ns +%= vk.clock_ns() -% draw_started;
    const target = (if (use_cache) cache_target_for(r, 0) else target_for(r, 0)) orelse {
        draws_skipped = draws_skipped + 1;
        skip_reasons[0] = skip_reasons[0] + 1;
        return;
    };
    const program = (@as(u64, r[0x582]) << 32) | r[0x583];
    const vertex = if (compiled_shader(r, program + r[0x801 + 16], shader.STAGE_VERTEX)) |found| found else {
        draws_skipped = draws_skipped + 1;
        skip_reasons[1] = skip_reasons[1] + 1;
        return;
    };
    const fragment = if (compiled_shader(r, program + r[0x801 + 16 * 5], shader.STAGE_FRAGMENT)) |found| found else {
        draws_skipped = draws_skipped + 1;
        skip_reasons[2] = skip_reasons[2] + 1;
        return;
    };

    if (use_cache) {
        // Eden prepares every image view before the draw is recorded (uploads may submit work).
        for (0..fragment.info.texture_count) |i| {
            var tic: [8]u32 = undefined;
            pre_views[i] = 0;
            if (read_descriptors(r, fragment, i, &tic, &pre_tsc[i])) {
                pre_views[i] = vc.cache.visit_tic(&tic);
            }
        }
    }
    if (batch_draws >= BATCH_DRAWS or ring_used - vk.current * RING_PART > RING_PART / 2) {
        flush();
    }
    batch_draws = batch_draws + 1;
    debug_tex_set = false;
    vk.begin();

    var index_count: u32 = r[0x5F8];
    var indexed = indexed_request and index_count != 0;
    const first_index: u32 = r[0x5F7];
    var index_format = r[0x5F6];
    var index_bytes: u32 = if (index_format == 2) 4 else 2;
    var max_index: u32 = 0;
    var index_offset: usize = 0;
    var vertex_count: u32 = r[0x35E];
    const first_vertex: u32 = r[0x35D];
    if (indexed) {
        const index_address = ((@as(u64, r[0x5F2]) << 32) | r[0x5F3]) + @as(u64, first_index) * (if (index_format == 0) 1 else index_bytes);
        const raw_bytes: usize = index_count * (if (index_format == 0) @as(u32, 1) else index_bytes);
        const raw_offset = ring_alloc(raw_bytes, 16);
        if (!guest_read(index_address, (ring.mapped + raw_offset)[0..raw_bytes])) {
            draws_skipped = draws_skipped + 1;
            skip_reasons[3] = skip_reasons[3] + 1;
            return;
        }
        index_offset = raw_offset;
        if (index_format == 0) {
            index_offset = ring_alloc(index_count * 2, 16);
            for (0..index_count) |i| {
                std.mem.writeInt(u16, (ring.mapped + index_offset + i * 2)[0..2], (ring.mapped + raw_offset)[i], .little);
            }
        }
        if (index_bytes == 4 and index_format == 2) {
            max_index = highest_index(@as([*]align(1) const u32, @ptrCast(ring.mapped + index_offset))[0..index_count]);
        } else {
            max_index = highest_index(@as([*]align(1) const u16, @ptrCast(ring.mapped + index_offset))[0..index_count]);
        }
        vertex_count = max_index + 1;
    } else {
        index_count = 0;
    }
    const base_vertex: u32 = if (indexed) r[0x50D] else 0;

    var topology_value: u32 = r[0x586] & 0xFFFF;
    if (topology_value == 7 or topology_value == 8) {
        const source_count: u32 = if (indexed) index_count else vertex_count;
        const quads: u32 = if (topology_value == 7) source_count / 4 else (if (source_count >= 4) (source_count - 2) / 2 else 0);
        if (quads == 0) {
            return;
        }
        const out_count = quads * 6;
        const out_offset = ring_alloc(@as(usize, out_count) * 4, 16);
        for (0..quads) |q| {
            var corner: [4]u32 = undefined;
            for (0..4) |k| {
                var position: usize = 0;
                if (topology_value == 7) {
                    position = q * 4 + k;
                } else {
                    const strip = [4]usize{ 0, 1, 3, 2 };
                    position = q * 2 + strip[k];
                }
                if (indexed) {
                    corner[k] = if (index_bytes == 4) std.mem.readInt(u32, (ring.mapped + index_offset + position * 4)[0..4], .little) else std.mem.readInt(u16, (ring.mapped + index_offset + position * 2)[0..2], .little);
                } else {
                    corner[k] = first_vertex + @as(u32, @intCast(position));
                }
            }
            const order = [6]usize{ 0, 1, 2, 0, 2, 3 };
            for (0..6) |k| {
                std.mem.writeInt(u32, (ring.mapped + out_offset + (q * 6 + k) * 4)[0..4], corner[order[k]], .little);
            }
        }
        if (!indexed) {
            vertex_count = first_vertex + source_count;
        }
        indexed = true;
        index_count = out_count;
        index_offset = out_offset;
        index_format = 2;
        index_bytes = 4;
        topology_value = 4;
    }

    var layout: Layout = .{};
    var buffer_offsets: [MAX_ATTRIBUTES]u64 = @splat(0);
    var used_streams: u32 = 0;
    for (0..MAX_ATTRIBUTES) |i| {
        if (((vertex.info.input_mask >> @intCast(i)) & 1) == 0) {
            continue;
        }
        const word = r[0x458 + i];
        if ((word & 0x40) != 0) {
            continue;
        }
        const stream = word & 0x1F;
        const size = (word >> 21) & 0x3F;
        const kind = (word >> 27) & 7;
        layout.attributes[layout.attribute_count] = .{ .location = @intCast(i), .binding = stream, .format = vertex_format(size, kind), .offset = (word >> 7) & 0x3FFF };
        layout.attribute_count = layout.attribute_count + 1;
        layout.mix(word);
        used_streams = used_streams | (@as(u32, 1) << @intCast(stream));
    }
    for (0..MAX_ATTRIBUTES) |i| {
        if (((used_streams >> @intCast(i)) & 1) == 0) {
            continue;
        }
        const stride = r[0x700 + i * 4] & 0xFFF;
        const address = (@as(u64, r[0x701 + i * 4]) << 32) | r[0x702 + i * 4];
        const signed_end: i64 = @as(i64, first_vertex) + @as(i64, @as(i32, @bitCast(base_vertex))) + @as(i64, vertex_count);
        if (signed_end < 0 or signed_end > 0x4000000) {
            draws_skipped = draws_skipped + 1;
            skip_reasons[4] = skip_reasons[4] + 1;
            return;
        }
        const total: usize = @as(usize, stride) * @as(usize, @intCast(signed_end)) + 64;
        const offset = ring_alloc(total, 16);
        if (!guest_read(address, (ring.mapped + offset)[0..total])) {
            draws_skipped = draws_skipped + 1;
            skip_reasons[4] = skip_reasons[4] + 1;
            return;
        }
        buffer_offsets[i] = offset;
        layout.bindings[layout.binding_count] = .{ .binding = @intCast(i), .stride = stride, .inputRate = vulkan.VK_VERTEX_INPUT_RATE_VERTEX };
        layout.binding_count = layout.binding_count + 1;
        layout.mix(stride);
    }

    const entry = if (pipeline_for(r, target, vertex, fragment, &layout, topology_value)) |found| found else {
        draws_skipped = draws_skipped + 1;
        skip_reasons[5] = skip_reasons[5] + 1;
        return;
    };

    if (debug_check and target.image.width == 1920 and debug_prints < 3 and vertex_count == 4) {
        debug_prints = debug_prints + 1;
        std.debug.print("DRAW {} vp scale {x} {x} trans {x} {x} attrs={}\n", .{ draws_done, r[0x280], r[0x281], r[0x283], r[0x284], layout.attribute_count });
        {
            const raw = ring.mapped + buffer_offsets[layout.attributes[0].binding];
            std.debug.print("  indices fmt={} first={} bytes={}:", .{ index_format, first_index, index_bytes });
            for (0..6) |q| {
                std.debug.print(" {}", .{if (index_bytes == 4) std.mem.readInt(u32, (ring.mapped + index_offset + q * 4)[0..4], .little) else std.mem.readInt(u16, (ring.mapped + index_offset + q * 2)[0..2], .little)});
            }
            std.debug.print("\n", .{});
            std.debug.print("  raw first_vertex={} count={} topo={x} r586={x} r35d={x} r35e={x} r5f8={x} :", .{ first_vertex, vertex_count, topology_value, r[0x586], r[0x35D], r[0x35E], r[0x5F8] });
            for (0..30) |w| {
                std.debug.print(" {x:0>8}", .{std.mem.readInt(u32, raw[w * 4 ..][0..4], .little)});
            }
            std.debug.print("\n  stream: stride={} addr={x}:{x} r700={x}", .{ r[0x700 + layout.attributes[0].binding * 4] & 0xFFF, r[0x701 + layout.attributes[0].binding * 4], r[0x702 + layout.attributes[0].binding * 4], r[0x700 + layout.attributes[0].binding * 4] });
            std.debug.print("\n", .{});
        }
        for (0..layout.attribute_count) |a| {
            const at = layout.attributes[a];
            const base = buffer_offsets[at.binding];
            const stride = r[0x700 + at.binding * 4] & 0xFFF;
            std.debug.print("  attr loc={} fmt={} off={} stride={} first:", .{ at.location, at.format, at.offset, stride });
            for (0..4) |v| {
                const p = ring.mapped + base + v * stride + at.offset;
                std.debug.print(" {x:0>8} {x:0>8} {x:0>8} {x:0>8} |", .{ std.mem.readInt(u32, p[0..4], .little), std.mem.readInt(u32, p[4..8], .little), std.mem.readInt(u32, p[8..12], .little), std.mem.readInt(u32, p[12..16], .little) });
            }
            std.debug.print("\n", .{});
        }
        const infos = [2]*const shader.Info{ &vertex.info, &fragment.info };
        const slots = [2]usize{ 0, 4 };
        for (0..2) |st| {
            for (0..18) |slot| {
                if (((infos[st].cbuf_mask >> @intCast(slot)) & 1) == 0) {
                    continue;
                }
                if (bound_buffer(slots[st], slot)) |binding| {
                    std.debug.print("  cbuf stage={} slot={} addr={x} size={x}:", .{ st, slot, binding.address, binding.size });
                    var bytes: [256]u8 = undefined;
                    _ = guest_read(binding.address, &bytes);
                    for (0..64) |k| {
                        std.debug.print(" {x:0>8}", .{std.mem.readInt(u32, bytes[k * 4 ..][0..4], .little)});
                    }
                    std.debug.print("\n", .{});
                } else {
                    std.debug.print("  cbuf stage={} slot={} UNBOUND\n", .{ st, slot });
                }
            }
        }
    }

    var sets: [2]vulkan.VkDescriptorSet = undefined;
    var allocate = std.mem.zeroes(vulkan.VkDescriptorSetAllocateInfo);
    allocate.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    if (pool_dirty[vk.current]) {
        pool_dirty[vk.current] = false;
        _ = vk.f.reset_descriptor_pool.?(vk.device, descriptor_pools[vk.current], 0);
    }
    allocate.descriptorPool = descriptor_pools[vk.current];
    allocate.descriptorSetCount = 2;
    allocate.pSetLayouts = &entry.set_layouts;
    vk.check(vk.f.allocate_descriptor_sets.?(vk.device, &allocate, &sets), "Vulkan descriptor set error");

    var writes: [18 * 2 + shader.MAX_TEXTURES + 32]vulkan.VkWriteDescriptorSet = undefined;
    var buffer_infos: [18 * 2 + 32]vulkan.VkDescriptorBufferInfo = undefined;
    var image_infos: [shader.MAX_TEXTURES]vulkan.VkDescriptorImageInfo = undefined;
    var write_count: usize = 0;
    var buffer_count: usize = 0;
    var image_count: usize = 0;
    const stage_infos = [2]*const shader.Info{ &vertex.info, &fragment.info };
    const stage_slots = [2]usize{ 0, 4 };
    for (0..2) |s| {
        for (0..18) |slot| {
            if (((stage_infos[s].cbuf_mask >> @intCast(slot)) & 1) == 0) {
                continue;
            }
            var size: usize = 256;
            if (bound_buffer(stage_slots[s], slot)) |binding| {
                size = @min((@as(usize, binding.size) + 255) & ~@as(usize, 255), 0x10000);
            }
            const offset = ring_alloc(size, 256);
            @memset((ring.mapped + offset)[0..size], 0);
            if (bound_buffer(stage_slots[s], slot)) |binding| {
                _ = guest_read(binding.address, (ring.mapped + offset)[0..@min(binding.size, size)]);
            }
            buffer_infos[buffer_count] = .{ .buffer = ring.handle, .offset = offset, .range = size };
            writes[write_count] = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
            writes[write_count].sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            writes[write_count].dstSet = sets[s];
            writes[write_count].dstBinding = @intCast(slot);
            writes[write_count].descriptorCount = 1;
            writes[write_count].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
            writes[write_count].pBufferInfo = &buffer_infos[buffer_count];
            write_count = write_count + 1;
            buffer_count = buffer_count + 1;
        }
    }
    writeback_count = 0;
    for (0..2) |s| {
        for (0..stage_infos[s].storage_count) |i| {
            // Storage buffer descriptor in the bound constant buffer: 64-bit address and 32-bit size (Eden's StorageBufferBinding).
            var descriptor: [12]u8 = @splat(0);
            if (bound_buffer(stage_slots[s], stage_infos[s].storage_cbuf_index[i])) |binding| {
                _ = guest_read(binding.address + stage_infos[s].storage_cbuf_offset[i], &descriptor);
            }
            const address = std.mem.readInt(u64, descriptor[0..8], .little);
            const base = address & ~@as(u64, global_memory.MIN_SSBO_ALIGNMENT - 1);
            const size: usize = @min(@as(usize, std.mem.readInt(u32, descriptor[8..12], .little)) + @as(usize, @intCast(address - base)), RING_PART / 4);
            const range = @max((size + 15) & ~@as(usize, 15), 16);
            const offset = ring_alloc(range, 256);
            @memset((ring.mapped + offset)[0..range], 0);
            if (address != 0) {
                _ = guest_read(base, (ring.mapped + offset)[0..size]);
            }
            if (((stage_infos[s].storage_written >> @intCast(i)) & 1) != 0 and address != 0 and writeback_count < writebacks.len) {
                writebacks[writeback_count] = .{ .gpu = base, .ring_offset = offset, .size = size };
                writeback_count += 1;
            }
            buffer_infos[buffer_count] = .{ .buffer = ring.handle, .offset = offset, .range = range };
            writes[write_count] = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
            writes[write_count].sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            writes[write_count].dstSet = sets[s];
            writes[write_count].dstBinding = spirv_module.STORAGE_BINDING + @as(u32, @intCast(i));
            writes[write_count].descriptorCount = 1;
            writes[write_count].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            writes[write_count].pBufferInfo = &buffer_infos[buffer_count];
            write_count = write_count + 1;
            buffer_count = buffer_count + 1;
        }
    }
    const tic_base = (@as(u64, r[0x55D]) << 32) | r[0x55E];
    const tsc_base = (@as(u64, r[0x557]) << 32) | r[0x558];
    const texture_slot = r[0x982];
    for (0..fragment.info.texture_count) |i| {
        var handle: u32 = 0;
        const encoded = fragment.info.texture_offsets[i];
        const handle_slot: usize = if ((encoded & 0x80000000) != 0) (encoded >> 16) & 0x1F else texture_slot;
        const handle_offset: u64 = if ((encoded & 0x80000000) != 0) encoded & 0xFFFF else encoded;
        if (bound_buffer(4, handle_slot)) |binding| {
            var bytes: [4]u8 = undefined;
            if (guest_read(binding.address + handle_offset, &bytes)) {
                handle = std.mem.readInt(u32, &bytes, .little);
            }
        }
        var tic: [8]u32 = undefined;
        var tsc: [8]u32 = undefined;
        var tic_bytes: [32]u8 = undefined;
        var tsc_bytes: [32]u8 = undefined;
        if (!guest_read(tic_base + @as(u64, handle & 0xFFFFF) * 32, &tic_bytes) or !guest_read(tsc_base + @as(u64, (handle >> 20) & 0xFFF) * 32, &tsc_bytes)) {
            unsupported = unsupported + 1;
            continue;
        }
        for (0..8) |k| {
            tic[k] = std.mem.readInt(u32, tic_bytes[k * 4 ..][0..4], .little);
            tsc[k] = std.mem.readInt(u32, tsc_bytes[k * 4 ..][0..4], .little);
        }
        if (debug_check and draws_done >= debug_start and draws_done < debug_start + 14) {
            std.debug.print("TEX draw={} i={} off={x} slot={} handle={x} tic_addr={x}:{x} {}x{} fmt={x} tsc={x}\n", .{ draws_done, i, handle_offset, handle_slot, handle, tic[2] & 0xFFFF, tic[1], (tic[4] & 0xFFFF) + 1, (tic[5] & 0xFFFF) + 1, tic[0] & 0x7F, tsc[0] });
        }
        var sample_view: vulkan.VkImageView = null;
        var sample_integer = false;
        var sample_layout: vulkan.VkImageLayout = vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
        if (use_cache) {
            const view_id = pre_views[i];
            tsc = pre_tsc[i];
            if (view_id == 0 or view_id == 0xFFFFFFFF) {
                continue;
            }
            const host: *vc_vk.HostView = @ptrFromInt(vc.cache.view_host(view_id));
            sample_view = host.views[fragment.info.texture_types[i] & 0xFF];
            sample_integer = vc_surface.is_integer(vc.cache.view_base(view_id).format);
            if (sample_view == null) {
                continue;
            }
            sample_layout = vulkan.VK_IMAGE_LAYOUT_GENERAL;
        } else {
            const texture = if (texture_image(&tic)) |found| found else continue;
            sample_view = texture.view;
        }
        image_infos[image_count] = .{ .sampler = sampler_for(&tsc, sample_integer), .imageView = sample_view, .imageLayout = sample_layout };
        writes[write_count] = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
        writes[write_count].sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        writes[write_count].dstSet = sets[1];
        writes[write_count].dstBinding = 32 + @as(u32, @intCast(i));
        writes[write_count].descriptorCount = 1;
        writes[write_count].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        writes[write_count].pImageInfo = &image_infos[image_count];
        write_count = write_count + 1;
        image_count = image_count + 1;
    }
    vk.f.update_descriptor_sets.?(vk.device, @intCast(write_count), &writes, 0, null);

    to_layout(target, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    var color_attachment = std.mem.zeroes(vulkan.VkRenderingAttachmentInfo);
    color_attachment.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO;
    color_attachment.imageView = target.image.view;
    color_attachment.imageLayout = if (target.cached) vulkan.VK_IMAGE_LAYOUT_GENERAL else vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
    color_attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_LOAD;
    color_attachment.storeOp = vulkan.VK_ATTACHMENT_STORE_OP_STORE;
    var rendering = std.mem.zeroes(vulkan.VkRenderingInfo);
    rendering.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_INFO;
    rendering.renderArea = .{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = target.image.width, .height = target.image.height } };
    rendering.layerCount = 1;
    var color_attachments: [8]vulkan.VkRenderingAttachmentInfo = @splat(color_attachment);
    rendering.colorAttachmentCount = if (target.cached) target.color_count else 1;
    if (target.cached) {
        for (0..target.color_count) |ci| {
            color_attachments[ci].imageView = target.color_views[ci];
        }
    }
    rendering.pColorAttachments = &color_attachments;
    var depth_attachment = std.mem.zeroes(vulkan.VkRenderingAttachmentInfo);
    if (target.depth_view != null) {
        depth_attachment.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO;
        depth_attachment.imageView = target.depth_view;
        depth_attachment.imageLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL;
        depth_attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_LOAD;
        depth_attachment.storeOp = vulkan.VK_ATTACHMENT_STORE_OP_STORE;
        rendering.pDepthAttachment = &depth_attachment;
        if (target.depth_stencil) {
            rendering.pStencilAttachment = &depth_attachment;
        }
    }
    vk.f.cmd_begin_rendering.?(vk.cmd, &rendering);

    var viewport = guest_viewport(r);
    const scissor = guest_scissor(r);
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, entry.pipeline);
    vk.f.cmd_set_viewport.?(vk.cmd, 0, 1, &viewport);
    vk.f.cmd_set_scissor.?(vk.cmd, 0, 1, &scissor);
    // UpdateLineWidth / UpdateDepthBounds of vk_rasterizer.cpp.
    const line_width: f32 = if (vk.features & vk.FEATURE_WIDE_LINES != 0) @bitCast(if (r[0x55C] != 0) r[0x4EC] else r[0x4ED]) else 1.0;
    vk.f.cmd_set_line_width.?(vk.cmd, line_width);
    if (vk.features & vk.FEATURE_DEPTH_BOUNDS != 0) {
        vk.f.cmd_set_depth_bounds.?(vk.cmd, @bitCast(r[0x3E7]), @bitCast(r[0x3E8]));
    }
    vk.f.cmd_bind_descriptor_sets.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, entry.layout, 0, 2, &sets, 0, null);
    if (vertex.info.uses_render_area) {
        // RenderAreaPushConstant: the surface clip size.
        const area = [4]f32{ @floatFromInt(r[0x3FE] & 0xFFFF), @floatFromInt(r[0x3FE] >> 16), 0, 0 };
        vk.f.cmd_push_constants.?(vk.cmd, entry.layout, vulkan.VK_SHADER_STAGE_VERTEX_BIT, 0, 16, &area);
    }
    for (0..MAX_ATTRIBUTES) |i| {
        if (((used_streams >> @intCast(i)) & 1) != 0) {
            const offset: u64 = buffer_offsets[i];
            var handle = ring.handle;
            vk.f.cmd_bind_vertex_buffers.?(vk.cmd, @intCast(i), 1, &handle, &offset);
        }
    }
    if (indexed) {
        vk.f.cmd_bind_index_buffer.?(vk.cmd, ring.handle, index_offset, if (index_format == 2) vulkan.VK_INDEX_TYPE_UINT32 else vulkan.VK_INDEX_TYPE_UINT16);
        vk.f.cmd_draw_indexed.?(vk.cmd, index_count, 1, 0, @as(i32, @bitCast(base_vertex)), 0);
    } else {
        vk.f.cmd_draw.?(vk.cmd, vertex_count, 1, first_vertex, 0);
    }
    vk.f.cmd_end_rendering.?(vk.cmd);
    if (writeback_count != 0) {
        // The shader wrote storage buffers: the result has to be visible to the guest, so wait for the GPU and copy it back.
        finish();
        for (writebacks[0..writeback_count]) |entry_back| {
            guest_write(entry_back.gpu, (ring.mapped + entry_back.ring_offset)[0..entry_back.size]);
        }
        writeback_count = 0;
    }
    if (debug_check and draws_done >= debug_start and draws_done < debug_start + 40) {
        const slot = (@intFromPtr(target) - @intFromPtr(&targets)) / @sizeOf(Target);
        var info: [6]u64 = undefined;
        if (debug_scan(slot, &info)) {
            if (debug_tex[4] == 1) {
                var scan: [6]u64 = undefined;
                if (debug_scan(@intCast(debug_tex[3]), &scan)) {
                    debug_tex[3] = scan[4];
                }
            }
            debug_log[draws_done - debug_start] = .{ info[0], info[4], info[5], vertex_count, r[0x801 + 16], r[0x4CF], r[0x4D8], r[0x801 + 80], vertex.info.unsupported, fragment.info.unsupported, debug_tex[0], debug_tex[1], debug_tex[2], debug_tex[3], debug_tex[4], fragment.info.texture_count };
        }
    }
    if (debug_check and draws_done == debug_start) {
        debug_regs = .{ r[0x4B9], r[0x4EB], r[0x286], r[0x287], r[0x288], r[0x3FD], r[0x3FE], r[0x4D5], r[0x4D6], r[0x4D7], r[0x4D8], r[0x680], r[0x681], r[0x682], r[0x683], r[0x684], r[0x685], r[0x686], r[0x3E4], r[0x487], r[0x488], r[0x280], r[0x281], r[0x283] };
    }
    if (r[0x680] != 0) {
        color_draws = color_draws + 1;
        if (color_draws == 1) {
            first_color = .{ draws_done, target.gpu, target.image.width, target.image.height, r[0x680], 0 };
        }
    }
    target.dbg_draws = target.dbg_draws + 1;
    target.dbg_vp = .{ viewport.x, viewport.y, viewport.width, viewport.height };
    target.dbg_count = if (indexed) index_count else vertex_count;
    draws_done = draws_done + 1;
}

pub const Frame = extern struct {
    image: ?*anyopaque,
    view: ?*anyopaque,
    format: u32,
    width: u32,
    height: u32,
};

pub var present_count: u64 = 0;

var present_targets: [3]Target = @splat(.{});
var present_index: usize = 0;
var latest: ?*Target = null;
var latest_slot: usize = 0;
var shown: ?*Target = null;
var shown_slot: usize = 0;

fn present_cached(cpu_address: u64, width: u32, height: u32, flip: bool) bool {
    const image_id = vc.cache.try_find_framebuffer_image(cpu_address);
    if (image_id == 0xFFFFFFFF) {
        return false;
    }
    const host: *vc_vk.HostImage = @ptrFromInt(vc.cache.image_host(image_id));
    vc.cache.prepare_image(image_id, false, false);
    const size = vc.cache.image_base_of(image_id).info.size;
    present_index = (present_index + 1) % present_targets.len;
    const present_target = &present_targets[present_index];
    if (!present_target.used or present_target.image.width != width or present_target.image.height != height or present_target.image.format != host.format) {
        vk.wait_all();
        present_target.* = .{ .used = true };
        present_target.image = vk.create_image(width, height, host.format, vulkan.VK_IMAGE_USAGE_SAMPLED_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
    }
    vk.begin();
    vk.transition(&present_target.image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
    var region = std.mem.zeroes(vulkan.VkImageBlit);
    region.srcSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = 0, .baseArrayLayer = 0, .layerCount = 1 };
    region.dstSubresource = region.srcSubresource;
    region.srcOffsets[1] = .{ .x = @intCast(@min(width, size.width)), .y = @intCast(@min(height, size.height)), .z = 1 };
    if (flip) {
        region.dstOffsets[0] = .{ .x = 0, .y = @intCast(height), .z = 0 };
        region.dstOffsets[1] = .{ .x = @intCast(width), .y = 0, .z = 1 };
    } else {
        region.dstOffsets[1] = .{ .x = @intCast(width), .y = @intCast(height), .z = 1 };
    }
    var to_src = std.mem.zeroes(vulkan.VkImageMemoryBarrier);
    to_src.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    to_src.srcAccessMask = vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    to_src.dstAccessMask = vulkan.VK_ACCESS_TRANSFER_READ_BIT;
    to_src.oldLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL;
    to_src.newLayout = vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    to_src.srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    to_src.dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    to_src.image = host.handle;
    to_src.subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = host.levels, .baseArrayLayer = 0, .layerCount = host.layers };
    vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, null, 0, null, 1, &to_src);
    vk.f.cmd_blit_image.?(vk.cmd, host.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, present_target.image.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region, vulkan.VK_FILTER_NEAREST);
    var to_general = to_src;
    to_general.srcAccessMask = 0;
    to_general.dstAccessMask = vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    to_general.oldLayout = vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    to_general.newLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL;
    vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, null, 0, null, 1, &to_general);
    vk.transition(&present_target.image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    const slot = vk.current;
    flush();
    shown = latest;
    shown_slot = latest_slot;
    latest = present_target;
    latest_slot = slot;
    present_count = present_count + 1;
    return true;
}

pub fn present(cpu_address: u64, width: u32, height: u32, flip: bool) bool {
    if (!started) {
        return false;
    }
    if (use_cache) {
        vc.lock();
        defer vc.unlock();
        return present_cached(cpu_address, width, height, flip);
    }
    for (0..TARGET_SLOTS) |i| {
        if (!targets[i].used or targets[i].image.width != width or targets[i].image.height != height) {
            continue;
        }
        const cpu = if (nvdrv.gpu_to_cpu(targets[i].gpu)) |found| found else continue;
        if (cpu != cpu_address) {
            continue;
        }
        present_index = (present_index + 1) % present_targets.len;
        const present_target = &present_targets[present_index];
        if (!present_target.used or present_target.image.width != width or present_target.image.height != height or present_target.image.format != targets[i].image.format) {
            vk.wait_all();
            present_target.* = .{ .used = true };
            present_target.image = vk.create_image(width, height, targets[i].image.format, vulkan.VK_IMAGE_USAGE_SAMPLED_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
        }
        vk.begin();
        vk.transition(&targets[i].image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
        vk.transition(&present_target.image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
        var region = std.mem.zeroes(vulkan.VkImageBlit);
        region.srcSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = 0, .baseArrayLayer = 0, .layerCount = 1 };
        region.dstSubresource = region.srcSubresource;
        region.srcOffsets[1] = .{ .x = @intCast(width), .y = @intCast(height), .z = 1 };
        if (flip) {
            region.dstOffsets[0] = .{ .x = 0, .y = @intCast(height), .z = 0 };
            region.dstOffsets[1] = .{ .x = @intCast(width), .y = 0, .z = 1 };
        } else {
            region.dstOffsets[1] = .{ .x = @intCast(width), .y = @intCast(height), .z = 1 };
        }
        vk.f.cmd_blit_image.?(vk.cmd, targets[i].image.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, present_target.image.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region, vulkan.VK_FILTER_NEAREST);
        vk.transition(&targets[i].image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
        vk.transition(&present_target.image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
        const slot = vk.current;
        flush();
        shown = latest;
        shown_slot = latest_slot;
        latest = present_target;
        latest_slot = slot;
        present_count = present_count + 1;
        return true;
    }
    return false;
}

pub fn front_frame() Frame {
    if (shown) |target| {
        vk.wait(shown_slot);
        return .{ .image = @ptrCast(target.image.handle), .view = @ptrCast(target.image.view), .format = @intCast(target.image.format), .width = target.image.width, .height = target.image.height };
    }
    return .{ .image = null, .view = null, .format = 0, .width = 0, .height = 0 };
}

pub fn read_front(out: []u32, stride: u32) bool {
    const target = if (latest) |found| found else return false;
    const width = target.image.width;
    const height = target.image.height;
    flush();
    const bytes: usize = @as(usize, width) * height * 4;
    const offset = ring_alloc(bytes, 16);
    vk.begin();
    vk.transition(&target.image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
    var region = std.mem.zeroes(vulkan.VkBufferImageCopy);
    region.bufferOffset = offset;
    region.imageSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = 0, .baseArrayLayer = 0, .layerCount = 1 };
    region.imageExtent = .{ .width = width, .height = height, .depth = 1 };
    vk.f.cmd_copy_image_to_buffer.?(vk.cmd, target.image.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, ring.handle, 1, &region);
    vk.transition(&target.image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    finish();
    const swap = target.image.format == vulkan.VK_FORMAT_B8G8R8A8_UNORM or target.image.format == vulkan.VK_FORMAT_B8G8R8A8_SRGB;
    for (0..height) |y| {
        for (0..width) |x| {
            var pixel = std.mem.readInt(u32, (ring.mapped + offset + (y * width + x) * 4)[0..4], .little);
            if (swap) {
                pixel = (pixel & 0xFF00FF00) | ((pixel >> 16) & 0xFF) | ((pixel & 0xFF) << 16);
            }
            out[y * stride + x] = pixel;
        }
    }
    return true;
}

pub fn debug_extra(index: usize) *const Target {
    return &targets[index];
}

pub fn debug_scan(index: usize, info: *[6]u64) bool {
    if (index >= TARGET_SLOTS or !targets[index].used) {
        return false;
    }
    const target = &targets[index];
    const width = target.image.width;
    const height = target.image.height;
    flush();
    const bytes: usize = @as(usize, width) * height * 4;
    if (bytes > 64 * 1024 * 1024) {
        return false;
    }
    const offset = ring_alloc(bytes, 16);
    vk.begin();
    vk.transition(&target.image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
    var region = std.mem.zeroes(vulkan.VkBufferImageCopy);
    region.bufferOffset = offset;
    region.imageSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = 0, .baseArrayLayer = 0, .layerCount = 1 };
    region.imageExtent = .{ .width = width, .height = height, .depth = 1 };
    vk.f.cmd_copy_image_to_buffer.?(vk.cmd, target.image.handle, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, ring.handle, 1, &region);
    vk.transition(&target.image, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    finish();
    var rgb: u64 = 0;
    var alpha: u64 = 0;
    for (0..width * height) |i| {
        const pixel = std.mem.readInt(u32, (ring.mapped + offset + i * 4)[0..4], .little);
        if ((pixel & 0x00FFFFFF) != 0) {
            rgb = rgb + 1;
        }
        if ((pixel >> 24) != 0) {
            alpha = alpha + 1;
        }
    }
    info.* = .{ target.gpu, width, height, target.format, rgb, alpha };
    return true;
}
