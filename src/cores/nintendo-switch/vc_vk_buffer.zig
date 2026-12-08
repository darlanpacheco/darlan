const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const vk_texture = @import("vc_vk_texture.zig");
const cache = @import("vc_buffer_cache.zig");
const shaders = @import("shaders");

pub const HostBuffer = struct {
    handle: vulkan.VkBuffer = null,
    memory: vulkan.VkDeviceMemory = null,
    size: u64 = 0,
    mapped: ?[*]u8 = null,
};

const ALL_USAGE: vulkan.VkBufferUsageFlags = vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT | vulkan.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_INDEX_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT;

const STAGING_SIZE: u64 = 128 << 20;
const STREAM_SIZE: u64 = 64 << 20;
const SCRATCH_SIZE: u64 = 64 << 20;
const DRAW_RESERVE: u64 = 4 << 20;
const DESCRIPTOR_SETS: u32 = 4096;
const GPU_LATENCY_TICKS: u64 = 3;

pub const NUM_STAGES = cache.NUM_STAGES;

pub const Bind = struct { buffer: vulkan.VkBuffer = null, offset: u64 = 0, size: u64 = 0 };
pub const IndexBind = struct { buffer: vulkan.VkBuffer = null, offset: u64 = 0, index_type: vulkan.VkIndexType = vulkan.VK_INDEX_TYPE_UINT16 };

pub var uniforms: [NUM_STAGES][cache.NUM_GRAPHICS_UNIFORM_BUFFERS]Bind = undefined;
pub var uniform_count: [NUM_STAGES]u32 = @splat(0);
pub var storages: [NUM_STAGES][cache.NUM_STORAGE_BUFFERS]Bind = undefined;
pub var storage_count: [NUM_STAGES]u32 = @splat(0);
pub var vertex_buffers: [cache.NUM_VERTEX_BUFFERS]Bind = undefined;
pub var vertex_mask: u32 = 0;
pub var index: IndexBind = .{};
pub var current_stage: usize = 0;
pub var base_vertex: u32 = 0;

var limits: vulkan.VkPhysicalDeviceLimits = undefined;
var ready = false;
var null_buffer: *HostBuffer = undefined;
var upload_ring: *HostBuffer = undefined;
var upload_used: u64 = 0;
var download_ring: *HostBuffer = undefined;
var download_used: u64 = 0;
var stream_ring: *HostBuffer = undefined;
var stream_used: u64 = 0;
var scratch: *HostBuffer = undefined;
var scratch_used: u64 = 0;

const Deferred = struct { buffer: *HostBuffer, tick: u64 };
var deferred_free: std.ArrayList(Deferred) = .empty;

fn allocator() std.mem.Allocator {
    return std.heap.page_allocator;
}

fn memory_barrier() void {
    var barrier = std.mem.zeroes(vulkan.VkMemoryBarrier);
    barrier.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_BARRIER;
    barrier.srcAccessMask = vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    barrier.dstAccessMask = vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &barrier, 0, null, 0, null);
}

pub fn make(size: u64, usage: vulkan.VkBufferUsageFlags, host: bool) *HostBuffer {
    const result = if (allocator().create(HostBuffer)) |value| value else |_| @panic("buffer runtime allocation error");
    result.* = .{ .size = size };
    var info = std.mem.zeroes(vulkan.VkBufferCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
    info.size = size;
    info.usage = usage;
    info.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    vk.check(vk.f.create_buffer.?(vk.device, &info, null, &result.handle), "Vulkan buffer error");
    var requirements: vulkan.VkMemoryRequirements = undefined;
    vk.f.get_buffer_memory_requirements.?(vk.device, result.handle, &requirements);
    var allocate = std.mem.zeroes(vulkan.VkMemoryAllocateInfo);
    allocate.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate.allocationSize = requirements.size;
    const wanted: vulkan.VkMemoryPropertyFlags = if (host) vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT else vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
    allocate.memoryTypeIndex = vk.find_memory_type(requirements.memoryTypeBits, wanted);
    vk.check(vk.f.allocate_memory.?(vk.device, &allocate, null, &result.memory), "Vulkan buffer memory error");
    vk.check(vk.f.bind_buffer_memory.?(vk.device, result.handle, result.memory, 0), "Vulkan buffer bind error");
    if (host) {
        var pointer: ?*anyopaque = null;
        vk.check(vk.f.map_memory.?(vk.device, result.memory, 0, vulkan.VK_WHOLE_SIZE, 0, &pointer), "Vulkan buffer map error");
        result.mapped = @ptrCast(pointer.?);
    }
    return result;
}

pub fn destroy(buffer: *HostBuffer) void {
    vk.f.destroy_buffer.?(vk.device, buffer.handle, null);
    vk.f.free_memory.?(vk.device, buffer.memory, null);
    allocator().destroy(buffer);
}

const Pass = struct { module: vulkan.VkShaderModule = null, pipeline: vulkan.VkPipeline = null };
var quad_pass: Pass = .{};
var uint8_pass: Pass = .{};
var pass_set_layout: vulkan.VkDescriptorSetLayout = null;
var pass_layout: vulkan.VkPipelineLayout = null;
var pass_pool: vulkan.VkDescriptorPool = null;
var pass_sets_used: u32 = 0;

fn as_words(bytes: []align(4) const u8) []const u32 {
    return std.mem.bytesAsSlice(u32, bytes);
}

fn make_pass(words: []const u32) Pass {
    var result: Pass = .{};
    result.module = vk.create_shader_module(words);
    var stage = std.mem.zeroes(vulkan.VkPipelineShaderStageCreateInfo);
    stage.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stage.stage = vulkan.VK_SHADER_STAGE_COMPUTE_BIT;
    stage.module = result.module;
    stage.pName = "main";
    var create = std.mem.zeroes(vulkan.VkComputePipelineCreateInfo);
    create.sType = vulkan.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
    create.stage = stage;
    create.layout = pass_layout;
    vk.check(vk.f.create_compute_pipelines.?(vk.device, null, 1, &create, null, &result.pipeline), "Vulkan compute pipeline error");
    return result;
}

fn init_passes() void {
    var bindings: [2]vulkan.VkDescriptorSetLayoutBinding = undefined;
    for (0..2) |i| {
        bindings[i] = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
        bindings[i].binding = @intCast(i);
        bindings[i].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        bindings[i].descriptorCount = 1;
        bindings[i].stageFlags = vulkan.VK_SHADER_STAGE_COMPUTE_BIT;
    }
    var set_info = std.mem.zeroes(vulkan.VkDescriptorSetLayoutCreateInfo);
    set_info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    set_info.bindingCount = 2;
    set_info.pBindings = &bindings;
    vk.check(vk.f.create_descriptor_set_layout.?(vk.device, &set_info, null, &pass_set_layout), "Vulkan pass set layout error");
    var range: vulkan.VkPushConstantRange = .{ .stageFlags = vulkan.VK_SHADER_STAGE_COMPUTE_BIT, .offset = 0, .size = 12 };
    var layout_info = std.mem.zeroes(vulkan.VkPipelineLayoutCreateInfo);
    layout_info.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    layout_info.setLayoutCount = 1;
    layout_info.pSetLayouts = &pass_set_layout;
    layout_info.pushConstantRangeCount = 1;
    layout_info.pPushConstantRanges = &range;
    vk.check(vk.f.create_pipeline_layout.?(vk.device, &layout_info, null, &pass_layout), "Vulkan pass layout error");
    var size: vulkan.VkDescriptorPoolSize = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = DESCRIPTOR_SETS * 2 };
    var pool_info = std.mem.zeroes(vulkan.VkDescriptorPoolCreateInfo);
    pool_info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    pool_info.maxSets = DESCRIPTOR_SETS;
    pool_info.poolSizeCount = 1;
    pool_info.pPoolSizes = &size;
    vk.check(vk.f.create_descriptor_pool.?(vk.device, &pool_info, null, &pass_pool), "Vulkan pass pool error");
    quad_pass = make_pass(as_words(&shaders.vulkan_quad_indexed_comp));
    uint8_pass = make_pass(as_words(&shaders.vulkan_uint8_packed_comp));
}

fn scratch_alloc(size: u64) u64 {
    const aligned = (scratch_used + 255) & ~@as(u64, 255);
    if (aligned + size > scratch.size) {
        finish();
        scratch_used = 0;
        return scratch_alloc(size);
    }
    scratch_used = aligned + size;
    return aligned;
}

fn dispatch_pass(pass: Pass, src: vulkan.VkBuffer, src_offset: u64, src_size: u64, dst_offset: u64, dst_size: u64, push: []const u32, groups: u32) void {
    if (pass_sets_used == DESCRIPTOR_SETS) {
        finish();
    }
    var set_layout = pass_set_layout;
    var allocate = std.mem.zeroes(vulkan.VkDescriptorSetAllocateInfo);
    allocate.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    allocate.descriptorPool = pass_pool;
    allocate.descriptorSetCount = 1;
    allocate.pSetLayouts = &set_layout;
    var set: vulkan.VkDescriptorSet = null;
    vk.check(vk.f.allocate_descriptor_sets.?(vk.device, &allocate, &set), "Vulkan pass descriptor error");
    pass_sets_used = pass_sets_used + 1;
    var infos = [2]vulkan.VkDescriptorBufferInfo{
        .{ .buffer = src, .offset = src_offset, .range = (src_size + 3) & ~@as(u64, 3) },
        .{ .buffer = scratch.handle, .offset = dst_offset, .range = dst_size },
    };
    var writes: [2]vulkan.VkWriteDescriptorSet = undefined;
    for (0..2) |i| {
        writes[i] = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
        writes[i].sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        writes[i].dstSet = set;
        writes[i].dstBinding = @intCast(i);
        writes[i].descriptorCount = 1;
        writes[i].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        writes[i].pBufferInfo = &infos[i];
    }
    vk.f.update_descriptor_sets.?(vk.device, 2, &writes, 0, null);
    vk.begin();
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, pass.pipeline);
    vk.f.cmd_bind_descriptor_sets.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, pass_layout, 0, 1, &set, 0, null);
    vk.f.cmd_push_constants.?(vk.cmd, pass_layout, vulkan.VK_SHADER_STAGE_COMPUTE_BIT, 0, @intCast(push.len * 4), push.ptr);
    vk.f.cmd_dispatch.?(vk.cmd, groups, 1, 1);
    memory_barrier();
}

fn assemble_quads(format: u32, num_vertices: u32, base: u32, src: vulkan.VkBuffer, src_offset: u64, is_strip: bool) u64 {
    const index_shift: u32 = switch (format) {
        0 => 0,
        1 => 1,
        else => 2,
    };
    const input_size: u64 = @as(u64, num_vertices) << @intCast(index_shift);
    const quads: u32 = if (is_strip) (if (num_vertices >= 4) (num_vertices - 2) / 2 else 0) else num_vertices / 4;
    const num_tri_vertices = quads * 6;
    const out_size: u64 = @as(u64, num_tri_vertices) * 4;
    if (num_tri_vertices == 0) {
        return 0;
    }
    const out_offset = scratch_alloc(out_size);
    const push = [3]u32{ base, index_shift, if (is_strip) 1 else 0 };
    dispatch_pass(quad_pass, src, src_offset, input_size, out_offset, out_size, &push, (num_tri_vertices + 1023) / 1024);
    return out_offset;
}

fn assemble_uint8(num_vertices: u32, src: vulkan.VkBuffer, src_offset: u64) u64 {
    const out_size: u64 = (@as(u64, num_vertices) * 2 + 3) & ~@as(u64, 3);
    const out_offset = scratch_alloc(out_size);
    const push = [1]u32{num_vertices};
    dispatch_pass(uint8_pass, src, src_offset, num_vertices, out_offset, out_size, &push, (num_vertices / 2 + 1023) / 1024);
    return out_offset;
}

const QuadLut = struct {
    buffer: ?*HostBuffer = null,
    num_indices: u32 = 0,
    index_type: vulkan.VkIndexType = vulkan.VK_INDEX_TYPE_UINT16,
    strip: bool = false,

    fn quads_num(self: *const QuadLut, count: u32) u32 {
        if (self.strip) {
            return if (count >= 4) (count - 2) / 2 else 0;
        }
        return count / 4;
    }

    fn update(self: *QuadLut, wanted: u32) void {
        if (wanted <= self.num_indices) {
            return;
        }
        finish();
        if (self.buffer) |old| {
            destroy(old);
        }
        self.num_indices = wanted;
        self.index_type = if (wanted <= 0xFFFF) vulkan.VK_INDEX_TYPE_UINT16 else vulkan.VK_INDEX_TYPE_UINT32;
        const quads = self.quads_num(wanted);
        const bytes_per_index: u64 = if (self.index_type == vulkan.VK_INDEX_TYPE_UINT16) 2 else 4;
        const copies: u32 = 4;
        const size = @as(u64, quads) * 6 * bytes_per_index * copies;
        const created = make(@max(size, 16), vulkan.VK_BUFFER_USAGE_INDEX_BUFFER_BIT, true);
        self.buffer = created;
        const pattern: [6]u32 = if (self.strip) .{ 0, 3, 1, 0, 2, 3 } else .{ 0, 1, 2, 0, 2, 3 };
        const step: u32 = if (self.strip) 2 else 4;
        var out = created.mapped.?;
        for (0..copies) |first| {
            for (0..quads) |quad| {
                for (pattern) |entry| {
                    const value: u32 = @as(u32, @intCast(first)) + entry + @as(u32, @intCast(quad)) * step;
                    if (bytes_per_index == 2) {
                        std.mem.writeInt(u16, out[0..2], @truncate(value), .little);
                    } else {
                        std.mem.writeInt(u32, out[0..4], value, .little);
                    }
                    out = out + bytes_per_index;
                }
            }
        }
    }

    fn bind(self: *QuadLut, first: u32) void {
        const bytes_per_index: u64 = if (self.index_type == vulkan.VK_INDEX_TYPE_UINT16) 2 else 4;
        const sub_first_offset = @as(u64, first % 4) * self.quads_num(self.num_indices);
        const offset = (sub_first_offset + self.quads_num(first)) * 6 * bytes_per_index;
        index = .{ .buffer = self.buffer.?.handle, .offset = offset, .index_type = self.index_type };
    }
};

var quad_array_lut: QuadLut = .{};
var quad_strip_lut: QuadLut = .{ .strip = true };

pub fn init() void {
    if (ready) {
        return;
    }
    var properties: vulkan.VkPhysicalDeviceProperties = undefined;
    vk.f.get_physical_device_properties.?(vk.physical_device, &properties);
    limits = properties.limits;
    null_buffer = make(4096, ALL_USAGE, false);
    upload_ring = make(STAGING_SIZE, vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT, true);
    download_ring = make(STAGING_SIZE, vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT, true);
    stream_ring = make(STREAM_SIZE, vulkan.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, true);
    scratch = make(SCRATCH_SIZE, vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | vulkan.VK_BUFFER_USAGE_INDEX_BUFFER_BIT, false);
    quad_array_lut = .{};
    quad_strip_lut = .{ .strip = true };
    init_passes();
    ready = true;
}

pub fn create_buffer(cpu_addr: u64, size: u64) usize {
    _ = cpu_addr;
    init();
    if (size == 0) {
        return @intFromPtr(null_buffer);
    }
    return @intFromPtr(make(size, ALL_USAGE, false));
}

pub fn destroy_buffer(handle: usize) void {
    if (handle == 0 or handle == @intFromPtr(null_buffer)) {
        return;
    }
    destroy(@ptrFromInt(handle));
}

pub fn current_tick() u64 {
    return vk.submit_count;
}

pub fn is_free(tick: u64) bool {
    return vk.submit_count >= tick + GPU_LATENCY_TICKS;
}

pub fn wait(tick: u64) void {
    if (is_free(tick)) {
        return;
    }
    finish();
}

pub fn finish() void {
    vk_texture.finish();
    upload_used = 0;
    download_used = 0;
    stream_used = 0;
    scratch_used = 0;
    if (pass_sets_used != 0) {
        vk.check(vk.f.reset_descriptor_pool.?(vk.device, pass_pool, 0), "Vulkan pass pool reset error");
        pass_sets_used = 0;
    }
    release_deferred();
}

fn release_deferred() void {
    var kept: usize = 0;
    for (deferred_free.items) |entry| {
        if (is_free(entry.tick)) {
            destroy(entry.buffer);
        } else {
            deferred_free.items[kept] = entry;
            kept = kept + 1;
        }
    }
    deferred_free.shrinkRetainingCapacity(kept);
}

pub fn tick_frame() void {
    release_deferred();
}

pub fn uniform_buffer_alignment() u32 {
    return @intCast(limits.minUniformBufferOffsetAlignment);
}

pub fn storage_buffer_alignment() u32 {
    return @intCast(limits.minStorageBufferOffsetAlignment);
}

fn staging_from(ring: *HostBuffer, used: *u64, size: u64) cache.Staging {
    const aligned = (used.* + 255) & ~@as(u64, 255);
    if (aligned + size > ring.size) {
        finish();
        if (size > ring.size) {
            @panic("buffer staging size error");
        }
        return staging_from(ring, used, size);
    }
    used.* = aligned + size;
    return .{ .handle = @intFromPtr(ring), .offset = aligned, .mapped = ring.mapped.? + aligned, .size = size };
}

pub fn upload_staging(size: u64) cache.Staging {
    init();
    return staging_from(upload_ring, &upload_used, size);
}

pub fn download_staging(size: u64, deferred: bool) cache.Staging {
    init();
    if (deferred) {
        const dedicated = make(size, vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT, true);
        return .{ .handle = @intFromPtr(dedicated), .offset = 0, .mapped = dedicated.mapped.?, .size = size };
    }
    return staging_from(download_ring, &download_used, size);
}

pub fn free_deferred_staging(staging: cache.Staging) void {
    if (deferred_free.append(allocator(), .{ .buffer = @ptrFromInt(staging.handle), .tick = vk.submit_count })) |_| {} else |_| @panic("buffer runtime allocation error");
}

pub fn pre_copy_barrier() void {
    vk.begin();
    memory_barrier();
}

pub fn post_copy_barrier() void {
    vk.begin();
    memory_barrier();
}

pub fn copy_buffer(dst: usize, src: usize, copies: []const cache.BufferCopy) void {
    var chunk: [128]vulkan.VkBufferCopy = undefined;
    var done: usize = 0;
    const dst_buffer: *HostBuffer = @ptrFromInt(dst);
    const src_buffer: *HostBuffer = @ptrFromInt(src);
    for (0..copies.len / chunk.len + 1) |_| {
        if (done >= copies.len) {
            break;
        }
        const count = @min(chunk.len, copies.len - done);
        for (0..count) |i| {
            const copy = copies[done + i];
            chunk[i] = .{ .srcOffset = copy.src_offset, .dstOffset = copy.dst_offset, .size = copy.size };
        }
        vk.begin();
        vk.f.cmd_copy_buffer.?(vk.cmd, src_buffer.handle, dst_buffer.handle, @intCast(count), &chunk);
        done = done + count;
    }
    memory_barrier();
}

pub fn clear_buffer(handle: usize, offset: u64, size: u64, value: u32) void {
    const buffer: *HostBuffer = @ptrFromInt(handle);
    vk.begin();
    vk.f.cmd_fill_buffer.?(vk.cmd, buffer.handle, offset, size, value);
    memory_barrier();
}

pub fn begin_draw() void {
    init();
    uniform_count = @splat(0);
    storage_count = @splat(0);
    vertex_mask = 0;
    if (stream_used + DRAW_RESERVE > stream_ring.size or upload_used + DRAW_RESERVE > upload_ring.size or scratch_used + DRAW_RESERVE > scratch.size) {
        finish();
    }
}

pub fn begin_stage(stage: usize) void {
    current_stage = stage;
}

pub fn bind_index_buffer(state: cache.IndexState, handle: usize, offset: u32, size: u32) void {
    _ = size;
    const found: *HostBuffer = @ptrFromInt(handle);
    var buffer = found.handle;
    var buffer_offset: u64 = offset;
    var index_type: vulkan.VkIndexType = if (state.format == 2) vulkan.VK_INDEX_TYPE_UINT32 else vulkan.VK_INDEX_TYPE_UINT16;
    if (state.topology == cache.BufferCache.QUADS or state.topology == cache.BufferCache.QUAD_STRIP) {
        index_type = vulkan.VK_INDEX_TYPE_UINT32;
        buffer_offset = assemble_quads(state.format, state.count, base_vertex, buffer, buffer_offset, state.topology == cache.BufferCache.QUAD_STRIP);
        buffer = scratch.handle;
    } else if (state.format == 0) {
        buffer_offset = assemble_uint8(state.count, buffer, buffer_offset);
        buffer = scratch.handle;
    }
    index = .{ .buffer = buffer, .offset = buffer_offset, .index_type = index_type };
}

pub fn bind_quad_index_buffer(topology: u32, first: u32, count: u32) void {
    if (count == 0) {
        index = .{ .buffer = null_buffer.handle, .offset = 0, .index_type = vulkan.VK_INDEX_TYPE_UINT32 };
        return;
    }
    const lut = if (topology == cache.BufferCache.QUADS) &quad_array_lut else &quad_strip_lut;
    lut.update(first + count);
    lut.bind(first);
}

pub fn bind_vertex_buffers(bindings: *const cache.HostBindings) void {
    for (0..bindings.count) |k| {
        const slot = bindings.min_index + @as(u32, @intCast(k));
        const found: *HostBuffer = @ptrFromInt(bindings.buffers[k]);
        vertex_buffers[slot] = .{ .buffer = found.handle, .offset = bindings.offsets[k], .size = bindings.sizes[k] };
        vertex_mask = vertex_mask | (@as(u32, 1) << @intCast(slot));
    }
}

pub fn bind_mapped_uniform_buffer(stage: u32, binding_index: u32, size: u32) []u8 {
    _ = binding_index;
    const alignment: u64 = @max(limits.minUniformBufferOffsetAlignment, 16);
    const aligned = (stream_used + alignment - 1) / alignment * alignment;
    const padded: u64 = @max((@as(u64, size) + 15) & ~@as(u64, 15), 16);
    stream_used = aligned + padded;
    const slot = uniform_count[stage];
    uniforms[stage][slot] = .{ .buffer = stream_ring.handle, .offset = aligned, .size = padded };
    uniform_count[stage] = slot + 1;
    return (stream_ring.mapped.? + aligned)[0..padded];
}

pub fn bind_uniform_buffer(handle: usize, offset: u32, size: u32) void {
    const found: *HostBuffer = @ptrFromInt(handle);
    const stage = current_stage;
    const slot = uniform_count[stage];
    const range = @min(@as(u64, size), @as(u64, limits.maxUniformBufferRange));
    uniforms[stage][slot] = .{ .buffer = found.handle, .offset = offset, .size = @max(range, 16) };
    uniform_count[stage] = slot + 1;
}

pub fn bind_storage_buffer(handle: usize, offset: u32, size: u32, is_written: bool) void {
    _ = is_written;
    const found: *HostBuffer = @ptrFromInt(handle);
    const stage = current_stage;
    const slot = storage_count[stage];
    storages[stage][slot] = .{ .buffer = found.handle, .offset = offset, .size = @max(size, 16) };
    storage_count[stage] = slot + 1;
}

pub fn bind_texture_buffer(handle: usize, offset: u32, size: u32, format: u32) void {
    _ = handle;
    _ = offset;
    _ = size;
    _ = format;
}

pub fn record_geometry(indexed: bool, required_streams: u32) void {
    if (indexed) {
        vk.f.cmd_bind_index_buffer.?(vk.cmd, index.buffer, index.offset, index.index_type);
    }
    var mask = vertex_mask | required_streams;
    for (0..cache.NUM_VERTEX_BUFFERS) |_| {
        if (mask == 0) {
            break;
        }
        const slot: u32 = @ctz(mask);
        mask = mask & (mask - 1);
        var handle = null_buffer.handle;
        var offset: u64 = 0;
        if (((vertex_mask >> @intCast(slot)) & 1) != 0) {
            handle = vertex_buffers[slot].buffer;
            offset = vertex_buffers[slot].offset;
        }
        vk.f.cmd_bind_vertex_buffers.?(vk.cmd, slot, 1, &handle, &offset);
    }
}

test "analyze" {
    std.testing.refAllDecls(@This());
}
