const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const types = @import("rdp_types.zig");
const luts = @import("rdp_luts.zig");
const shaders = @import("shaders");
const rdram = @import("rdram.zig");

const RDRAM_SIZE: u32 = rdram.DRAM_SIZE;
const HIDDEN_SIZE: u32 = rdram.DRAM_SIZE / 2;

const Cache = struct {
    buffer: vk.Buffer,
    element_size: usize,
    capacity: u32,
    count: u32,
    cached: i32,
};

const MAX_RASTER_PIPELINES: usize = 512;
const TILE_PIXELS: u32 = 64;
const WORK_BYTES: u64 = 16 * @as(u64, types.MAX_TILE_INSTANCES);
const USE_SPECIALIZATION: u32 = 1 << 30;
const STORAGE: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
const UNIFORM: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
const TEXEL: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER;

pub var factor: u32 = 1;
pub var scaled_rdram: vk.Buffer = undefined;
pub var scaled_hidden: vk.Buffer = undefined;
var reference_rdram: vk.Buffer = undefined;
var resolve_set: vulkan.VkDescriptorSet = null;
var resolve_layout: vulkan.VkPipelineLayout = null;
var pre_pipelines: [6]vulkan.VkPipeline = @splat(null);
var post_pipelines: [6]vulkan.VkPipeline = @splat(null);
var scaled_blend_tmem: vulkan.VkDescriptorSet = null;
var scaled_blend_instances: vulkan.VkDescriptorSet = null;
var scaled_span_pipeline: vulkan.VkPipeline = null;
var scaled_bin_pipeline: vulkan.VkPipeline = null;
var scaled_blend_pipelines: [10]vulkan.VkPipeline = @splat(null);
var scaled_raster_pipelines: [MAX_RASTER_PIPELINES]vulkan.VkPipeline = @splat(null);
var scaled_raster_keys: [MAX_RASTER_PIPELINES]types.StaticRasterizationState = undefined;
var scaled_raster_count: u32 = 0;
var scaled_generic_pipeline: vulkan.VkPipeline = null;

const ResolvePush = extern struct { num_pixels: u32, fb_addr: u32, fb_depth_addr: u32 };

fn tile_instances() u32 {
    return types.MAX_TILE_INSTANCES * @min(factor * factor, 16);
}

const HOST_USAGE: u32 = vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_UNIFORM_TEXEL_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT;
const DEVICE_USAGE: u32 = vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT;

pub var rdram_buffer: vk.Buffer = undefined;
pub var hidden_buffer: vk.Buffer = undefined;
pub var rdram_on_gpu = false;
var dirty_start: [16]u32 = @splat(0);
var dirty_length: [16]u32 = @splat(0);
var dirty_count: usize = 0;
pub var fb_addr: u32 = 0;
pub var fb_depth_addr: u32 = 0;
pub var fb_width: u32 = 0;
pub var fb_deduced_height: u32 = 0;
pub var fb_fmt: u32 = types.FB_I8;
var fb_depth_write_pending = false;
var fb_color_write_pending = false;

var staging: vk.Buffer = undefined;
var tmem: vk.Buffer = undefined;
var tmem_instances: vk.Buffer = undefined;
var span_setups: vk.Buffer = undefined;
var tile_binning: vk.Buffer = undefined;
var tile_binning_coarse: vk.Buffer = undefined;
var blender_lut: vk.Buffer = undefined;
var upload_uniform: vk.Buffer = undefined;
var fb_info_uniform: vk.Buffer = undefined;

const Slot = struct {
    upload_uniform: vk.Buffer,
    fb_info_uniform: vk.Buffer,
    triangle_cache: Cache,
    attribute_cache: Cache,
    derived_cache: Cache,
    scissor_cache: Cache,
    static_cache: Cache,
    depth_blend_cache: Cache,
    tile_info_cache: Cache,
    indices_cache: Cache,
    span_offsets_cache: Cache,
    span_jobs_cache: Cache,
    tmem_set0: vulkan.VkDescriptorSet,
    tmem_set1: vulkan.VkDescriptorSet,
    span_set0: vulkan.VkDescriptorSet,
    span_set1: vulkan.VkDescriptorSet,
    bin_set0: vulkan.VkDescriptorSet,
    raster_set0_tmem: vulkan.VkDescriptorSet,
    raster_set0_instances: vulkan.VkDescriptorSet,
    blend_set0_tmem: vulkan.VkDescriptorSet,
    blend_set0_instances: vulkan.VkDescriptorSet,
    blend_set1: vulkan.VkDescriptorSet,
    blend_set2: vulkan.VkDescriptorSet,
    scaled_blend_tmem: vulkan.VkDescriptorSet,
    scaled_blend_instances: vulkan.VkDescriptorSet,
};

var slots: [vk.SLOTS]Slot = undefined;

var triangle_cache: Cache = undefined;
var attribute_cache: Cache = undefined;
var derived_cache: Cache = undefined;
var scissor_cache: Cache = undefined;
var static_cache: Cache = undefined;
var depth_blend_cache: Cache = undefined;
var tile_info_cache: Cache = undefined;
var indices_cache: Cache = undefined;
var span_offsets_cache: Cache = undefined;
var span_jobs_cache: Cache = undefined;

var tmem_upload_count: u32 = 0;
var tmem_uploads: [types.MAX_TMEM_INSTANCES]types.UploadInfo = undefined;

pub var scissor_state = types.ScissorState{};
pub var static_state = types.StaticRasterizationState{};
pub var depth_blend = types.DepthBlendState{};
pub var tiles: [8]types.TileInfo = @splat(.{});
pub var constants = types.Constants{};

var base_primitive_index: u32 = 0;
var recording = false;

var tmem_set0: vulkan.VkDescriptorSet = null;
var tmem_set1: vulkan.VkDescriptorSet = null;
var span_set0: vulkan.VkDescriptorSet = null;
var span_set1: vulkan.VkDescriptorSet = null;
var bin_set0: vulkan.VkDescriptorSet = null;
var blend_set0_tmem: vulkan.VkDescriptorSet = null;
var raster_set0_tmem: vulkan.VkDescriptorSet = null;
var raster_set0_instances: vulkan.VkDescriptorSet = null;
var raster_work_sets: [types.MAX_STATIC_STATES]vulkan.VkDescriptorSet = @splat(null);
var raster_layout: vulkan.VkPipelineLayout = null;
var raster_keys: [MAX_RASTER_PIPELINES]types.StaticRasterizationState = undefined;
var raster_pipelines: [MAX_RASTER_PIPELINES]vulkan.VkPipeline = @splat(null);
var raster_count: u32 = 0;
var generic_pipeline: vulkan.VkPipeline = null;
var clear_layout: vulkan.VkPipelineLayout = null;
var clear_set: vulkan.VkDescriptorSet = null;
var clear_pipeline: vulkan.VkPipeline = null;
var per_tile_offsets: vk.Buffer = undefined;
var indirect_dispatch: vk.Buffer = undefined;
var tile_work_list: vk.Buffer = undefined;
var shaded_color: vk.Buffer = undefined;
var shaded_depth: vk.Buffer = undefined;
var shaded_alpha: vk.Buffer = undefined;
var shaded_coverage: vk.Buffer = undefined;
var shaded_tiles: u32 = 0;
var blend_set0_instances: vulkan.VkDescriptorSet = null;
var blend_set1: vulkan.VkDescriptorSet = null;
var blend_set2: vulkan.VkDescriptorSet = null;

var tmem_layout: vulkan.VkPipelineLayout = null;
var span_layout: vulkan.VkPipelineLayout = null;
var bin_layout: vulkan.VkPipelineLayout = null;
var blend_layout: vulkan.VkPipelineLayout = null;

var tmem_pipeline: vulkan.VkPipeline = null;
var span_pipeline: vulkan.VkPipeline = null;
var bin_pipeline: vulkan.VkPipeline = null;
var blend_pipelines: [10]vulkan.VkPipeline = @splat(null);

fn create_cache(element_size: usize, capacity: u32) Cache {
    return .{
        .buffer = vk.create_readback_buffer(element_size * capacity, HOST_USAGE),
        .element_size = element_size,
        .capacity = capacity,
        .count = 0,
        .cached = -1,
    };
}

fn cache_reset(cache: *Cache) void {
    cache.count = 0;
    cache.cached = -1;
}

fn cache_slot(cache: *Cache, index: u32) []u8 {
    const offset = @as(usize, index) * cache.element_size;
    return cache.buffer.mapped[offset .. offset + cache.element_size];
}

fn stream_add(cache: *Cache, bytes: []const u8) void {
    @memcpy(cache_slot(cache, cache.count), bytes);
    cache.count = cache.count + 1;
}

fn state_add(cache: *Cache, bytes: []const u8) u32 {
    if (cache.cached >= 0) {
        if (std.mem.eql(u8, cache_slot(cache, @intCast(cache.cached)), bytes)) {
            return @intCast(cache.cached);
        }
    }

    for (0..cache.count) |step| {
        const index: u32 = @intCast(cache.count - 1 - step);

        if (std.mem.eql(u8, cache_slot(cache, index), bytes)) {
            cache.cached = @intCast(index);
            return index;
        }
    }

    const index = cache.count;
    stream_add(cache, bytes);
    cache.cached = @intCast(index);
    return index;
}

fn cache_full(cache: *const Cache) bool {
    return cache.count == cache.capacity;
}

fn set_layout(kinds: []const vulkan.VkDescriptorType) vulkan.VkDescriptorSetLayout {
    return vk.create_set_layout(kinds, vulkan.VK_SHADER_STAGE_COMPUTE_BIT);
}

fn store_slot(index: u32) void {
    slots[index] = .{
        .upload_uniform = upload_uniform,
        .fb_info_uniform = fb_info_uniform,
        .triangle_cache = triangle_cache,
        .attribute_cache = attribute_cache,
        .derived_cache = derived_cache,
        .scissor_cache = scissor_cache,
        .static_cache = static_cache,
        .depth_blend_cache = depth_blend_cache,
        .tile_info_cache = tile_info_cache,
        .indices_cache = indices_cache,
        .span_offsets_cache = span_offsets_cache,
        .span_jobs_cache = span_jobs_cache,
        .tmem_set0 = tmem_set0,
        .tmem_set1 = tmem_set1,
        .span_set0 = span_set0,
        .span_set1 = span_set1,
        .bin_set0 = bin_set0,
        .raster_set0_tmem = raster_set0_tmem,
        .raster_set0_instances = raster_set0_instances,
        .blend_set0_tmem = blend_set0_tmem,
        .blend_set0_instances = blend_set0_instances,
        .blend_set1 = blend_set1,
        .blend_set2 = blend_set2,
        .scaled_blend_tmem = scaled_blend_tmem,
        .scaled_blend_instances = scaled_blend_instances,
    };
}

fn use_slot(index: u32) void {
    upload_uniform = slots[index].upload_uniform;
    fb_info_uniform = slots[index].fb_info_uniform;
    triangle_cache = slots[index].triangle_cache;
    attribute_cache = slots[index].attribute_cache;
    derived_cache = slots[index].derived_cache;
    scissor_cache = slots[index].scissor_cache;
    static_cache = slots[index].static_cache;
    depth_blend_cache = slots[index].depth_blend_cache;
    tile_info_cache = slots[index].tile_info_cache;
    indices_cache = slots[index].indices_cache;
    span_offsets_cache = slots[index].span_offsets_cache;
    span_jobs_cache = slots[index].span_jobs_cache;
    tmem_set0 = slots[index].tmem_set0;
    tmem_set1 = slots[index].tmem_set1;
    span_set0 = slots[index].span_set0;
    span_set1 = slots[index].span_set1;
    bin_set0 = slots[index].bin_set0;
    raster_set0_tmem = slots[index].raster_set0_tmem;
    raster_set0_instances = slots[index].raster_set0_instances;
    blend_set0_tmem = slots[index].blend_set0_tmem;
    blend_set0_instances = slots[index].blend_set0_instances;
    blend_set1 = slots[index].blend_set1;
    blend_set2 = slots[index].blend_set2;
    scaled_blend_tmem = slots[index].scaled_blend_tmem;
    scaled_blend_instances = slots[index].scaled_blend_instances;
}

pub fn start() void {
    const area = factor * factor;
    staging = vk.create_readback_buffer(RDRAM_SIZE, HOST_USAGE | vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    rdram_buffer = vk.create_buffer(RDRAM_SIZE, DEVICE_USAGE, false);
    hidden_buffer = vk.create_buffer(HIDDEN_SIZE, DEVICE_USAGE, false);
    tmem = vk.create_buffer(0x1000, DEVICE_USAGE, false);
    tmem_instances = vk.create_buffer(types.MAX_TMEM_INSTANCES * 0x1000, DEVICE_USAGE, false);
    span_setups = vk.create_buffer(types.MAX_SPAN_SETUPS * 64 * factor, DEVICE_USAGE, false);
    tile_binning = vk.create_buffer(4 * (types.MAX_PRIMITIVES / 32) * (types.MAX_WIDTH / 8) * (types.MAX_HEIGHT / 8) * area, DEVICE_USAGE, false);
    tile_binning_coarse = vk.create_buffer(4 * (types.MAX_WIDTH / 8) * (types.MAX_HEIGHT / 8) * area, DEVICE_USAGE, false);

    blender_lut = vk.create_buffer(luts.blender_lut.len, HOST_USAGE, true);
    @memcpy(blender_lut.mapped[0..luts.blender_lut.len], &luts.blender_lut);
    per_tile_offsets = vk.create_buffer(4 * (types.MAX_PRIMITIVES / 32) * (types.MAX_WIDTH / 8) * (types.MAX_HEIGHT / 8) * area, DEVICE_USAGE, false);
    indirect_dispatch = vk.create_buffer(16 * types.MAX_STATIC_STATES, DEVICE_USAGE | vulkan.VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT, false);
    tile_work_list = vk.create_buffer(@as(u64, 16) * tile_instances() * types.MAX_STATIC_STATES, DEVICE_USAGE, false);
    shaded_color = vk.create_buffer(4 * @as(u64, tile_instances()) * TILE_PIXELS, DEVICE_USAGE, false);
    shaded_depth = vk.create_buffer(4 * @as(u64, tile_instances()) * TILE_PIXELS, DEVICE_USAGE, false);
    shaded_alpha = vk.create_buffer(@as(u64, tile_instances()) * TILE_PIXELS, DEVICE_USAGE, false);
    shaded_coverage = vk.create_buffer(@as(u64, tile_instances()) * TILE_PIXELS, DEVICE_USAGE, false);

    vk.begin();
    vk.fill_zero(hidden_buffer);
    vk.fill_zero(tmem);
    vk.fill_zero(tmem_instances);
    vk.fill_zero(span_setups);
    vk.fill_zero(tile_binning);
    vk.fill_zero(tile_binning_coarse);
    vk.fill_zero(rdram_buffer);
    if (factor > 1) {
        reference_rdram = vk.create_buffer(RDRAM_SIZE, DEVICE_USAGE, false);
        scaled_rdram = vk.create_buffer(RDRAM_SIZE * area, DEVICE_USAGE, false);
        scaled_hidden = vk.create_buffer(HIDDEN_SIZE * area, DEVICE_USAGE, false);
        vk.fill_zero(reference_rdram);
        vk.fill_zero(scaled_rdram);
        vk.f.cmd_fill_buffer.?(vk.cmd, scaled_hidden.handle, 0, vulkan.VK_WHOLE_SIZE, 0x03030303);
    }
    vk.submit();

    const tmem0_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE });
    const tmem1_layout = set_layout(&.{UNIFORM});
    const span0_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE, STORAGE });
    const span1_layout = set_layout(&.{TEXEL});
    const bin0_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE });
    const raster0_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE });
    const raster1_layout = set_layout(&.{STORAGE});
    const clear0_layout = set_layout(&.{STORAGE});
    const blend0_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE });
    const blend1_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, STORAGE, TEXEL, STORAGE, STORAGE });
    const blend2_layout = set_layout(&.{UNIFORM});

    const blender_view = vk.create_buffer_view(blender_lut, vulkan.VK_FORMAT_R8_UINT);

    for (0..vk.SLOTS) |index| {
        upload_uniform = vk.create_buffer(types.MAX_TMEM_INSTANCES * @sizeOf(types.UploadInfo), HOST_USAGE, true);
        fb_info_uniform = vk.create_buffer(@sizeOf(types.GlobalFBInfo), HOST_USAGE, true);

        triangle_cache = create_cache(@sizeOf(types.TriangleSetup), types.MAX_PRIMITIVES);
        attribute_cache = create_cache(@sizeOf(types.AttributeSetup), types.MAX_PRIMITIVES);
        derived_cache = create_cache(@sizeOf(types.DerivedSetup), types.MAX_PRIMITIVES);
        scissor_cache = create_cache(@sizeOf(types.ScissorState), types.MAX_PRIMITIVES);
        static_cache = create_cache(@sizeOf(types.StaticRasterizationState), types.MAX_STATIC_STATES);
        depth_blend_cache = create_cache(@sizeOf(types.DepthBlendState), types.MAX_DEPTH_BLEND_STATES);
        tile_info_cache = create_cache(@sizeOf(types.TileInfo), types.MAX_TILE_INFO_STATES);
        indices_cache = create_cache(@sizeOf(types.InstanceIndices), types.MAX_PRIMITIVES);
        span_offsets_cache = create_cache(@sizeOf(types.SpanInfoOffsets), types.MAX_PRIMITIVES);
        span_jobs_cache = create_cache(@sizeOf(types.SpanInterpolationJob), types.MAX_SPAN_SETUPS);

        tmem_set0 = vk.allocate_set(tmem0_layout);
        tmem_set1 = vk.allocate_set(tmem1_layout);
        span_set0 = vk.allocate_set(span0_layout);
        span_set1 = vk.allocate_set(span1_layout);
        bin_set0 = vk.allocate_set(bin0_layout);
        blend_set0_tmem = vk.allocate_set(blend0_layout);
        blend_set0_instances = vk.allocate_set(blend0_layout);
        blend_set1 = vk.allocate_set(blend1_layout);
        blend_set2 = vk.allocate_set(blend2_layout);

        vk.write_buffer(tmem_set0, 0, STORAGE, rdram_buffer);
        vk.write_buffer(tmem_set0, 1, STORAGE, tmem);
        vk.write_buffer(tmem_set0, 2, STORAGE, tmem_instances);
        vk.write_buffer(tmem_set1, 0, UNIFORM, upload_uniform);

        vk.write_buffer(span_set0, 0, STORAGE, triangle_cache.buffer);
        vk.write_buffer(span_set0, 1, STORAGE, attribute_cache.buffer);
        vk.write_buffer(span_set0, 2, STORAGE, scissor_cache.buffer);
        vk.write_buffer(span_set0, 3, STORAGE, span_setups);
        vk.write_texel(span_set1, 0, vk.create_buffer_view(span_jobs_cache.buffer, vulkan.VK_FORMAT_R16G16B16A16_UINT));

        vk.write_buffer(bin_set0, 0, STORAGE, triangle_cache.buffer);
        vk.write_buffer(bin_set0, 1, STORAGE, scissor_cache.buffer);
        vk.write_buffer(bin_set0, 2, STORAGE, indices_cache.buffer);
        vk.write_buffer(bin_set0, 3, STORAGE, tile_binning);
        vk.write_buffer(bin_set0, 4, STORAGE, tile_binning_coarse);
        vk.write_buffer(bin_set0, 5, STORAGE, per_tile_offsets);
        vk.write_buffer(bin_set0, 6, STORAGE, indirect_dispatch);
        vk.write_buffer(bin_set0, 7, STORAGE, tile_work_list);

        raster_set0_tmem = vk.allocate_set(raster0_layout);
        raster_set0_instances = vk.allocate_set(raster0_layout);

        for ([_]vulkan.VkDescriptorSet{ raster_set0_tmem, raster_set0_instances }, [_]vk.Buffer{ tmem, tmem_instances }) |set, source| {
            vk.write_buffer(set, 0, STORAGE, triangle_cache.buffer);
            vk.write_buffer(set, 1, STORAGE, attribute_cache.buffer);
            vk.write_buffer(set, 2, STORAGE, derived_cache.buffer);
            vk.write_buffer(set, 3, STORAGE, static_cache.buffer);
            vk.write_buffer(set, 4, STORAGE, indices_cache.buffer);
            vk.write_buffer(set, 5, STORAGE, span_offsets_cache.buffer);
            vk.write_buffer(set, 6, STORAGE, span_setups);
            vk.write_buffer(set, 7, STORAGE, source);
            vk.write_buffer(set, 8, STORAGE, tile_info_cache.buffer);
            vk.write_buffer(set, 9, STORAGE, shaded_color);
            vk.write_buffer(set, 10, STORAGE, shaded_depth);
            vk.write_buffer(set, 11, STORAGE, shaded_alpha);
            vk.write_buffer(set, 12, STORAGE, shaded_coverage);
        }

        vk.write_buffer(blend_set0_tmem, 0, STORAGE, rdram_buffer);
        vk.write_buffer(blend_set0_tmem, 1, STORAGE, hidden_buffer);
        vk.write_buffer(blend_set0_tmem, 2, STORAGE, tmem);
        vk.write_buffer(blend_set0_instances, 0, STORAGE, rdram_buffer);
        vk.write_buffer(blend_set0_instances, 1, STORAGE, hidden_buffer);
        vk.write_buffer(blend_set0_instances, 2, STORAGE, tmem_instances);

        for ([_]vulkan.VkDescriptorSet{ blend_set0_tmem, blend_set0_instances }) |set| {
            vk.write_buffer(set, 3, STORAGE, shaded_color);
            vk.write_buffer(set, 4, STORAGE, shaded_depth);
            vk.write_buffer(set, 5, STORAGE, shaded_alpha);
            vk.write_buffer(set, 6, STORAGE, shaded_coverage);
            vk.write_buffer(set, 7, STORAGE, per_tile_offsets);
        }

        vk.write_buffer(blend_set1, 0, STORAGE, triangle_cache.buffer);
        vk.write_buffer(blend_set1, 1, STORAGE, attribute_cache.buffer);
        vk.write_buffer(blend_set1, 2, STORAGE, derived_cache.buffer);
        vk.write_buffer(blend_set1, 3, STORAGE, scissor_cache.buffer);
        vk.write_buffer(blend_set1, 4, STORAGE, static_cache.buffer);
        vk.write_buffer(blend_set1, 5, STORAGE, depth_blend_cache.buffer);
        vk.write_buffer(blend_set1, 6, STORAGE, indices_cache.buffer);
        vk.write_buffer(blend_set1, 7, STORAGE, tile_info_cache.buffer);
        vk.write_buffer(blend_set1, 8, STORAGE, span_setups);
        vk.write_buffer(blend_set1, 9, STORAGE, span_offsets_cache.buffer);
        vk.write_texel(blend_set1, 10, blender_view);
        vk.write_buffer(blend_set1, 11, STORAGE, tile_binning);
        vk.write_buffer(blend_set1, 12, STORAGE, tile_binning_coarse);
        vk.write_buffer(blend_set2, 0, UNIFORM, fb_info_uniform);
        if (factor > 1) {
            scaled_blend_tmem = vk.allocate_set(blend0_layout);
            scaled_blend_instances = vk.allocate_set(blend0_layout);
            for ([_]vulkan.VkDescriptorSet{ scaled_blend_tmem, scaled_blend_instances }, [_]vk.Buffer{ tmem, tmem_instances }) |set, source| {
                vk.write_buffer(set, 0, STORAGE, scaled_rdram);
                vk.write_buffer(set, 1, STORAGE, scaled_hidden);
                vk.write_buffer(set, 2, STORAGE, source);
                vk.write_buffer(set, 3, STORAGE, shaded_color);
                vk.write_buffer(set, 4, STORAGE, shaded_depth);
                vk.write_buffer(set, 5, STORAGE, shaded_alpha);
                vk.write_buffer(set, 6, STORAGE, shaded_coverage);
                vk.write_buffer(set, 7, STORAGE, per_tile_offsets);
            }
        }
        store_slot(@intCast(index));
    }

    use_slot(vk.slot);

    for (0..types.MAX_STATIC_STATES) |index| {
        raster_work_sets[index] = vk.allocate_set(raster1_layout);
        vk.write_buffer_range(raster_work_sets[index], 0, tile_work_list, @as(u64, 16) * tile_instances() * index, @as(u64, 16) * tile_instances());
    }

    clear_set = vk.allocate_set(clear0_layout);
    vk.write_buffer(clear_set, 0, STORAGE, indirect_dispatch);

    const compute = vulkan.VK_SHADER_STAGE_COMPUTE_BIT;
    raster_layout = vk.create_pipeline_layout(&.{ raster0_layout, raster1_layout, blend2_layout }, 0, compute);
    clear_layout = vk.create_pipeline_layout(&.{clear0_layout}, 0, compute);
    tmem_layout = vk.create_pipeline_layout(&.{ tmem0_layout, tmem1_layout }, 4, compute);
    span_layout = vk.create_pipeline_layout(&.{ span0_layout, span1_layout }, 0, compute);
    bin_layout = vk.create_pipeline_layout(&.{bin0_layout}, @sizeOf(types.BinningPush), compute);
    blend_layout = vk.create_pipeline_layout(&.{ blend0_layout, blend1_layout, blend2_layout }, @sizeOf(types.GlobalState), compute);

    tmem_pipeline = vk.create_compute(&shaders.tmem_update_comp, tmem_layout, &.{.{ .id = 0, .value = types.WORKGROUP_SIZE }});
    span_pipeline = vk.create_compute(&shaders.span_setup_comp, span_layout, &.{ .{ .id = 0, .value = types.WORKGROUP_SIZE }, .{ .id = 1, .value = 1 } });
    bin_pipeline = vk.create_compute(&shaders.tile_binning_combined_comp, bin_layout, &.{
        .{ .id = 0, .value = 32 },
        .{ .id = 1, .value = 8 },
        .{ .id = 2, .value = 8 },
        .{ .id = 3, .value = types.MAX_PRIMITIVES },
        .{ .id = 4, .value = types.MAX_WIDTH },
        .{ .id = 5, .value = tile_instances() },
        .{ .id = 6, .value = 1 },
    });
    if (factor > 1) {
        scaled_span_pipeline = vk.create_compute(&shaders.span_setup_comp, span_layout, &.{ .{ .id = 0, .value = types.WORKGROUP_SIZE * factor }, .{ .id = 1, .value = factor } });
        scaled_bin_pipeline = vk.create_compute(&shaders.tile_binning_combined_comp, bin_layout, &.{
            .{ .id = 0, .value = 32 },
            .{ .id = 1, .value = 8 },
            .{ .id = 2, .value = 8 },
            .{ .id = 3, .value = types.MAX_PRIMITIVES },
            .{ .id = 4, .value = types.MAX_WIDTH * factor },
            .{ .id = 5, .value = tile_instances() },
            .{ .id = 6, .value = factor },
        });
        scaled_generic_pipeline = vk.create_compute(&shaders.rasterizer_comp, raster_layout, &.{ .{ .id = 0, .value = 8 }, .{ .id = 1, .value = 8 }, .{ .id = 8, .value = factor } });

        const resolve_set_layout = set_layout(&.{ STORAGE, STORAGE, STORAGE, STORAGE, STORAGE });
        resolve_set = vk.allocate_set(resolve_set_layout);
        for ([_]vk.Buffer{ rdram_buffer, hidden_buffer, reference_rdram, scaled_rdram, scaled_hidden }, 0..) |buffer, binding| {
            vk.write_buffer(resolve_set, @intCast(binding), STORAGE, buffer);
        }
        resolve_layout = vk.create_pipeline_layout(&.{resolve_set_layout}, @sizeOf(ResolvePush), compute);
    }
    clear_pipeline = vk.create_compute(&shaders.clear_indirect_buffer_comp, clear_layout, &.{.{ .id = 0, .value = types.WORKGROUP_SIZE }});
    generic_pipeline = vk.create_compute(&shaders.rasterizer_comp, raster_layout, &.{ .{ .id = 0, .value = 8 }, .{ .id = 1, .value = 8 } });

    vk.begin();
    clear_indirect();
    vk.compute_barrier();
    vk.submit();
}

fn clear_indirect() void {
    bind(clear_pipeline, clear_layout, &.{clear_set});
    vk.f.cmd_dispatch.?(vk.cmd, types.MAX_STATIC_STATES / types.WORKGROUP_SIZE, 1, 1);
}

fn raster_pipeline(state: types.StaticRasterizationState, scaled: bool) vulkan.VkPipeline {
    const keys = if (scaled) &scaled_raster_keys else &raster_keys;
    const pipelines = if (scaled) &scaled_raster_pipelines else &raster_pipelines;
    const count = if (scaled) &scaled_raster_count else &raster_count;

    for (0..count.*) |index| {
        if (std.mem.eql(u8, std.mem.asBytes(&keys[index]), std.mem.asBytes(&state))) {
            return pipelines[index];
        }
    }

    if (count.* == MAX_RASTER_PIPELINES) {
        return if (scaled) scaled_generic_pipeline else generic_pipeline;
    }

    var words: [8]u32 = undefined;
    @memcpy(std.mem.asBytes(&words), std.mem.asBytes(&state));
    const index = count.*;

    keys[index] = state;
    pipelines[index] = vk.create_compute(&shaders.rasterizer_comp, raster_layout, &.{
        .{ .id = 0, .value = 8 },
        .{ .id = 1, .value = 8 },
        .{ .id = 2, .value = words[4] | USE_SPECIALIZATION },
        .{ .id = 3, .value = words[0] },
        .{ .id = 4, .value = words[1] },
        .{ .id = 5, .value = words[2] },
        .{ .id = 6, .value = words[3] },
        .{ .id = 7, .value = words[5] | (words[6] << 8) | (words[7] << 16) },
        .{ .id = 8, .value = if (scaled) factor else 1 },
    });
    count.* = index + 1;
    return pipelines[index];
}

fn submit_rasterization(use_instances: bool, scaled: bool) void {
    var info = framebuffer_info();
    info.base_primitive_index = base_primitive_index;
    @memcpy(fb_info_uniform.mapped[0..@sizeOf(types.GlobalFBInfo)], std.mem.asBytes(&info));

    var set0 = raster_set0_tmem;
    if (use_instances) {
        set0 = raster_set0_instances;
    }

    for (0..static_cache.count) |index| {
        var state: types.StaticRasterizationState = undefined;
        @memcpy(std.mem.asBytes(&state), cache_slot(&static_cache, @intCast(index)));

        bind(raster_pipeline(state, scaled), raster_layout, &.{ set0, raster_work_sets[index], blend_set2 });
        vk.f.cmd_dispatch_indirect.?(vk.cmd, indirect_dispatch.handle, 16 * index);
    }
}

fn framebuffer_info() types.GlobalFBInfo {
    var info = types.GlobalFBInfo{};

    switch (fb_fmt) {
        types.FB_I4 => {},
        types.FB_I8 => {
            info.fb_size = 1;
            info.dx_mask = ~@as(u32, 7);
            info.dx_shift = 3;
        },
        types.FB_RGBA5551, types.FB_IA88 => {
            info.fb_size = 2;
            info.dx_mask = ~@as(u32, 3);
            info.dx_shift = 2;
        },
        else => {
            info.fb_size = 4;
            info.dx_mask = ~@as(u32, 1);
            info.dx_shift = 1;
        },
    }

    return info;
}

fn interpolate_x(setup: *const types.TriangleSetup, y: i64) [2]i64 {
    const scale: i64 = factor;
    const yh_base: i64 = (@as(i64, setup.yh) & ~@as(i64, 3)) * scale;
    const xh = scale * setup.xh + (y - yh_base) * setup.dxhdy;
    const xm = scale * setup.xm + (y - yh_base) * setup.dxmdy;
    var xl = scale * setup.xl + (y - scale * setup.ym) * setup.dxldy;

    if (y < scale * setup.ym) {
        xl = xm;
    }

    var left = xl >> 15;
    var right = xh >> 15;

    if ((setup.flags & types.TRIANGLE_FLIP) != 0) {
        left = xh >> 15;
        right = xl >> 15;
    }

    const low: i64 = std.math.minInt(i32);
    const high: i64 = std.math.maxInt(i32);
    return .{ @max(@min(left, high), low), @max(@min(right, high), low) };
}

fn max_tiles(setup: *const types.TriangleSetup) u32 {
    if (setup.yl <= setup.yh) {
        return 0;
    }

    const scale: i64 = factor;
    var start_y: i64 = @max(@as(i64, scissor_state.ylo), @as(i64, setup.yh) & ~@as(i64, 3));
    var end_y: i64 = @min(@as(i64, scissor_state.yhi) - 1, (@as(i64, setup.yl) - 1) | 3);

    if (end_y < start_y) {
        return 0;
    }

    start_y = start_y * scale;
    end_y = end_y * scale;
    const upper = interpolate_x(setup, start_y);
    const lower_x = interpolate_x(setup, end_y);
    var middle = upper;
    var before = upper;
    const ym: i64 = scale * setup.ym;

    if (ym > start_y and ym < end_y) {
        middle = interpolate_x(setup, ym);
        before = interpolate_x(setup, ym - 1);
    }

    var start_x = @min(@min(upper[0], lower_x[0]), @min(middle[0], before[0]));
    var end_x = @max(@max(upper[1], lower_x[1]), @max(middle[1], before[1]));

    if (@max(@abs(start_x), @abs(end_x)) > 2047 * scale) {
        start_x = 0;
        end_x = std.math.maxInt(i32);
    }

    start_x = @max(start_x, scale * (@as(i64, scissor_state.xlo) >> 2));
    end_x = @min(end_x, scale * ((@as(i64, scissor_state.xhi) + 3) >> 2) - 1);

    if (end_x < start_x) {
        return 0;
    }

    const columns = @divTrunc(end_x, 8) - @divTrunc(start_x, 8) + 1;
    const rows = @divTrunc(end_y, 32) - @divTrunc(start_y, 32) + 1;
    return @intCast(columns * rows);
}

fn blend_pipeline(fmt: u32, alias: u32, scaled: bool) vulkan.VkPipeline {
    const index = fmt * 2 + alias;
    const pipelines = if (scaled) &scaled_blend_pipelines else &blend_pipelines;

    if (pipelines[index] == null) {
        pipelines[index] = vk.create_compute(&shaders.depth_blend_comp, blend_layout, &.{
            .{ .id = 0, .value = RDRAM_SIZE },
            .{ .id = 1, .value = fmt },
            .{ .id = 2, .value = alias },
            .{ .id = 3, .value = 8 },
            .{ .id = 4, .value = 8 },
            .{ .id = 5, .value = types.MAX_PRIMITIVES },
            .{ .id = 6, .value = types.MAX_WIDTH * @as(u32, if (scaled) factor else 1) },
            .{ .id = 7, .value = if (scaled) (factor - 1) << 1 else 0 },
        });
    }

    return pipelines[index];
}

fn dram_bytes() []const u8 {
    return std.mem.sliceAsBytes(rdram.dram[0..]);
}

pub fn record_upload() void {
    if (rdram_on_gpu) {
        return;
    }

    @memcpy(staging.mapped[0..RDRAM_SIZE], dram_bytes());

    vk.copy_buffer(staging, rdram_buffer, RDRAM_SIZE);
    vk.compute_barrier();
    rdram_on_gpu = true;
}

fn mark_dirty(address: u32, length: u32) void {
    const first = (address & (RDRAM_SIZE - 1)) & ~@as(u32, 3);
    var size = (length + 3) & ~@as(u32, 3);

    if (first + size > RDRAM_SIZE) {
        size = RDRAM_SIZE - first;
    }

    if (size == 0) {
        return;
    }

    for (0..dirty_count) |index| {
        if (dirty_start[index] == first and dirty_length[index] >= size) {
            return;
        }

        if (dirty_start[index] == first) {
            dirty_length[index] = size;
            return;
        }
    }

    if (dirty_count == dirty_start.len) {
        const last = dirty_count - 1;
        const end = @max(dirty_start[last] + dirty_length[last], first + size);
        dirty_start[last] = @min(dirty_start[last], first);
        dirty_length[last] = end - dirty_start[last];
        return;
    }

    dirty_start[dirty_count] = first;
    dirty_length[dirty_count] = size;
    dirty_count = dirty_count + 1;
}

fn framebuffer_bytes() u32 {
    var bytes_per_pixel: u32 = 4;

    switch (fb_fmt) {
        types.FB_I4, types.FB_I8 => bytes_per_pixel = 1,
        types.FB_RGBA5551, types.FB_IA88 => bytes_per_pixel = 2,
        else => {},
    }

    return fb_width * fb_deduced_height * bytes_per_pixel;
}

pub fn finish_list() void {
    flush_queues();
    vk.wait_all();

    if (!rdram_on_gpu) {
        return;
    }

    if (dirty_count > 0) {
        vk.begin();

        for (0..dirty_count) |index| {
            vk.copy_region(rdram_buffer, staging, dirty_start[index], dirty_length[index]);
        }

        var host_barrier = std.mem.zeroes(vulkan.VkMemoryBarrier);
        host_barrier.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        host_barrier.srcAccessMask = vulkan.VK_ACCESS_TRANSFER_WRITE_BIT;
        host_barrier.dstAccessMask = vulkan.VK_ACCESS_HOST_READ_BIT;
        vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT, vulkan.VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &host_barrier, 0, null, 0, null);
        vk.submit();

        const target = std.mem.sliceAsBytes(rdram.dram[0..]);

        for (0..dirty_count) |index| {
            const first: usize = dirty_start[index];
            const end = first + dirty_length[index];
            @memcpy(target[first..end], staging.mapped[first..end]);
        }

        dirty_count = 0;
    }

    rdram_on_gpu = false;
}

fn begin_recording() void {
    if (recording) {
        return;
    }

    vk.begin();
    record_upload();
    recording = true;
}

fn reset_context() void {
    cache_reset(&triangle_cache);
    cache_reset(&attribute_cache);
    cache_reset(&derived_cache);
    cache_reset(&scissor_cache);
    cache_reset(&static_cache);
    cache_reset(&depth_blend_cache);
    cache_reset(&tile_info_cache);
    cache_reset(&indices_cache);
    cache_reset(&span_offsets_cache);
    cache_reset(&span_jobs_cache);
    fb_deduced_height = 0;
    fb_color_write_pending = false;
    fb_depth_write_pending = false;
    tmem_upload_count = 0;
    shaded_tiles = 0;
}

pub fn flush_queues() void {
    if (tmem_upload_count == 0 and span_jobs_cache.count == 0) {
        base_primitive_index = base_primitive_index + triangle_cache.count;
        reset_context();
        return;
    }

    begin_recording();

    const need_render_pass = fb_width != 0 and fb_deduced_height != 0 and span_jobs_cache.count != 0;
    const need_tmem_upload = tmem_upload_count != 0;

    const scaled_pass = factor > 1 and need_render_pass and fb_width >= 256 and (fb_fmt == types.FB_RGBA5551 or fb_fmt == types.FB_RGBA8888);

    if (need_render_pass) {
        submit_span_setup(false);
        submit_tile_binning(false);
        if (factor > 1) {
            submit_resolve(&pre_pipelines, &shaders.update_upscaled_domain_pre_comp);
        }
    }

    if (need_tmem_upload) {
        update_tmem_instances();
    }

    vk.compute_barrier();

    if (need_render_pass) {
        submit_rasterization(need_tmem_upload, false);
        vk.compute_barrier();
        submit_depth_blend(need_tmem_upload, false);
        clear_indirect();
    }

    if (scaled_pass) {
        vk.compute_barrier();
        submit_resolve(&post_pipelines, &shaders.update_upscaled_domain_post_comp);
        submit_span_setup(true);
        submit_tile_binning(true);
        vk.compute_barrier();
        submit_rasterization(need_tmem_upload, true);
        vk.compute_barrier();
        submit_depth_blend(need_tmem_upload, true);
        clear_indirect();
    }

    if (need_render_pass) {
        mark_dirty(fb_addr, framebuffer_bytes());

        if (fb_depth_write_pending) {
            mark_dirty(fb_depth_addr, fb_width * fb_deduced_height * 2);
        }
    }

    base_primitive_index = base_primitive_index + triangle_cache.count;
    vk.compute_barrier();
    vk.submit_async();
    recording = false;
    use_slot(vk.slot);
    reset_context();
}

fn bind(pipeline: vulkan.VkPipeline, layout: vulkan.VkPipelineLayout, sets: []const vulkan.VkDescriptorSet) void {
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
    vk.f.cmd_bind_descriptor_sets.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, layout, 0, @intCast(sets.len), sets.ptr, 0, null);
}

fn push(layout: vulkan.VkPipelineLayout, bytes: []const u8) void {
    vk.f.cmd_push_constants.?(vk.cmd, layout, vulkan.VK_SHADER_STAGE_COMPUTE_BIT, 0, @intCast(bytes.len), bytes.ptr);
}

fn update_tmem_instances() void {
    const bytes = std.mem.sliceAsBytes(tmem_uploads[0..tmem_upload_count]);
    @memcpy(upload_uniform.mapped[0..bytes.len], bytes);

    bind(tmem_pipeline, tmem_layout, &.{ tmem_set0, tmem_set1 });
    const count: i32 = @intCast(tmem_upload_count);
    push(tmem_layout, std.mem.asBytes(&count));
    vk.f.cmd_dispatch.?(vk.cmd, 2048 / types.WORKGROUP_SIZE, 1, 1);
}

fn pixel_log2() u32 {
    return switch (fb_fmt) {
        types.FB_RGBA8888 => 2,
        types.FB_RGBA5551, types.FB_IA88 => 1,
        else => 0,
    };
}

fn resolve(pipelines: *[6]vulkan.VkPipeline, code: []const u8, size_log2: u32, color: u32, depth: u32, pixels: u32) void {
    const alias: u32 = @intFromBool(color == depth);
    const index = size_log2 * 2 + alias;
    if (pipelines[index] == null) {
        pipelines[index] = vk.create_compute(code, resolve_layout, &.{
            .{ .id = 0, .value = RDRAM_SIZE },
            .{ .id = 1, .value = size_log2 },
            .{ .id = 2, .value = alias },
            .{ .id = 3, .value = types.WORKGROUP_SIZE },
            .{ .id = 4, .value = factor * factor },
        });
    }

    const step = @as(u32, 4) >> @intCast(size_log2);
    const data = ResolvePush{
        .num_pixels = (pixels + step - 1) & ~(step - 1),
        .fb_addr = (color & ~@as(u32, 3)) >> @intCast(size_log2),
        .fb_depth_addr = (depth & ~@as(u32, 3)) >> 1,
    };
    bind(pipelines[index], resolve_layout, &.{resolve_set});
    push(resolve_layout, std.mem.asBytes(&data));
    vk.f.cmd_dispatch.?(vk.cmd, (data.num_pixels + types.WORKGROUP_SIZE - 1) / types.WORKGROUP_SIZE, 1, 1);
    vk.compute_barrier();
}

fn submit_resolve(pipelines: *[6]vulkan.VkPipeline, code: []const u8) void {
    resolve(pipelines, code, pixel_log2(), fb_addr, fb_depth_addr, fb_width * fb_deduced_height);
}

pub fn resolve_scanout(address: u32, pixels: u32, size_log2: u32) void {
    resolve(&pre_pipelines, &shaders.update_upscaled_domain_pre_comp, size_log2, address, address, pixels);
}

fn submit_span_setup(scaled: bool) void {
    bind(if (scaled) scaled_span_pipeline else span_pipeline, span_layout, &.{ span_set0, span_set1 });
    vk.f.cmd_dispatch.?(vk.cmd, span_jobs_cache.count, 1, 1);
}

fn submit_tile_binning(scaled: bool) void {
    var data = types.BinningPush{};
    const scale = if (scaled) factor else 1;
    data.width = fb_width * scale;
    data.height = fb_deduced_height * scale;
    data.num_primitives = triangle_cache.count;

    bind(if (scaled) scaled_bin_pipeline else bin_pipeline, bin_layout, &.{bin_set0});
    push(bin_layout, std.mem.asBytes(&data));

    const num_primitives_32 = (data.num_primitives + 31) / 32;
    const tiles_x = (data.width + 7) / 8;
    const tiles_y = (data.height + 7) / 8;
    vk.f.cmd_dispatch.?(vk.cmd, num_primitives_32, (tiles_x + 7) / 8, (tiles_y + 3) / 4);
}

fn submit_depth_blend(use_instances: bool, scaled: bool) void {
    var info = types.GlobalFBInfo{};
    var state = types.GlobalState{};
    const scale = if (scaled) factor else 1;
    state.fb_width = fb_width * scale;
    state.fb_height = fb_deduced_height * scale;

    switch (fb_fmt) {
        types.FB_I4 => {
            state.addr_index = fb_addr;
        },
        types.FB_I8 => {
            state.addr_index = fb_addr;
            info.fb_size = 1;
            info.dx_mask = ~@as(u32, 7);
            info.dx_shift = 3;
        },
        types.FB_RGBA5551, types.FB_IA88 => {
            state.addr_index = fb_addr >> 1;
            info.fb_size = 2;
            info.dx_mask = ~@as(u32, 3);
            info.dx_shift = 2;
        },
        else => {
            state.addr_index = fb_addr >> 2;
            info.fb_size = 4;
            info.dx_mask = ~@as(u32, 1);
            info.dx_shift = 1;
        },
    }

    info.base_primitive_index = base_primitive_index;
    state.depth_addr_index = fb_depth_addr >> 1;

    const num_primitives_32 = (triangle_cache.count + 31) / 32;
    state.group_mask = (@as(u32, 1) << @intCast(num_primitives_32)) - 1;

    @memcpy(fb_info_uniform.mapped[0..@sizeOf(types.GlobalFBInfo)], std.mem.asBytes(&info));

    var alias: u32 = 0;
    if (fb_addr == fb_depth_addr) {
        alias = 1;
    }

    var set0 = blend_set0_tmem;
    if (use_instances) {
        set0 = blend_set0_instances;
    }
    if (scaled) {
        set0 = if (use_instances) scaled_blend_instances else scaled_blend_tmem;
    }

    bind(blend_pipeline(fb_fmt, alias, scaled), blend_layout, &.{ set0, blend_set1, blend_set2 });
    push(blend_layout, std.mem.asBytes(&state));
    vk.f.cmd_dispatch.?(vk.cmd, (state.fb_width + 7) / 8, (state.fb_height + 7) / 8, 1);
}

pub fn set_color_framebuffer(addr: u32, width: u32, fmt: u32) void {
    if (fb_addr != addr or fb_width != width or fb_fmt != fmt) {
        flush_queues();
    }

    fb_addr = addr;
    fb_width = width;
    fb_fmt = fmt;
}

pub fn set_depth_framebuffer(addr: u32) void {
    if (fb_depth_addr != addr) {
        flush_queues();
    }

    fb_depth_addr = addr;
}

fn normalize_dzpix(dz: i32) i32 {
    if (dz >= 0x8000) {
        return 0x8000;
    } else if (dz == 0) {
        return 1;
    }

    const bit: u5 = @intCast(31 - @clz(@as(u32, @intCast(dz))));
    return @as(i32, 1) << (bit + 1);
}

fn dz_compress(dz: i32) u8 {
    var value: u8 = 0;

    if ((dz & 0xff00) != 0) {
        value = value | 8;
    }
    if ((dz & 0xf0f0) != 0) {
        value = value | 4;
    }
    if ((dz & 0xcccc) != 0) {
        value = value | 2;
    }
    if ((dz & 0xaaaa) != 0) {
        value = value | 1;
    }

    return value;
}

fn encode_rgb(target: *[4]u8, color: u32) void {
    target[0] = @truncate(color >> 24);
    target[1] = @truncate(color >> 16);
    target[2] = @truncate(color >> 8);
}

fn encode_alpha(target: *[4]u8, color: u32) void {
    target[3] = @truncate(color);
}

fn build_combiner_constants(setup: *types.DerivedSetup, cycle: usize) void {
    const comb = static_state.combiner[cycle];
    const output = &setup.constants[cycle];
    const env = constants.env_color;
    const prim = constants.primitive_color;

    switch (comb.rgb_muladd) {
        5 => encode_rgb(&output.muladd, env),
        3 => encode_rgb(&output.muladd, prim),
        else => {},
    }

    switch (comb.rgb_mulsub) {
        5 => encode_rgb(&output.mulsub, env),
        3 => encode_rgb(&output.mulsub, prim),
        7 => encode_rgb(&output.mulsub, @as(u32, constants.convert[4]) << 8),
        6 => {
            output.mulsub[0] = constants.key_center[0];
            output.mulsub[1] = constants.key_center[1];
            output.mulsub[2] = constants.key_center[2];
        },
        else => {},
    }

    switch (comb.rgb_mul) {
        3 => encode_rgb(&output.mul, prim),
        5 => encode_rgb(&output.mul, env),
        10 => encode_rgb(&output.mul, 0x01010101 * (prim & 0xff)),
        12 => encode_rgb(&output.mul, 0x01010101 * (env & 0xff)),
        14 => encode_rgb(&output.mul, 0x01010101 * @as(u32, constants.prim_lod_frac)),
        15 => encode_rgb(&output.mul, @as(u32, constants.convert[5]) << 8),
        6 => {
            output.mul[0] = constants.key_scale[0];
            output.mul[1] = constants.key_scale[1];
            output.mul[2] = constants.key_scale[2];
        },
        else => {},
    }

    switch (comb.rgb_add) {
        3 => encode_rgb(&output.add, prim),
        5 => encode_rgb(&output.add, env),
        else => {},
    }

    switch (comb.alpha_muladd) {
        3 => encode_alpha(&output.muladd, prim),
        5 => encode_alpha(&output.muladd, env),
        else => {},
    }

    switch (comb.alpha_mulsub) {
        3 => encode_alpha(&output.mulsub, prim),
        5 => encode_alpha(&output.mulsub, env),
        else => {},
    }

    switch (comb.alpha_mul) {
        3 => encode_alpha(&output.mul, prim),
        5 => encode_alpha(&output.mul, env),
        6 => encode_alpha(&output.mul, constants.prim_lod_frac),
        else => {},
    }

    switch (comb.alpha_add) {
        3 => encode_alpha(&output.add, prim),
        5 => encode_alpha(&output.add, env),
        else => {},
    }
}

fn build_derived_attributes(attr: *const types.AttributeSetup) types.DerivedSetup {
    var setup = types.DerivedSetup{};

    if (constants.use_prim_depth) {
        setup.dz = constants.prim_dz;
        setup.dz_compressed = dz_compress(setup.dz);
    } else {
        const dzdx = attr.dzdx >> 16;
        const dzdy = attr.dzdy >> 16;
        var x_part = dzdx;
        if (dzdx < 0) {
            x_part = ~dzdx & 0x7fff;
        }
        var y_part = dzdy;
        if (dzdy < 0) {
            y_part = ~dzdy & 0x7fff;
        }
        const dzpix = normalize_dzpix(x_part + y_part);
        setup.dz = @intCast(dzpix);
        setup.dz_compressed = dz_compress(dzpix);
    }

    build_combiner_constants(&setup, 0);
    build_combiner_constants(&setup, 1);

    setup.fog_color[0] = @truncate(constants.fog_color >> 24);
    setup.fog_color[1] = @truncate(constants.fog_color >> 16);
    setup.fog_color[2] = @truncate(constants.fog_color >> 8);
    setup.fog_color[3] = @truncate(constants.fog_color);
    setup.blend_color[0] = @truncate(constants.blend_color >> 24);
    setup.blend_color[1] = @truncate(constants.blend_color >> 16);
    setup.blend_color[2] = @truncate(constants.blend_color >> 8);
    setup.blend_color[3] = @truncate(constants.blend_color);
    setup.fill_color = constants.fill_color;
    setup.min_lod = constants.min_level;

    for (0..4) |index| {
        setup.convert_factors[index] = @bitCast(constants.convert[index]);
    }

    return setup;
}

fn accesses_texel0(c: types.CombinerInputs) bool {
    return c.rgb_muladd == 1 or c.rgb_mulsub == 1 or c.rgb_mul == 1 or c.rgb_add == 1 or c.rgb_mul == 8 or
        c.alpha_muladd == 1 or c.alpha_mulsub == 1 or c.alpha_mul == 1 or c.alpha_add == 1;
}

fn accesses_texel1(c: types.CombinerInputs) bool {
    return c.rgb_muladd == 2 or c.rgb_mulsub == 2 or c.rgb_mul == 2 or c.rgb_add == 2 or c.rgb_mul == 9 or
        c.alpha_muladd == 2 or c.alpha_mulsub == 2 or c.alpha_mul == 2 or c.alpha_add == 2;
}

fn accesses_lod_frac(c: types.CombinerInputs) bool {
    return c.rgb_mul == 13 or c.alpha_mul == 0;
}

fn multi_cycle(state: *const types.StaticRasterizationState) bool {
    return (state.flags & types.R_MULTI_CYCLE) != 0;
}

fn uses_texel0(state: *const types.StaticRasterizationState) bool {
    if (multi_cycle(state)) {
        return accesses_texel0(state.combiner[0]) or accesses_texel1(state.combiner[1]);
    }
    return accesses_texel0(state.combiner[1]);
}

fn uses_texel1(state: *const types.StaticRasterizationState) bool {
    if (multi_cycle(state)) {
        return accesses_texel1(state.combiner[0]) or accesses_texel0(state.combiner[1]);
    }
    return false;
}

fn uses_pipelined_texel1(state: *const types.StaticRasterizationState) bool {
    if (!multi_cycle(state)) {
        return accesses_texel1(state.combiner[1]);
    }
    return false;
}

fn uses_lod_frac(state: *const types.StaticRasterizationState) bool {
    if (multi_cycle(state)) {
        return accesses_lod_frac(state.combiner[0]) or accesses_lod_frac(state.combiner[1]);
    }
    return false;
}

fn deduce_noise_state() void {
    const state = &static_state;
    state.flags = state.flags & ~(types.R_NEED_NOISE | types.R_NEED_NOISE_DUAL);

    if ((state.dither & 3) == 2 or ((state.dither >> 2) & 3) == 2) {
        state.flags = state.flags | types.R_NEED_NOISE;
        return;
    }

    if ((state.flags & (types.R_COPY | types.R_FILL)) != 0) {
        return;
    }

    if (multi_cycle(state) and state.combiner[0].rgb_muladd == 7) {
        state.flags = state.flags | types.R_NEED_NOISE;
    }

    if (state.combiner[1].rgb_muladd == 7) {
        state.flags = state.flags | types.R_NEED_NOISE;
    }

    if (multi_cycle(state) and state.combiner[0].rgb_muladd == 7 and state.combiner[1].rgb_muladd == 7) {
        state.flags = state.flags | types.R_NEED_NOISE_DUAL;
    }

    const alpha_both = types.R_ALPHA_TEST | types.R_ALPHA_TEST_DITHER;
    if ((state.flags & alpha_both) == alpha_both) {
        state.flags = state.flags | types.R_NEED_NOISE;
    }
}

fn keep_muladd(value: u8) u8 {
    switch (value) {
        7, 1, 2, 0, 6, 4 => return value,
        else => return 8,
    }
}

fn keep_mulsub(value: u8) u8 {
    switch (value) {
        0, 1, 2, 4, 7 => return value,
        else => return 8,
    }
}

fn keep_mul(value: u8) u8 {
    switch (value) {
        0, 7, 1, 2, 8, 9, 4, 11, 13, 15 => return value,
        else => return 16,
    }
}

fn keep_add(value: u8) u8 {
    switch (value) {
        1, 2, 0, 6, 4 => return value,
        else => return 7,
    }
}

fn keep_alpha_addsub(value: u8) u8 {
    switch (value) {
        0, 1, 2, 4, 6 => return value,
        else => return 7,
    }
}

fn keep_alpha_mul(value: u8) u8 {
    switch (value) {
        0, 1, 2, 4 => return value,
        else => return 7,
    }
}

fn normalize_combiner(c: *types.CombinerInputs) void {
    c.rgb_muladd = keep_muladd(c.rgb_muladd);
    c.rgb_mulsub = keep_mulsub(c.rgb_mulsub);
    c.rgb_mul = keep_mul(c.rgb_mul);
    c.rgb_add = keep_add(c.rgb_add);
    c.alpha_muladd = keep_alpha_addsub(c.alpha_muladd);
    c.alpha_mulsub = keep_alpha_addsub(c.alpha_mulsub);
    c.alpha_mul = keep_alpha_mul(c.alpha_mul);
    c.alpha_add = keep_alpha_addsub(c.alpha_add);
}

fn normalize_static_state(input: types.StaticRasterizationState) types.StaticRasterizationState {
    var state = input;

    if ((state.flags & types.R_FILL) != 0) {
        state = .{};
        state.flags = types.R_FILL;
        return state;
    }

    if ((state.flags & types.R_COPY) != 0) {
        const keep = types.R_COPY | types.R_TLUT | types.R_TLUT_TYPE | types.R_USES_TEXEL0 | types.R_USE_STATIC_TEXTURE_SIZE_FORMAT | types.R_TEX_LOD_ENABLE | types.R_DETAIL_LOD_ENABLE | types.R_PERSPECTIVE_CORRECT | types.R_ALPHA_TEST;
        const flags = state.flags & keep;
        const fmt = state.texture_fmt;
        const size = state.texture_size;
        state = .{};
        state.flags = flags;
        state.texture_fmt = fmt;
        state.texture_size = size;
        return state;
    }

    if ((state.flags & (types.R_MULTI_CYCLE | types.R_USES_PIPELINED_TEXEL1)) == 0) {
        state.flags = state.flags & ~(types.R_BILERP_1 | types.R_CONVERT_ONE);
    }

    normalize_combiner(&state.combiner[0]);
    normalize_combiner(&state.combiner[1]);
    return state;
}

fn deduce_static_texture_state(tile: usize, lod_level: u32) void {
    var max_lod_level = lod_level;
    const state = &static_state;
    state.flags = state.flags & ~types.R_USE_STATIC_TEXTURE_SIZE_FORMAT;
    state.texture_size = 0;
    state.texture_fmt = 0;

    if ((state.flags & types.R_FILL) != 0) {
        return;
    }

    const fmt = tiles[tile].meta.fmt;
    const size = tiles[tile].meta.size;

    if ((state.flags & types.R_COPY) == 0) {
        var texel0 = uses_texel0(state);
        const texel1 = uses_texel1(state);
        const pipelined = uses_pipelined_texel1(state);
        const lod_frac = uses_lod_frac(state);

        if (texel1 and (state.flags & types.R_CONVERT_ONE) != 0) {
            texel0 = true;
        }

        state.flags = state.flags & ~(types.R_USES_TEXEL0 | types.R_USES_TEXEL1 | types.R_USES_PIPELINED_TEXEL1 | types.R_USES_LOD);

        if (texel0) {
            state.flags = state.flags | types.R_USES_TEXEL0;
        }
        if (texel1) {
            state.flags = state.flags | types.R_USES_TEXEL1;
        }
        if (pipelined) {
            state.flags = state.flags | types.R_USES_PIPELINED_TEXEL1;
        }
        if (lod_frac or (state.flags & types.R_TEX_LOD_ENABLE) != 0) {
            state.flags = state.flags | types.R_USES_LOD;
        }

        if (!texel0 and !texel1 and !pipelined) {
            return;
        }

        const use_lod = (state.flags & types.R_TEX_LOD_ENABLE) != 0;
        const use_detail = (state.flags & types.R_DETAIL_LOD_ENABLE) != 0;
        const physical_texel1 = texel1 and ((state.flags & types.R_CONVERT_ONE) == 0 or (state.flags & types.R_BILERP_1) != 0);

        if (!use_lod) {
            max_lod_level = 0;
            if (physical_texel1) {
                max_lod_level = 1;
            }
        }

        if (use_detail) {
            max_lod_level = max_lod_level + 1;
        }

        max_lod_level = @min(max_lod_level, 7);

        for (1..max_lod_level + 1) |index| {
            const other = tiles[(tile + index) & 7].meta;

            if (other.fmt != fmt) {
                return;
            }
            if (other.size != size) {
                return;
            }
        }
    }

    state.flags = state.flags | types.R_USE_STATIC_TEXTURE_SIZE_FORMAT;
    state.texture_fmt = fmt;
    state.texture_size = size;
}

fn fixup_triangle_setup(setup: *types.TriangleSetup) void {
    const start_y: i32 = @as(i32, setup.yh) & ~@as(i32, 3);

    if (@as(i32, setup.ym) < start_y) {
        setup.ym = std.math.maxInt(i16);
    }

    if ((static_state.flags & types.R_INTERLACE_FIELD) != 0) {
        setup.flags = setup.flags | types.TRIANGLE_INTERLACE_FIELD;

        if ((static_state.flags & types.R_INTERLACE_KEEP_ODD) != 0) {
            setup.flags = setup.flags | types.TRIANGLE_INTERLACE_KEEP_ODD;
        }
    }

    if ((static_state.flags & (types.R_COPY | types.R_FILL)) != 0) {
        setup.flags = setup.flags | types.TRIANGLE_FILL_COPY_RASTER;
    }
}

fn allocate_span_jobs(setup: *const types.TriangleSetup) types.SpanInfoOffsets {
    const min_active_sub = @max(@as(i32, setup.yh), @as(i32, @intCast(scissor_state.ylo)));
    const min_active_line = min_active_sub >> 2;
    const max_active_sub = @min(@as(i32, setup.yl) - 1, @as(i32, @intCast(scissor_state.yhi)) - 1);
    const max_active_line = max_active_sub >> 2;

    if (max_active_line < min_active_line) {
        return .{ .offset = 0, .ylo = 0, .yhi = -1, .padding = 0 };
    }

    var height = @max(max_active_line - min_active_line + 2, 0);
    height = @min(height, 1024);

    const jobs: u32 = @intCast(@divTrunc(height + @as(i32, types.WORKGROUP_SIZE) - 1, @as(i32, types.WORKGROUP_SIZE)));

    var offsets = types.SpanInfoOffsets{};
    offsets.offset = @intCast(span_jobs_cache.count * types.WORKGROUP_SIZE);
    offsets.ylo = min_active_line;
    offsets.yhi = max_active_line;

    for (0..jobs) |index| {
        var job = types.SpanInterpolationJob{};
        job.primitive_index = @intCast(triangle_cache.count);
        job.base_y = @intCast(min_active_line + @as(i32, @intCast(types.WORKGROUP_SIZE * index)));
        job.max_y = @intCast(max_active_line + 1);
        stream_add(&span_jobs_cache, std.mem.asBytes(&job));
    }

    return offsets;
}

fn update_deduced_height(setup: *const types.TriangleSetup) void {
    const max_active_sub = @min(@as(i32, setup.yl) - 1, @as(i32, @intCast(scissor_state.yhi)) - 1);
    const max_active_line = max_active_sub >> 2;
    const height = @max(max_active_line + 1, 0);
    fb_deduced_height = @max(fb_deduced_height, @as(u32, @intCast(height)));
}

fn need_flush() bool {
    const caches_full = cache_full(&static_cache) or cache_full(&depth_blend_cache) or (tile_info_cache.count + 8 > types.MAX_TILE_INFO_STATES);
    const triangles_full = cache_full(&triangle_cache);
    const span_full = span_jobs_cache.count * types.WORKGROUP_SIZE + types.MAX_HEIGHT > types.MAX_SPAN_SETUPS;
    const widest = if (factor > 4) (@min(fb_width, types.MAX_WIDTH) + 7) / 8 else types.MAX_WIDTH / 8;
    const tallest = if (factor > 4) 64 else types.MAX_HEIGHT / 8;
    const tiles_full = shaded_tiles + widest * tallest * factor * factor > tile_instances();
    return caches_full or triangles_full or span_full or tiles_full;
}

pub fn draw_shaded_primitive(setup: *types.TriangleSetup, attr: types.AttributeSetup) void {
    fixup_triangle_setup(setup);
    shaded_tiles = shaded_tiles + max_tiles(setup);
    update_deduced_height(setup);

    const offsets = allocate_span_jobs(setup);
    stream_add(&span_offsets_cache, std.mem.asBytes(&offsets));
    stream_add(&triangle_cache, std.mem.asBytes(setup));

    var stored = attr;
    if (constants.use_prim_depth) {
        stored.z = constants.prim_depth;
        stored.dzdx = 0;
        stored.dzde = 0;
        stored.dzdy = 0;
    }
    stream_add(&attribute_cache, std.mem.asBytes(&stored));

    const derived = build_derived_attributes(&attr);
    stream_add(&derived_cache, std.mem.asBytes(&derived));
    stream_add(&scissor_cache, std.mem.asBytes(&scissor_state));

    deduce_static_texture_state(setup.tile & 7, setup.tile >> 3);
    deduce_noise_state();

    var indices = types.InstanceIndices{};
    indices.static_index = @intCast(state_add(&static_cache, std.mem.asBytes(&normalize_static_state(static_state))));
    indices.depth_blend_index = @intCast(state_add(&depth_blend_cache, std.mem.asBytes(&depth_blend)));
    indices.tile_instance_index = @truncate(tmem_upload_count);

    for (0..8) |index| {
        indices.tile_indices[index] = @intCast(state_add(&tile_info_cache, std.mem.asBytes(&tiles[index])));
    }

    stream_add(&indices_cache, std.mem.asBytes(&indices));

    fb_color_write_pending = true;
    if ((depth_blend.flags & types.D_DEPTH_UPDATE) != 0) {
        fb_depth_write_pending = true;
    }

    if (need_flush()) {
        flush_queues();
    }
}

pub fn set_tile(tile: usize, meta: types.TileMeta) void {
    tiles[tile].meta = meta;
}

pub fn set_tile_size(tile: usize, slo: u32, shi: u32, tlo: u32, thi: u32) void {
    tiles[tile].size.slo = slo;
    tiles[tile].size.shi = shi;
    tiles[tile].size.tlo = tlo;
    tiles[tile].size.thi = thi;
}

fn tmem_upload_needs_flush(addr: u32) bool {
    if (fb_color_write_pending) {
        var offset = (addr -% fb_addr) & (RDRAM_SIZE - 1);
        const pending_pixels = fb_deduced_height * fb_width;

        switch (fb_fmt) {
            types.FB_RGBA5551, types.FB_I8 => offset = offset >> 1,
            types.FB_RGBA8888 => offset = offset >> 2,
            else => {},
        }

        if (offset < pending_pixels) {
            return true;
        }
    }

    if (fb_depth_write_pending) {
        var offset = (addr -% fb_depth_addr) & (RDRAM_SIZE - 1);
        const pending_pixels = fb_deduced_height * fb_width;
        offset = offset >> 1;

        if (offset < pending_pixels) {
            return true;
        }
    }

    return false;
}

pub fn load_tile(tile: usize, info: types.LoadTileInfo) void {
    if (tmem_upload_needs_flush(info.tex_addr)) {
        flush_queues();
    }

    if (info.mode != types.UPLOAD_BLOCK) {
        if ((info.thi >> 2) < (info.tlo >> 2)) {
            return;
        }

        const pixel_count = (((info.shi >> 2) -% (info.slo >> 2)) +% 1) & 0xfff;
        if (pixel_count == 0) {
            return;
        }
    } else {
        const pixel_count = ((info.shi -% info.slo) +% 1) & 0xfff;
        if (pixel_count == 0 or pixel_count > 2048) {
            return;
        }
    }

    if (info.mode == types.UPLOAD_TILE) {
        const meta = tiles[tile].meta;
        const pixels_per_line = (((info.shi >> 2) -% (info.slo >> 2)) +% 1) & 0xfff;
        var quad_words = ((pixels_per_line << @intCast(meta.size)) + 15) >> 4;

        if (meta.size > info.size) {
            quad_words = quad_words << @intCast(meta.size - info.size);
        } else if (meta.size < info.size) {
            quad_words = quad_words >> @intCast(info.size - meta.size);
        }

        const bytes_per_line = @max(quad_words * 8, meta.stride);
        var max_bytes_per_line: u32 = 0x1000;

        if (meta.fmt == types.FMT_YUV) {
            max_bytes_per_line = max_bytes_per_line / 2;
        }

        const num_lines = ((info.thi >> 2) - (info.tlo >> 2)) + 1;
        const total_bytes = bytes_per_line * num_lines;

        if (total_bytes > max_bytes_per_line) {
            var max_lines = max_bytes_per_line / bytes_per_line;
            max_lines = max_lines & ~@as(u32, 1);

            if (max_lines == 0) {
                return;
            }

            var line: u32 = 0;
            for (0..1024) |_| {
                if (line >= num_lines) {
                    break;
                }

                const to_copy = @min(num_lines - line, max_lines);
                var partial = info;
                partial.tlo = info.tlo + (line << 2);
                partial.thi = partial.tlo + ((to_copy - 1) << 2);
                load_tile_iteration(tile, partial, line * meta.stride);
                line = line + max_lines;
            }

            tiles[tile].size.slo = info.slo;
            tiles[tile].size.shi = info.shi;
            tiles[tile].size.tlo = info.tlo;
            tiles[tile].size.thi = info.thi;
        } else {
            load_tile_iteration(tile, info, 0);
        }
    } else {
        load_tile_iteration(tile, info, 0);
    }
}

fn load_tile_iteration(tile: usize, info: types.LoadTileInfo, tmem_offset: u32) void {
    const size = &tiles[tile].size;
    const meta = tiles[tile].meta;
    size.slo = info.slo;
    size.shi = info.shi;
    size.tlo = info.tlo;
    size.thi = info.thi;

    if (meta.fmt == types.FMT_YUV and (meta.size != types.SIZE_16 or info.size != types.SIZE_16)) {
        return;
    }

    if (info.size == types.SIZE_4) {
        return;
    }

    if (meta.size == types.SIZE_32 and meta.fmt != types.FMT_RGBA) {
        return;
    }

    if (info.mode == types.UPLOAD_TLUT and meta.size == types.SIZE_32) {
        return;
    }

    if (info.mode != types.UPLOAD_TLUT) {
        if (info.size == types.SIZE_32 and meta.size == types.SIZE_8) {
            return;
        }
        if (info.size == types.SIZE_16 and meta.size == types.SIZE_4) {
            return;
        }
        if (info.size == types.SIZE_32 and meta.size == types.SIZE_4) {
            return;
        }
    }

    var upload = types.UploadInfo{};
    upload.tmem_stride_words = @intCast(meta.stride >> 1);

    var upload_x: u32 = 0;
    var upload_y: u32 = 0;
    var upload_mode = info.mode;

    if (upload_mode == types.UPLOAD_BLOCK) {
        upload_x = info.slo;
        upload_y = info.tlo;

        const pixel_count = (info.shi -% info.slo +% 1) & 0xfff;
        const dt = info.thi;
        const max_tmem_iteration = (pixel_count - 1) >> @intCast(4 - info.size);
        const max_t = (max_tmem_iteration * dt) >> 11;

        if (max_t != 0) {
            var max_elements = ((@as(u32, 1) << 11) + dt - 1) / dt;
            var min_elements = (@as(u32, 1) << 11) / dt;
            var uneven_dt = max_elements != min_elements;

            if (uneven_dt) {
                var overflow = dt * max_elements - (1 << 11);
                overflow = overflow * max_t;

                if (overflow < dt) {
                    min_elements = max_elements;
                    uneven_dt = false;
                }
            }

            upload.dxt = @intCast(dt << 5);

            if (meta.size == types.SIZE_32 or meta.fmt == types.FMT_YUV) {
                upload.tmem_stride_words = upload.tmem_stride_words << 1;

                if (uneven_dt and meta.size != info.size) {
                    return;
                }
            }

            if (meta.size > info.size) {
                const shift: u5 = @intCast(meta.size - info.size);
                max_elements = max_elements << shift;
                min_elements = min_elements << shift;
                upload.dxt = upload.dxt >> shift;
            } else if (info.size > meta.size) {
                return;
            }

            const stride_64: u32 = @intCast(upload.tmem_stride_words >> 2);
            const max_line_stride = max_elements + stride_64;
            const min_line_stride = min_elements + stride_64;
            upload.min_t_mod = 1.0 / @as(f32, @floatFromInt(max_line_stride));
            upload.max_t_mod = 1.0 / @as(f32, @floatFromInt(min_line_stride));
            upload.width = @intCast(pixel_count);
            upload.height = 1;
            upload.tmem_stride_words = upload.tmem_stride_words >> 2;
        } else {
            upload.width = @intCast(pixel_count);
            upload.height = 1;
            upload.tmem_stride_words = 0;
            upload_mode = types.UPLOAD_TILE;
        }
    } else {
        upload_x = info.slo >> 2;
        upload_y = info.tlo >> 2;
        upload.width = @intCast((((info.shi >> 2) -% (info.slo >> 2)) +% 1) & 0xfff);
        upload.height = @intCast(((info.thi >> 2) - (info.tlo >> 2)) + 1);
    }

    if (upload.width == 0) {
        return;
    }

    switch (info.size) {
        types.SIZE_8 => upload.vram_effective_width = (upload.width + 7) & ~@as(i32, 7),
        types.SIZE_16 => {
            if (upload_mode == types.UPLOAD_TLUT) {
                upload.vram_effective_width = upload.width;
            } else {
                upload.vram_effective_width = (upload.width + 3) & ~@as(i32, 3);
            }
        },
        types.SIZE_32 => upload.vram_effective_width = (upload.width + 1) & ~@as(i32, 1),
        else => {},
    }

    switch (meta.size) {
        types.SIZE_4 => {
            upload.width = (upload.width + 15) & ~@as(i32, 15);
            upload.width = upload.width >> 2;
        },
        types.SIZE_8 => {
            upload.width = (upload.width + 7) & ~@as(i32, 7);
            upload.width = upload.width >> 1;
        },
        types.SIZE_16 => {
            upload.width = (upload.width + 3) & ~@as(i32, 3);
            if (meta.fmt == types.FMT_YUV) {
                upload.width = upload.width >> 1;
            }
        },
        else => {
            upload.width = (upload.width + 1) & ~@as(i32, 1);
        },
    }

    if (upload.height > 1 and upload_mode == types.UPLOAD_TLUT) {
        return;
    }

    const texel_shift: u5 = @intCast(info.size - 1);
    const vram_offset = (info.tex_width * upload_y + upload_x) << texel_shift;
    upload.vram_addr = @intCast(info.tex_addr + vram_offset);

    if (upload_mode == types.UPLOAD_BLOCK) {
        upload.vram_width = upload.vram_effective_width;
    } else {
        upload.vram_width = @intCast(info.tex_width);
    }

    upload.vram_size = info.size;
    upload.tmem_offset = @intCast((meta.offset + tmem_offset) & 0xfff);
    upload.tmem_size = meta.size;
    upload.tmem_fmt = meta.fmt;
    upload.mode = @intCast(upload_mode);
    upload.inv_tmem_stride_words = 1.0 / @as(f32, @floatFromInt(upload.tmem_stride_words));
    tmem_uploads[tmem_upload_count] = upload;
    tmem_upload_count = tmem_upload_count + 1;

    if (tmem_upload_count + 1 >= types.MAX_TMEM_INSTANCES) {
        flush_queues();
    }
}

fn sext9(value: u16) i32 {
    return @as(i32, value ^ 0x100) - 0x100;
}

pub fn set_convert(k: [6]u16) void {
    for (0..4) |index| {
        const value: i32 = 2 * sext9(k[index]) + 1;
        constants.convert[index] = @bitCast(@as(i16, @truncate(value)));
    }

    constants.convert[4] = k[4];
    constants.convert[5] = k[5];
}

pub fn set_primitive_depth(depth: u32, dz: u32) void {
    constants.prim_depth = @bitCast((depth & 0x7fff) << 16);
    constants.prim_dz = @truncate(dz);
}

const Snapshot = @import("state");

const TMEM_SIZE = 0x1000;

fn copy_part(source: vk.Buffer, source_offset: u64, target: vk.Buffer, target_offset: u64, size: u64) void {
    const region = vulkan.VkBufferCopy{ .srcOffset = source_offset, .dstOffset = target_offset, .size = size };
    vk.f.cmd_copy_buffer.?(vk.cmd, source.handle, target.handle, 1, &region);
}

// Coverage bits and texture memory live only on the GPU; they cross through the staging buffer.
pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &fb_addr, &fb_depth_addr, &fb_width, &fb_deduced_height, &fb_fmt, &fb_depth_write_pending, &fb_color_write_pending, &scissor_state, &static_state, &depth_blend, &tiles, &constants });

    if (stream.mode == .save) {
        vk.begin();
        copy_part(hidden_buffer, 0, staging, 0, HIDDEN_SIZE);
        copy_part(tmem, 0, staging, HIDDEN_SIZE, TMEM_SIZE);
        var barrier = std.mem.zeroes(vulkan.VkMemoryBarrier);
        barrier.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = vulkan.VK_ACCESS_TRANSFER_WRITE_BIT;
        barrier.dstAccessMask = vulkan.VK_ACCESS_HOST_READ_BIT;
        vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT, vulkan.VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &barrier, 0, null, 0, null);
        vk.submit();
    }

    stream.slice(staging.mapped[0 .. HIDDEN_SIZE + TMEM_SIZE]);

    if (stream.mode == .load) {
        vk.begin();
        copy_part(staging, 0, hidden_buffer, 0, HIDDEN_SIZE);
        copy_part(staging, HIDDEN_SIZE, tmem, 0, TMEM_SIZE);
        vk.compute_barrier();
        vk.submit();
        dirty_count = 0;
        rdram_on_gpu = false;
    }
}
