// Port of renderer_vulkan/blit_image.cpp (BlitImageHelper): full screen triangle passes that blit, convert between
// color and depth formats and clear. The host shaders are Eden's own GLSL compiled to SPIR-V (host_shaders/*.spv,
// glslangValidator -V --target-env spirv1.3 -DUseUniformBlock=1). Pipelines use dynamic rendering instead of render passes.
// Images live in GENERAL, so every pass is bracketed by memory barriers.
const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const surface = @import("vc_surface.zig");
const types = @import("vc_types.zig");
const dev = @import("vc_device_formats.zig");

const PixelFormat = surface.PixelFormat;

// VK_EXT_shader_stencil_export is not enabled on the device yet: shaders that write the stencil reference are skipped,
// and TextureCacheRuntime::ShouldReinterpret sends depth/stencil copies through ReinterpretImage.
pub const stencil_export_supported = false;

fn spirv(comptime path: []const u8) []const u32 {
    const holder = struct {
        const data align(4) = @embedFile(path).*;
    };
    return std.mem.bytesAsSlice(u32, &holder.data);
}

const Frag = enum {
    blit_color,
    blit_depth,
    blit_depth_stencil,
    convert_depth_to_float,
    convert_float_to_depth,
    convert_abgr8_to_d24s8,
    convert_abgr8_to_d32f,
    convert_d32f_to_abgr8,
    convert_d24s8_to_abgr8,
    convert_s8d24_to_abgr8,
    clear_color,
    clear_stencil,
};

const frag_words = [_][]const u32{
    spirv("host_shaders/blit_color_float_frag.spv"),
    spirv("host_shaders/blit_depth_frag.spv"),
    spirv("host_shaders/vulkan_blit_depth_stencil_frag.spv"),
    spirv("host_shaders/convert_depth_to_float_frag.spv"),
    spirv("host_shaders/convert_float_to_depth_frag.spv"),
    spirv("host_shaders/convert_abgr8_to_d24s8_frag.spv"),
    spirv("host_shaders/convert_abgr8_to_d32f_frag.spv"),
    spirv("host_shaders/convert_d32f_to_abgr8_frag.spv"),
    spirv("host_shaders/convert_d24s8_to_abgr8_frag.spv"),
    spirv("host_shaders/convert_s8d24_to_abgr8_frag.spv"),
    spirv("host_shaders/vulkan_color_clear_frag.spv"),
    spirv("host_shaders/vulkan_depthstencil_clear_frag.spv"),
};

const Layout = enum { one_texture, two_textures, clear };
const DepthState = enum { none, depth_stencil, depth_only, clear_depth_stencil };
const BlendState = enum { empty, generic, clear };

const Spec = struct {
    frag: Frag,
    layout: Layout,
    depth: DepthState,
    blend: BlendState,
    color_format: vulkan.VkFormat = 0,
    depth_format: vulkan.VkFormat = 0,
    stencil_format: vulkan.VkFormat = 0,
    vertex_clear: bool = false,
    stencil_mask: u32 = 0,
    stencil_compare_mask: u32 = 0,
    stencil_ref: u32 = 0,
    depth_clear: bool = false,

    fn key(self: Spec) u64 {
        var hash: u64 = 0xCBF29CE484222325;
        const values = [_]u64{ @backingInt(self.frag), @backingInt(self.layout), @backingInt(self.depth), @backingInt(self.blend), self.color_format, self.depth_format, self.stencil_format, @intFromBool(self.vertex_clear), self.stencil_mask, self.stencil_compare_mask, self.stencil_ref, @intFromBool(self.depth_clear) };
        for (values) |value| {
            hash = (hash ^ value) *% 0x100000001B3;
        }
        return hash;
    }
};

pub const Target = struct {
    view: vulkan.VkImageView,
    is_color: bool,
    has_stencil: bool = false,
    format: vulkan.VkFormat,
    width: u32,
    height: u32,
};

pub const Region2D = struct { x0: i32 = 0, y0: i32 = 0, x1: i32 = 0, y1: i32 = 0 };

const PIPELINES = 64;
const POOL_SETS = 2048;

var ready = false;
var one_layout: vulkan.VkDescriptorSetLayout = null;
var two_layout: vulkan.VkDescriptorSetLayout = null;
var one_pipeline_layout: vulkan.VkPipelineLayout = null;
var two_pipeline_layout: vulkan.VkPipelineLayout = null;
var clear_pipeline_layout: vulkan.VkPipelineLayout = null;
var pool: vulkan.VkDescriptorPool = null;
var pool_used: u32 = 0;
var full_screen_vert: vulkan.VkShaderModule = null;
var clear_vert: vulkan.VkShaderModule = null;
var frag_modules: [frag_words.len]vulkan.VkShaderModule = @splat(null);
var linear_sampler: vulkan.VkSampler = null;
var nearest_sampler: vulkan.VkSampler = null;
var pipeline_keys: [PIPELINES]u64 = @splat(0);
var pipeline_handles: [PIPELINES]vulkan.VkPipeline = @splat(null);
var pipeline_count: usize = 0;

const TEMP_VIEWS = 256;
var temp_views: [TEMP_VIEWS]vulkan.VkImageView = @splat(null);
var temp_count: usize = 0;

fn make_set_layout(count: u32) vulkan.VkDescriptorSetLayout {
    var bindings: [2]vulkan.VkDescriptorSetLayoutBinding = undefined;
    for (0..count) |i| {
        bindings[i] = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
        bindings[i].binding = @intCast(i);
        bindings[i].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        bindings[i].descriptorCount = 1;
        bindings[i].stageFlags = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;
    }
    var info = std.mem.zeroes(vulkan.VkDescriptorSetLayoutCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    info.bindingCount = count;
    info.pBindings = &bindings;
    var layout: vulkan.VkDescriptorSetLayout = null;
    vk.check(vk.f.create_descriptor_set_layout.?(vk.device, &info, null, &layout), "Vulkan blit set layout error");
    return layout;
}

fn make_pipeline_layout(set_layout: ?vulkan.VkDescriptorSetLayout, stage: u32) vulkan.VkPipelineLayout {
    var range: vulkan.VkPushConstantRange = .{ .stageFlags = stage, .offset = 0, .size = 16 };
    var info = std.mem.zeroes(vulkan.VkPipelineLayoutCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    var set = set_layout;
    if (set != null) {
        info.setLayoutCount = 1;
        info.pSetLayouts = &set.?;
    }
    info.pushConstantRangeCount = 1;
    info.pPushConstantRanges = &range;
    var layout: vulkan.VkPipelineLayout = null;
    vk.check(vk.f.create_pipeline_layout.?(vk.device, &info, null, &layout), "Vulkan blit pipeline layout error");
    return layout;
}

fn make_sampler(filter: vulkan.VkFilter) vulkan.VkSampler {
    var info = std.mem.zeroes(vulkan.VkSamplerCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
    info.magFilter = filter;
    info.minFilter = filter;
    info.mipmapMode = vulkan.VK_SAMPLER_MIPMAP_MODE_NEAREST;
    info.addressModeU = vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
    info.addressModeV = vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
    info.addressModeW = vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
    info.compareOp = vulkan.VK_COMPARE_OP_NEVER;
    info.borderColor = vulkan.VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE;
    info.unnormalizedCoordinates = vulkan.VK_TRUE;
    var sampler: vulkan.VkSampler = null;
    vk.check(vk.f.create_sampler.?(vk.device, &info, null, &sampler), "Vulkan blit sampler error");
    return sampler;
}

fn init() void {
    if (ready) {
        return;
    }
    one_layout = make_set_layout(1);
    two_layout = make_set_layout(2);
    one_pipeline_layout = make_pipeline_layout(one_layout, vulkan.VK_SHADER_STAGE_VERTEX_BIT);
    two_pipeline_layout = make_pipeline_layout(two_layout, vulkan.VK_SHADER_STAGE_VERTEX_BIT);
    clear_pipeline_layout = make_pipeline_layout(null, vulkan.VK_SHADER_STAGE_FRAGMENT_BIT);
    full_screen_vert = vk.create_shader_module(spirv("host_shaders/full_screen_triangle_vert.spv"));
    clear_vert = vk.create_shader_module(spirv("host_shaders/vulkan_color_clear_vert.spv"));
    linear_sampler = make_sampler(vulkan.VK_FILTER_LINEAR);
    nearest_sampler = make_sampler(vulkan.VK_FILTER_NEAREST);
    var size: vulkan.VkDescriptorPoolSize = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = POOL_SETS * 2 };
    var info = std.mem.zeroes(vulkan.VkDescriptorPoolCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    info.maxSets = POOL_SETS;
    info.poolSizeCount = 1;
    info.pPoolSizes = &size;
    vk.check(vk.f.create_descriptor_pool.?(vk.device, &info, null, &pool), "Vulkan blit descriptor pool error");
    ready = true;
}

fn frag_module(frag: Frag) vulkan.VkShaderModule {
    const index = @backingInt(frag);
    if (frag_modules[index] == null) {
        frag_modules[index] = vk.create_shader_module(frag_words[index]);
    }
    return frag_modules[index];
}

fn depth_stencil_state(kind: DepthState, spec: Spec) vulkan.VkPipelineDepthStencilStateCreateInfo {
    var state = std.mem.zeroes(vulkan.VkPipelineDepthStencilStateCreateInfo);
    state.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO;
    state.depthTestEnable = vulkan.VK_TRUE;
    state.depthWriteEnable = vulkan.VK_TRUE;
    state.depthCompareOp = vulkan.VK_COMPARE_OP_ALWAYS;
    if (kind == .depth_only) {
        return state;
    }
    var stencil: vulkan.VkStencilOpState = .{ .failOp = vulkan.VK_STENCIL_OP_REPLACE, .passOp = vulkan.VK_STENCIL_OP_REPLACE, .depthFailOp = vulkan.VK_STENCIL_OP_KEEP, .compareOp = vulkan.VK_COMPARE_OP_ALWAYS, .compareMask = 0, .writeMask = 0xFFFFFFFF, .reference = 0 };
    if (kind == .clear_depth_stencil) {
        stencil = .{ .failOp = vulkan.VK_STENCIL_OP_KEEP, .passOp = vulkan.VK_STENCIL_OP_REPLACE, .depthFailOp = vulkan.VK_STENCIL_OP_KEEP, .compareOp = vulkan.VK_COMPARE_OP_ALWAYS, .compareMask = spec.stencil_compare_mask, .writeMask = spec.stencil_mask, .reference = spec.stencil_ref };
        state.depthTestEnable = if (spec.depth_clear) vulkan.VK_TRUE else vulkan.VK_FALSE;
        state.depthWriteEnable = state.depthTestEnable;
    }
    state.stencilTestEnable = vulkan.VK_TRUE;
    state.front = stencil;
    state.back = stencil;
    return state;
}

// FindOrEmplace*Pipeline of blit_image.cpp.
fn pipeline_for(spec: Spec) vulkan.VkPipeline {
    init();
    const key = spec.key();
    for (0..pipeline_count) |i| {
        if (pipeline_keys[i] == key) {
            return pipeline_handles[i];
        }
    }
    if (pipeline_count == PIPELINES) {
        @panic("blit pipeline cache error");
    }
    var stages: [2]vulkan.VkPipelineShaderStageCreateInfo = undefined;
    stages[0] = std.mem.zeroes(vulkan.VkPipelineShaderStageCreateInfo);
    stages[0].sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = vulkan.VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = if (spec.vertex_clear) clear_vert else full_screen_vert;
    stages[0].pName = "main";
    stages[1] = stages[0];
    stages[1].stage = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = frag_module(spec.frag);

    var vertex_input = std.mem.zeroes(vulkan.VkPipelineVertexInputStateCreateInfo);
    vertex_input.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
    var assembly = std.mem.zeroes(vulkan.VkPipelineInputAssemblyStateCreateInfo);
    assembly.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    assembly.topology = vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    var viewport = std.mem.zeroes(vulkan.VkPipelineViewportStateCreateInfo);
    viewport.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    viewport.viewportCount = 1;
    viewport.scissorCount = 1;
    var raster = std.mem.zeroes(vulkan.VkPipelineRasterizationStateCreateInfo);
    raster.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    raster.polygonMode = vulkan.VK_POLYGON_MODE_FILL;
    raster.cullMode = vulkan.VK_CULL_MODE_BACK_BIT;
    raster.frontFace = vulkan.VK_FRONT_FACE_CLOCKWISE;
    raster.lineWidth = 1.0;
    var multisample = std.mem.zeroes(vulkan.VkPipelineMultisampleStateCreateInfo);
    multisample.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    multisample.rasterizationSamples = vulkan.VK_SAMPLE_COUNT_1_BIT;
    var depth_state = depth_stencil_state(spec.depth, spec);
    var attachment = std.mem.zeroes(vulkan.VkPipelineColorBlendAttachmentState);
    attachment.colorWriteMask = vulkan.VK_COLOR_COMPONENT_R_BIT | vulkan.VK_COLOR_COMPONENT_G_BIT | vulkan.VK_COLOR_COMPONENT_B_BIT | vulkan.VK_COLOR_COMPONENT_A_BIT;
    if (spec.blend == .clear) {
        attachment.blendEnable = vulkan.VK_TRUE;
        attachment.srcColorBlendFactor = vulkan.VK_BLEND_FACTOR_CONSTANT_COLOR;
        attachment.dstColorBlendFactor = vulkan.VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_COLOR;
        attachment.srcAlphaBlendFactor = vulkan.VK_BLEND_FACTOR_CONSTANT_ALPHA;
        attachment.dstAlphaBlendFactor = vulkan.VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA;
    }
    var blend = std.mem.zeroes(vulkan.VkPipelineColorBlendStateCreateInfo);
    blend.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    blend.logicOp = vulkan.VK_LOGIC_OP_CLEAR;
    if (spec.blend != .empty) {
        blend.attachmentCount = 1;
        blend.pAttachments = &attachment;
    }
    const dynamic_states = [3]vulkan.VkDynamicState{ vulkan.VK_DYNAMIC_STATE_VIEWPORT, vulkan.VK_DYNAMIC_STATE_SCISSOR, vulkan.VK_DYNAMIC_STATE_BLEND_CONSTANTS };
    var dynamic = std.mem.zeroes(vulkan.VkPipelineDynamicStateCreateInfo);
    dynamic.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dynamic.dynamicStateCount = 3;
    dynamic.pDynamicStates = &dynamic_states;
    var color_format = spec.color_format;
    var rendering = std.mem.zeroes(vulkan.VkPipelineRenderingCreateInfo);
    rendering.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO;
    if (spec.blend != .empty) {
        rendering.colorAttachmentCount = 1;
        rendering.pColorAttachmentFormats = &color_format;
    }
    rendering.depthAttachmentFormat = spec.depth_format;
    rendering.stencilAttachmentFormat = spec.stencil_format;
    var create = std.mem.zeroes(vulkan.VkGraphicsPipelineCreateInfo);
    create.sType = vulkan.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    create.pNext = &rendering;
    create.stageCount = 2;
    create.pStages = &stages;
    create.pVertexInputState = &vertex_input;
    create.pInputAssemblyState = &assembly;
    create.pViewportState = &viewport;
    create.pRasterizationState = &raster;
    create.pMultisampleState = &multisample;
    if (spec.depth != .none) {
        create.pDepthStencilState = &depth_state;
    }
    create.pColorBlendState = &blend;
    create.pDynamicState = &dynamic;
    create.layout = switch (spec.layout) {
        .one_texture => one_pipeline_layout,
        .two_textures => two_pipeline_layout,
        .clear => clear_pipeline_layout,
    };
    var pipeline: vulkan.VkPipeline = null;
    vk.check(vk.f.create_graphics_pipelines.?(vk.device, null, 1, &create, null, &pipeline), "Vulkan blit pipeline error");
    pipeline_keys[pipeline_count] = key;
    pipeline_handles[pipeline_count] = pipeline;
    pipeline_count += 1;
    return pipeline;
}

pub fn release_temporaries() void {
    for (temp_views[0..temp_count]) |view| {
        vk.f.destroy_image_view.?(vk.device, view, null);
    }
    temp_count = 0;
    if (ready and pool_used != 0) {
        vk.check(vk.f.reset_descriptor_pool.?(vk.device, pool, 0), "Vulkan blit descriptor reset error");
        pool_used = 0;
    }
}

// Views created for a pass live until the next finish.
fn temporary_view(image: vulkan.VkImage, format: vulkan.VkFormat, aspect: u32, level: u32, layer: u32) vulkan.VkImageView {
    if (temp_count == TEMP_VIEWS) {
        vk.submit();
        vk.wait_all();
        release_temporaries();
    }
    var create = std.mem.zeroes(vulkan.VkImageViewCreateInfo);
    create.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    create.image = image;
    create.viewType = vulkan.VK_IMAGE_VIEW_TYPE_2D;
    create.format = format;
    create.subresourceRange = .{ .aspectMask = aspect, .baseMipLevel = level, .levelCount = 1, .baseArrayLayer = layer, .layerCount = 1 };
    var view: vulkan.VkImageView = null;
    vk.check(vk.f.create_image_view.?(vk.device, &create, null, &view), "Vulkan blit view error");
    temp_views[temp_count] = view;
    temp_count += 1;
    return view;
}

fn allocate_set(layout: vulkan.VkDescriptorSetLayout) vulkan.VkDescriptorSet {
    if (pool_used == POOL_SETS) {
        vk.submit();
        vk.wait_all();
        release_temporaries();
    }
    var set_layout = layout;
    var info = std.mem.zeroes(vulkan.VkDescriptorSetAllocateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    info.descriptorPool = pool;
    info.descriptorSetCount = 1;
    info.pSetLayouts = &set_layout;
    var set: vulkan.VkDescriptorSet = null;
    vk.check(vk.f.allocate_descriptor_sets.?(vk.device, &info, &set), "Vulkan blit descriptor error");
    pool_used += 1;
    return set;
}

fn update_set(set: vulkan.VkDescriptorSet, sampler: vulkan.VkSampler, views: []const vulkan.VkImageView) void {
    var image_infos: [2]vulkan.VkDescriptorImageInfo = undefined;
    var writes: [2]vulkan.VkWriteDescriptorSet = undefined;
    for (views, 0..) |view, i| {
        image_infos[i] = .{ .sampler = sampler, .imageView = view, .imageLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL };
        writes[i] = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
        writes[i].sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        writes[i].dstSet = set;
        writes[i].dstBinding = @intCast(i);
        writes[i].descriptorCount = 1;
        writes[i].descriptorType = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        writes[i].pImageInfo = &image_infos[i];
    }
    vk.f.update_descriptor_sets.?(vk.device, @intCast(views.len), &writes, 0, null);
}

fn memory_barrier() void {
    var barrier = std.mem.zeroes(vulkan.VkMemoryBarrier);
    barrier.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_BARRIER;
    barrier.srcAccessMask = vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    barrier.dstAccessMask = vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    vk.f.cmd_pipeline_barrier.?(vk.cmd, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &barrier, 0, null, 0, null);
}

fn begin_rendering(target: Target) void {
    var attachment = std.mem.zeroes(vulkan.VkRenderingAttachmentInfo);
    attachment.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO;
    attachment.imageView = target.view;
    attachment.imageLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL;
    attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_LOAD;
    attachment.storeOp = vulkan.VK_ATTACHMENT_STORE_OP_STORE;
    var info = std.mem.zeroes(vulkan.VkRenderingInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_INFO;
    info.renderArea = .{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = target.width, .height = target.height } };
    info.layerCount = 1;
    if (target.is_color) {
        info.colorAttachmentCount = 1;
        info.pColorAttachments = &attachment;
    } else {
        info.pDepthAttachment = &attachment;
        if (target.has_stencil) {
            info.pStencilAttachment = &attachment;
        }
    }
    vk.f.cmd_begin_rendering.?(vk.cmd, &info);
}

fn bind_blit_state(dst: Region2D) void {
    const x = @min(dst.x0, dst.x1);
    const y = @min(dst.y0, dst.y1);
    const width: u32 = @intCast(@abs(dst.x1 - dst.x0));
    const height: u32 = @intCast(@abs(dst.y1 - dst.y0));
    var viewport: vulkan.VkViewport = .{ .x = @floatFromInt(x), .y = @floatFromInt(y), .width = @floatFromInt(width), .height = @floatFromInt(height), .minDepth = 0.0, .maxDepth = 1.0 };
    const scissor: vulkan.VkRect2D = .{ .offset = .{ .x = x, .y = y }, .extent = .{ .width = width, .height = height } };
    vk.f.cmd_set_viewport.?(vk.cmd, 0, 1, &viewport);
    vk.f.cmd_set_scissor.?(vk.cmd, 0, 1, &scissor);
}

fn target_spec(target: Target, frag: Frag, layout: Layout, depth: DepthState, blend: BlendState) Spec {
    var spec: Spec = .{ .frag = frag, .layout = layout, .depth = depth, .blend = blend };
    if (target.is_color) {
        spec.color_format = target.format;
    } else {
        spec.depth_format = target.format;
        if (target.has_stencil) {
            spec.stencil_format = target.format;
        }
    }
    return spec;
}

// Convert/ConvertDepthStencil/BlitImpl: one texture (or depth and stencil) sampled into the target by a full screen triangle.
fn textured_pass(target: Target, spec: Spec, sampler: vulkan.VkSampler, views: []const vulkan.VkImageView, dst: Region2D, scale: [2]f32, offset: [2]f32) void {
    init();
    const pipeline = pipeline_for(spec);
    const layout = if (views.len == 2) two_pipeline_layout else one_pipeline_layout;
    const set = allocate_set(if (views.len == 2) two_layout else one_layout);
    update_set(set, sampler, views);
    vk.begin();
    memory_barrier();
    begin_rendering(target);
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    var set_copy = set;
    vk.f.cmd_bind_descriptor_sets.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, 1, &set_copy, 0, null);
    bind_blit_state(dst);
    const push = [4]f32{ scale[0], scale[1], offset[0], offset[1] };
    vk.f.cmd_push_constants.?(vk.cmd, layout, vulkan.VK_SHADER_STAGE_VERTEX_BIT, 0, 16, &push);
    vk.f.cmd_draw.?(vk.cmd, 3, 1, 0, 0);
    vk.f.cmd_end_rendering.?(vk.cmd);
    memory_barrier();
}

// BlitImageHelper::BlitColor (src region in texels, the sampler uses unnormalized coordinates).
pub fn blit_color(target: Target, src_view: vulkan.VkImageView, dst: Region2D, src: Region2D, linear: bool) void {
    init();
    const spec = target_spec(target, .blit_color, .one_texture, .none, .generic);
    const scale = [2]f32{ @floatFromInt(src.x1 - src.x0), @floatFromInt(src.y1 - src.y0) };
    const offset = [2]f32{ @floatFromInt(src.x0), @floatFromInt(src.y0) };
    textured_pass(target, spec, if (linear) linear_sampler else nearest_sampler, &.{src_view}, dst, scale, offset);
}

// BlitImageHelper::BlitDepth.
pub fn blit_depth(target: Target, src_depth: vulkan.VkImageView, dst: Region2D, src: Region2D) void {
    init();
    const spec = target_spec(target, .blit_depth, .one_texture, .depth_only, .empty);
    const scale = [2]f32{ @floatFromInt(src.x1 - src.x0), @floatFromInt(src.y1 - src.y0) };
    const offset = [2]f32{ @floatFromInt(src.x0), @floatFromInt(src.y0) };
    textured_pass(target, spec, nearest_sampler, &.{src_depth}, dst, scale, offset);
}

// BlitImageHelper::ClearColor: the blend constants select the written channels.
pub fn clear_color(target: Target, color_mask: u32, color: [4]f32, dst: Region2D) void {
    init();
    var spec = target_spec(target, .clear_color, .clear, .depth_only, .clear);
    spec.vertex_clear = true;
    const pipeline = pipeline_for(spec);
    vk.begin();
    memory_barrier();
    begin_rendering(target);
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    const blend_color = [4]f32{ if (color_mask & 1 != 0) 1.0 else 0.0, if (color_mask & 2 != 0) 1.0 else 0.0, if (color_mask & 4 != 0) 1.0 else 0.0, if (color_mask & 8 != 0) 1.0 else 0.0 };
    vk.f.cmd_set_blend_constants.?(vk.cmd, &blend_color);
    bind_blit_state(dst);
    vk.f.cmd_push_constants.?(vk.cmd, clear_pipeline_layout, vulkan.VK_SHADER_STAGE_FRAGMENT_BIT, 0, 16, &color);
    vk.f.cmd_draw.?(vk.cmd, 3, 1, 0, 0);
    vk.f.cmd_end_rendering.?(vk.cmd);
    memory_barrier();
}

// BlitImageHelper::ClearDepthStencil.
pub fn clear_depth_stencil(target: Target, depth_clear: bool, clear_depth: f32, stencil_mask: u32, stencil_ref: u32, stencil_compare_mask: u32, dst: Region2D) void {
    init();
    var spec = target_spec(target, .clear_stencil, .clear, .clear_depth_stencil, .empty);
    spec.vertex_clear = true;
    spec.depth_clear = depth_clear;
    spec.stencil_mask = stencil_mask;
    spec.stencil_ref = stencil_ref;
    spec.stencil_compare_mask = stencil_compare_mask;
    const pipeline = pipeline_for(spec);
    vk.begin();
    memory_barrier();
    begin_rendering(target);
    const blend_constants = [4]f32{ 0, 0, 0, 0 };
    vk.f.cmd_set_blend_constants.?(vk.cmd, &blend_constants);
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    bind_blit_state(dst);
    vk.f.cmd_push_constants.?(vk.cmd, clear_pipeline_layout, vulkan.VK_SHADER_STAGE_FRAGMENT_BIT, 0, 4, &clear_depth);
    vk.f.cmd_draw.?(vk.cmd, 3, 1, 0, 0);
    vk.f.cmd_end_rendering.?(vk.cmd);
    memory_barrier();
}

fn is_abgr8(format: PixelFormat) bool {
    return format == .A8B8G8R8_UNORM or format == .B8G8R8A8_UNORM or format == .A8B8G8R8_SRGB or format == .B8G8R8A8_SRGB;
}

const Conversion = enum { none, depth_to_color, color_to_depth, abgr8_to_d24s8, abgr8_to_d32f, d32f_to_abgr8, d24s8_to_abgr8, s8d24_to_abgr8 };

// TextureCacheRuntime::ConvertImage: picks the converter from the destination and source formats.
fn conversion_for(dst: PixelFormat, src: PixelFormat) Conversion {
    switch (dst) {
        .R16_UNORM => if (src == .D16_UNORM) return .depth_to_color,
        .A8B8G8R8_SRGB, .B8G8R8A8_SRGB, .B8G8R8A8_UNORM => if (src == .D32_FLOAT) return .d32f_to_abgr8,
        .A8B8G8R8_UNORM => {
            if (src == .S8_UINT_D24_UNORM) return .d24s8_to_abgr8;
            if (src == .D24_UNORM_S8_UINT) return .s8d24_to_abgr8;
            if (src == .D32_FLOAT) return .d32f_to_abgr8;
        },
        .R32_FLOAT => if (src == .D32_FLOAT) return .depth_to_color,
        .D16_UNORM => if (src == .R16_UNORM) return .color_to_depth,
        .S8_UINT_D24_UNORM => if (src == .A8B8G8R8_UNORM or src == .B8G8R8A8_UNORM) return .abgr8_to_d24s8,
        .D32_FLOAT => {
            if (is_abgr8(src)) return .abgr8_to_d32f;
            if (src == .R32_FLOAT) return .color_to_depth;
        },
        .D24_UNORM_S8_UINT => if (is_abgr8(src)) return .abgr8_to_d24s8,
        else => {},
    }
    return .none;
}

pub const HostImageView = struct { image: vulkan.VkImage, pixel_format: PixelFormat, aspect_mask: u32 };

// TextureCache::CopyImage for different surface types, one copy: renders `src` into `dst` through a converting shader.
pub fn convert_image(dst: anytype, src: anytype, copy: types.ImageCopy) void {
    init();
    var dst_format = dst.pixel_format;
    // A depth/stencil source into a 4 byte color destination is viewed as ABGR8.
    if (surface.get_format_type(src.pixel_format) == .depth_stencil and surface.get_format_type(dst_format) == .color_texture and surface.bytes_per_block(dst_format) == 4) {
        dst_format = .A8B8G8R8_UNORM;
    }
    const conversion = conversion_for(dst_format, src.pixel_format);
    const dst_aspect: u32 = dst.aspect_mask;
    const src_aspect: u32 = src.aspect_mask;
    const dst_vk_format = dev.surface_format(.optimal, true, dst_format).format;
    const src_vk_format = dev.surface_format(.optimal, true, src.pixel_format).format;
    const width = copy.extent.width;
    const height = copy.extent.height;
    const dst_view = temporary_view(dst.handle, dst_vk_format, dst_aspect, @intCast(copy.dst_subresource.base_level), @intCast(copy.dst_subresource.base_layer));
    const target_is_color = surface.get_format_type(dst_format) == .color_texture;
    const target: Target = .{ .view = dst_view, .is_color = target_is_color, .has_stencil = (dst_aspect & vulkan.VK_IMAGE_ASPECT_STENCIL_BIT) != 0, .format = dst_vk_format, .width = width, .height = height };
    const region: Region2D = .{ .x0 = 0, .y0 = 0, .x1 = @intCast(width), .y1 = @intCast(height) };
    const scale = [2]f32{ @floatFromInt(width), @floatFromInt(height) };
    const level: u32 = @intCast(copy.src_subresource.base_level);
    const layer: u32 = @intCast(copy.src_subresource.base_layer);
    switch (conversion) {
        .depth_to_color, .color_to_depth => {
            const src_view = temporary_view(src.handle, src_vk_format, src_aspect, level, layer);
            const frag: Frag = if (conversion == .depth_to_color) .convert_depth_to_float else .convert_float_to_depth;
            const spec = target_spec(target, frag, .one_texture, if (target_is_color) .none else .depth_stencil, if (target_is_color) .generic else .empty);
            textured_pass(target, spec, nearest_sampler, &.{src_view}, region, scale, .{ 0, 0 });
        },
        .abgr8_to_d32f, .abgr8_to_d24s8 => {
            if (conversion == .abgr8_to_d24s8 and !stencil_export_supported) {
                return;
            }
            const src_view = temporary_view(src.handle, src_vk_format, src_aspect, level, layer);
            const frag: Frag = if (conversion == .abgr8_to_d32f) .convert_abgr8_to_d32f else .convert_abgr8_to_d24s8;
            const spec = target_spec(target, frag, .one_texture, .depth_stencil, .empty);
            textured_pass(target, spec, nearest_sampler, &.{src_view}, region, scale, .{ 0, 0 });
        },
        .d32f_to_abgr8, .d24s8_to_abgr8, .s8d24_to_abgr8 => {
            const depth_view = temporary_view(src.handle, src_vk_format, vulkan.VK_IMAGE_ASPECT_DEPTH_BIT, level, layer);
            const frag: Frag = switch (conversion) {
                .d32f_to_abgr8 => .convert_d32f_to_abgr8,
                .d24s8_to_abgr8 => .convert_d24s8_to_abgr8,
                else => .convert_s8d24_to_abgr8,
            };
            if (conversion == .d32f_to_abgr8) {
                const spec = target_spec(target, frag, .one_texture, .none, .generic);
                textured_pass(target, spec, nearest_sampler, &.{depth_view}, region, scale, .{ 0, 0 });
            } else {
                const stencil_view = temporary_view(src.handle, src_vk_format, vulkan.VK_IMAGE_ASPECT_STENCIL_BIT, level, layer);
                const spec = target_spec(target, frag, .two_textures, .none, .generic);
                textured_pass(target, spec, nearest_sampler, &.{ depth_view, stencil_view }, region, scale, .{ 0, 0 });
            }
        },
        .none => {
            // A D32_FLOAT source drawn into B5G6R5 is blitted as color (Eden also does it for the fix bloom setting).
            if (src.pixel_format == .D32_FLOAT and surface.get_format_type(dst_format) == .color_texture and dst_format == .B5G6R5_UNORM) {
                const src_view = temporary_view(src.handle, src_vk_format, src_aspect, level, layer);
                blit_color(target, src_view, region, region, false);
            }
        },
    }
}

test "analyze" {
    std.testing.refAllDecls(@This());
}
