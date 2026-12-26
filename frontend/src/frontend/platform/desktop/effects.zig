const std = @import("std");
const api = @import("platform");
const shaders = @import("shaders");
const vulkan = api.global.vulkan;

const intermediate_format = vulkan.VK_FORMAT_B8G8R8A8_UNORM;
const sets_count = 5;

pub const Source = struct {
    view: vulkan.VkImageView,
    width: u32,
    height: u32,
    height_limit: u32 = 0,
};

pub const Output = struct {
    view: vulkan.VkImageView,
    width: u32,
    height: u32,
    color: [4]f32,
};

const Constants = extern struct {
    words: [16]u32 = @splat(0),
};

const Target = struct {
    image: vulkan.VkImage = null,
    memory: vulkan.VkDeviceMemory = null,
    view: vulkan.VkImageView = null,
    width: u32 = 0,
    height: u32 = 0,
};

const Pass = struct {
    view: vulkan.VkImageView,
    width: u32,
    height: u32,
    clear: bool,
    color: [4]f32,
    viewport: [4]f32,
    pipeline: vulkan.VkPipeline,
    set: vulkan.VkDescriptorSet,
    constants: Constants,
};

var sampler_nearest: vulkan.VkSampler = null;
var sampler_linear: vulkan.VkSampler = null;

var descriptor_layout: vulkan.VkDescriptorSetLayout = null;
var pipeline_layout: vulkan.VkPipelineLayout = null;
var descriptor_pool: vulkan.VkDescriptorPool = null;
var sets: [sets_count]vulkan.VkDescriptorSet = @splat(null);

var vertex_module: vulkan.VkShaderModule = null;
var present_module: vulkan.VkShaderModule = null;
var fxaa_module: vulkan.VkShaderModule = null;
var easu_module: vulkan.VkShaderModule = null;
var rcas_module: vulkan.VkShaderModule = null;

var fxaa_pipeline: vulkan.VkPipeline = null;
var easu_pipeline: vulkan.VkPipeline = null;
var resample_pipeline: vulkan.VkPipeline = null;
var present_pipeline: vulkan.VkPipeline = null;
var rcas_pipeline: vulkan.VkPipeline = null;
var output_format: vulkan.VkFormat = vulkan.VK_FORMAT_UNDEFINED;

var fxaa_target: Target = .{};
var easu_target: Target = .{};
var resample_target: Target = .{};

pub fn start() void {
    sampler_nearest = create_sampler(vulkan.VK_FILTER_NEAREST);
    sampler_linear = create_sampler(vulkan.VK_FILTER_LINEAR);

    create_layouts();

    vertex_module = create_shader(&shaders.fullscreen_vert);
    present_module = create_shader(&shaders.present_frag);
    fxaa_module = create_shader(&shaders.fxaa_frag);
    easu_module = create_shader(&shaders.easu_frag);
    rcas_module = create_shader(&shaders.rcas_frag);

    fxaa_pipeline = create_pipeline(fxaa_module, intermediate_format);
    easu_pipeline = create_pipeline(easu_module, intermediate_format);
    resample_pipeline = create_pipeline(present_module, intermediate_format);
}
pub fn stop() void {
    const device = api.gpu.device;

    destroy_target(&fxaa_target);
    destroy_target(&easu_target);
    destroy_target(&resample_target);

    destroy_output_pipelines();
    vulkan.vkDestroyPipeline(device, fxaa_pipeline, null);
    vulkan.vkDestroyPipeline(device, easu_pipeline, null);
    vulkan.vkDestroyPipeline(device, resample_pipeline, null);

    vulkan.vkDestroyShaderModule(device, vertex_module, null);
    vulkan.vkDestroyShaderModule(device, present_module, null);
    vulkan.vkDestroyShaderModule(device, fxaa_module, null);
    vulkan.vkDestroyShaderModule(device, easu_module, null);
    vulkan.vkDestroyShaderModule(device, rcas_module, null);

    vulkan.vkDestroyDescriptorPool(device, descriptor_pool, null);
    vulkan.vkDestroyPipelineLayout(device, pipeline_layout, null);
    vulkan.vkDestroyDescriptorSetLayout(device, descriptor_layout, null);

    vulkan.vkDestroySampler(device, sampler_nearest, null);
    vulkan.vkDestroySampler(device, sampler_linear, null);
}

pub fn set_output_format(format: vulkan.VkFormat) void {
    if (format == output_format) {
        return;
    }

    destroy_output_pipelines();

    present_pipeline = create_pipeline(present_module, format);
    rcas_pipeline = create_pipeline(rcas_module, format);
    output_format = format;
}

pub fn record_clear(output: Output) void {
    var attachment = std.mem.zeroes(vulkan.VkRenderingAttachmentInfo);
    attachment.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO;
    attachment.imageView = output.view;
    attachment.imageLayout = vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
    attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_CLEAR;
    attachment.storeOp = vulkan.VK_ATTACHMENT_STORE_OP_STORE;
    attachment.clearValue.color.float32 = output.color;

    var rendering = std.mem.zeroes(vulkan.VkRenderingInfo);
    rendering.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_INFO;
    rendering.renderArea.extent = .{ .width = output.width, .height = output.height };
    rendering.layerCount = 1;
    rendering.colorAttachmentCount = 1;
    rendering.pColorAttachments = &attachment;

    vulkan.vkCmdBeginRendering(api.gpu.command_buffer, &rendering);
    vulkan.vkCmdEndRendering(api.gpu.command_buffer);
}

pub fn record(source: Source, output: Output, area: [4]i32, effects: api.gpu.Effects) void {
    var current_view = source.view;
    var current_width = source.width;
    var current_height = source.height;

    if (source.height_limit != 0 and current_height > source.height_limit) {
        const width: u32 = @intCast(@max((@as(u64, current_width) * source.height_limit + current_height / 2) / current_height, 1));
        ensure_target(&resample_target, width, source.height_limit);
        update_set(sets[4], current_view, sampler_nearest);

        draw_to_target(&resample_target, .{
            .view = resample_target.view,
            .width = width,
            .height = source.height_limit,
            .clear = false,
            .color = output.color,
            .viewport = .{ 0, 0, @floatFromInt(width), @floatFromInt(source.height_limit) },
            .pipeline = resample_pipeline,
            .set = sets[4],
            .constants = .{},
        });

        current_view = resample_target.view;
        current_width = width;
        current_height = source.height_limit;
    }

    if (effects.fxaa) {
        ensure_target(&fxaa_target, current_width, current_height);
        update_set(sets[0], current_view, sampler_linear);

        draw_to_target(&fxaa_target, .{
            .view = fxaa_target.view,
            .width = current_width,
            .height = current_height,
            .clear = false,
            .color = output.color,
            .viewport = .{ 0, 0, @floatFromInt(current_width), @floatFromInt(current_height) },
            .pipeline = fxaa_pipeline,
            .set = sets[0],
            .constants = .{},
        });

        current_view = fxaa_target.view;
    }

    const area_width: u32 = @intCast(@max(area[2] - area[0], 1));
    const area_height: u32 = @intCast(@max(area[3] - area[1], 1));
    const area_viewport = [4]f32{
        @floatFromInt(area[0]),
        @floatFromInt(area[1]),
        @floatFromInt(area_width),
        @floatFromInt(area_height),
    };

    if (effects.fsr) {
        ensure_target(&easu_target, area_width, area_height);
        update_set(sets[1], current_view, sampler_linear);

        draw_to_target(&easu_target, .{
            .view = easu_target.view,
            .width = area_width,
            .height = area_height,
            .clear = false,
            .color = output.color,
            .viewport = .{ 0, 0, @floatFromInt(area_width), @floatFromInt(area_height) },
            .pipeline = easu_pipeline,
            .set = sets[1],
            .constants = easu_constants(current_width, current_height, area_width, area_height),
        });

        update_set(sets[2], easu_target.view, sampler_nearest);

        draw(.{
            .view = output.view,
            .width = output.width,
            .height = output.height,
            .clear = true,
            .color = output.color,
            .viewport = area_viewport,
            .pipeline = rcas_pipeline,
            .set = sets[2],
            .constants = rcas_constants(get_sharpness(effects.fsr_sharpening)),
        });

        return;
    }

    update_set(sets[3], current_view, sampler_nearest);

    draw(.{
        .view = output.view,
        .width = output.width,
        .height = output.height,
        .clear = true,
        .color = output.color,
        .viewport = area_viewport,
        .pipeline = present_pipeline,
        .set = sets[3],
        .constants = .{},
    });
}

fn half_bits(value: f32) u32 {
    const half: f16 = @floatCast(value);

    return @as(u16, @bitCast(half));
}

fn easu_constants(input_width: u32, input_height: u32, output_width: u32, output_height: u32) Constants {
    const input_x: f32 = @floatFromInt(input_width);
    const input_y: f32 = @floatFromInt(input_height);
    const output_x: f32 = @floatFromInt(output_width);
    const output_y: f32 = @floatFromInt(output_height);
    const bits = struct {
        fn of(value: f32) u32 {
            return @bitCast(value);
        }
    }.of;

    return .{ .words = .{
        bits(input_x / output_x),
        bits(input_y / output_y),
        bits(0.5 * input_x / output_x - 0.5),
        bits(0.5 * input_y / output_y - 0.5),
        bits(1.0 / input_x),
        bits(1.0 / input_y),
        bits(1.0 / input_x),
        bits(-1.0 / input_y),
        bits(-1.0 / input_x),
        bits(2.0 / input_y),
        bits(1.0 / input_x),
        bits(2.0 / input_y),
        bits(0.0 / input_x),
        bits(4.0 / input_y),
        0,
        0,
    } };
}

fn rcas_constants(stops: f32) Constants {
    const sharpness = std.math.exp2(-stops);
    const half = half_bits(sharpness);

    var constants = Constants{};
    constants.words[0] = @bitCast(sharpness);
    constants.words[1] = half | (half << 16);

    return constants;
}

fn get_sharpness(amount: f32) f32 {
    return (1 - amount) * 2;
}

fn draw_to_target(target: *Target, pass: Pass) void {
    api.gpu.image_barrier(
        target.image,
        vulkan.VK_IMAGE_LAYOUT_UNDEFINED,
        vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        0,
        vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
        vulkan.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
        vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
    );

    draw(pass);

    api.gpu.image_barrier(
        target.image,
        vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
        vulkan.VK_ACCESS_SHADER_READ_BIT,
        vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        vulkan.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
    );
}

fn draw(pass: Pass) void {
    const command_buffer = api.gpu.command_buffer;

    var attachment = std.mem.zeroes(vulkan.VkRenderingAttachmentInfo);
    attachment.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO;
    attachment.imageView = pass.view;
    attachment.imageLayout = vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
    attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    attachment.storeOp = vulkan.VK_ATTACHMENT_STORE_OP_STORE;

    if (pass.clear) {
        attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_CLEAR;
        attachment.clearValue.color.float32 = pass.color;
    }

    var rendering = std.mem.zeroes(vulkan.VkRenderingInfo);
    rendering.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_INFO;
    rendering.renderArea.extent = .{ .width = pass.width, .height = pass.height };
    rendering.layerCount = 1;
    rendering.colorAttachmentCount = 1;
    rendering.pColorAttachments = &attachment;

    vulkan.vkCmdBeginRendering(command_buffer, &rendering);

    var viewport = std.mem.zeroes(vulkan.VkViewport);
    viewport.x = pass.viewport[0];
    viewport.y = pass.viewport[1];
    viewport.width = pass.viewport[2];
    viewport.height = pass.viewport[3];
    viewport.maxDepth = 1;

    var scissor = std.mem.zeroes(vulkan.VkRect2D);
    scissor.offset = .{ .x = @intFromFloat(pass.viewport[0]), .y = @intFromFloat(pass.viewport[1]) };
    scissor.extent = .{ .width = @intFromFloat(pass.viewport[2]), .height = @intFromFloat(pass.viewport[3]) };

    vulkan.vkCmdSetViewport(command_buffer, 0, 1, &viewport);
    vulkan.vkCmdSetScissor(command_buffer, 0, 1, &scissor);
    vulkan.vkCmdBindPipeline(command_buffer, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, pass.pipeline);
    vulkan.vkCmdBindDescriptorSets(command_buffer, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline_layout, 0, 1, &pass.set, 0, null);
    vulkan.vkCmdPushConstants(command_buffer, pipeline_layout, vulkan.VK_SHADER_STAGE_FRAGMENT_BIT, 0, @sizeOf(Constants), &pass.constants);
    vulkan.vkCmdDraw(command_buffer, 3, 1, 0, 0);

    vulkan.vkCmdEndRendering(command_buffer);
}

fn update_set(set: vulkan.VkDescriptorSet, view: vulkan.VkImageView, sampler: vulkan.VkSampler) void {
    var image_info = std.mem.zeroes(vulkan.VkDescriptorImageInfo);
    image_info.sampler = sampler;
    image_info.imageView = view;
    image_info.imageLayout = vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;

    var write = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
    write.sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.dstBinding = 0;
    write.descriptorCount = 1;
    write.descriptorType = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    write.pImageInfo = &image_info;

    vulkan.vkUpdateDescriptorSets(api.gpu.device, 1, &write, 0, null);
}

fn create_sampler(filter: vulkan.VkFilter) vulkan.VkSampler {
    var sampler_info = std.mem.zeroes(vulkan.VkSamplerCreateInfo);
    sampler_info.sType = vulkan.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
    sampler_info.magFilter = filter;
    sampler_info.minFilter = filter;
    sampler_info.mipmapMode = vulkan.VK_SAMPLER_MIPMAP_MODE_NEAREST;
    sampler_info.addressModeU = vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampler_info.addressModeV = vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampler_info.addressModeW = vulkan.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;

    var sampler: vulkan.VkSampler = null;
    api.gpu.check(vulkan.vkCreateSampler(api.gpu.device, &sampler_info, null, &sampler), "Vulkan sampler error");

    return sampler;
}

fn create_layouts() void {
    const device = api.gpu.device;

    var binding = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
    binding.binding = 0;
    binding.descriptorType = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    binding.descriptorCount = 1;
    binding.stageFlags = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;

    var set_layout_info = std.mem.zeroes(vulkan.VkDescriptorSetLayoutCreateInfo);
    set_layout_info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    set_layout_info.bindingCount = 1;
    set_layout_info.pBindings = &binding;

    api.gpu.check(vulkan.vkCreateDescriptorSetLayout(device, &set_layout_info, null, &descriptor_layout), "Vulkan descriptor layout error");

    var push_range = std.mem.zeroes(vulkan.VkPushConstantRange);
    push_range.stageFlags = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;
    push_range.size = @sizeOf(Constants);

    var pipeline_layout_info = std.mem.zeroes(vulkan.VkPipelineLayoutCreateInfo);
    pipeline_layout_info.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    pipeline_layout_info.setLayoutCount = 1;
    pipeline_layout_info.pSetLayouts = &descriptor_layout;
    pipeline_layout_info.pushConstantRangeCount = 1;
    pipeline_layout_info.pPushConstantRanges = &push_range;

    api.gpu.check(vulkan.vkCreatePipelineLayout(device, &pipeline_layout_info, null, &pipeline_layout), "Vulkan pipeline layout error");

    var pool_size = std.mem.zeroes(vulkan.VkDescriptorPoolSize);
    pool_size.type = vulkan.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    pool_size.descriptorCount = sets_count;

    var pool_info = std.mem.zeroes(vulkan.VkDescriptorPoolCreateInfo);
    pool_info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    pool_info.maxSets = sets_count;
    pool_info.poolSizeCount = 1;
    pool_info.pPoolSizes = &pool_size;

    api.gpu.check(vulkan.vkCreateDescriptorPool(device, &pool_info, null, &descriptor_pool), "Vulkan descriptor pool error");

    const layouts: [sets_count]vulkan.VkDescriptorSetLayout = @splat(descriptor_layout);

    var allocate_info = std.mem.zeroes(vulkan.VkDescriptorSetAllocateInfo);
    allocate_info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    allocate_info.descriptorPool = descriptor_pool;
    allocate_info.descriptorSetCount = sets_count;
    allocate_info.pSetLayouts = &layouts;

    api.gpu.check(vulkan.vkAllocateDescriptorSets(device, &allocate_info, &sets), "Vulkan descriptor set error");
}

fn create_shader(code: []align(4) const u8) vulkan.VkShaderModule {
    var module_info = std.mem.zeroes(vulkan.VkShaderModuleCreateInfo);
    module_info.sType = vulkan.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    module_info.codeSize = code.len;
    module_info.pCode = @ptrCast(code.ptr);

    var module: vulkan.VkShaderModule = null;
    api.gpu.check(vulkan.vkCreateShaderModule(api.gpu.device, &module_info, null, &module), "Vulkan shader error");

    return module;
}

fn create_pipeline(fragment: vulkan.VkShaderModule, format: vulkan.VkFormat) vulkan.VkPipeline {
    var stages: [2]vulkan.VkPipelineShaderStageCreateInfo = @splat(std.mem.zeroes(vulkan.VkPipelineShaderStageCreateInfo));
    stages[0].sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = vulkan.VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = vertex_module;
    stages[0].pName = "main";
    stages[1].sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = fragment;
    stages[1].pName = "main";

    var vertex_input = std.mem.zeroes(vulkan.VkPipelineVertexInputStateCreateInfo);
    vertex_input.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;

    var input_assembly = std.mem.zeroes(vulkan.VkPipelineInputAssemblyStateCreateInfo);
    input_assembly.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    input_assembly.topology = vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;

    var viewport_state = std.mem.zeroes(vulkan.VkPipelineViewportStateCreateInfo);
    viewport_state.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    viewport_state.viewportCount = 1;
    viewport_state.scissorCount = 1;

    var rasterization = std.mem.zeroes(vulkan.VkPipelineRasterizationStateCreateInfo);
    rasterization.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    rasterization.polygonMode = vulkan.VK_POLYGON_MODE_FILL;
    rasterization.cullMode = vulkan.VK_CULL_MODE_NONE;
    rasterization.frontFace = vulkan.VK_FRONT_FACE_COUNTER_CLOCKWISE;
    rasterization.lineWidth = 1;

    var multisample = std.mem.zeroes(vulkan.VkPipelineMultisampleStateCreateInfo);
    multisample.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    multisample.rasterizationSamples = vulkan.VK_SAMPLE_COUNT_1_BIT;

    var blend_attachment = std.mem.zeroes(vulkan.VkPipelineColorBlendAttachmentState);
    blend_attachment.colorWriteMask = vulkan.VK_COLOR_COMPONENT_R_BIT | vulkan.VK_COLOR_COMPONENT_G_BIT | vulkan.VK_COLOR_COMPONENT_B_BIT | vulkan.VK_COLOR_COMPONENT_A_BIT;

    var blend = std.mem.zeroes(vulkan.VkPipelineColorBlendStateCreateInfo);
    blend.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    blend.attachmentCount = 1;
    blend.pAttachments = &blend_attachment;

    const dynamic_states = [_]vulkan.VkDynamicState{ vulkan.VK_DYNAMIC_STATE_VIEWPORT, vulkan.VK_DYNAMIC_STATE_SCISSOR };

    var dynamic = std.mem.zeroes(vulkan.VkPipelineDynamicStateCreateInfo);
    dynamic.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dynamic.dynamicStateCount = dynamic_states.len;
    dynamic.pDynamicStates = &dynamic_states;

    var rendering = std.mem.zeroes(vulkan.VkPipelineRenderingCreateInfo);
    rendering.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO;
    rendering.colorAttachmentCount = 1;
    rendering.pColorAttachmentFormats = &format;

    var pipeline_info = std.mem.zeroes(vulkan.VkGraphicsPipelineCreateInfo);
    pipeline_info.sType = vulkan.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    pipeline_info.pNext = &rendering;
    pipeline_info.stageCount = stages.len;
    pipeline_info.pStages = &stages;
    pipeline_info.pVertexInputState = &vertex_input;
    pipeline_info.pInputAssemblyState = &input_assembly;
    pipeline_info.pViewportState = &viewport_state;
    pipeline_info.pRasterizationState = &rasterization;
    pipeline_info.pMultisampleState = &multisample;
    pipeline_info.pColorBlendState = &blend;
    pipeline_info.pDynamicState = &dynamic;
    pipeline_info.layout = pipeline_layout;

    var pipeline: vulkan.VkPipeline = null;
    api.gpu.check(vulkan.vkCreateGraphicsPipelines(api.gpu.device, null, 1, &pipeline_info, null, &pipeline), "Vulkan pipeline error");

    return pipeline;
}

fn destroy_output_pipelines() void {
    if (present_pipeline != null) {
        vulkan.vkDestroyPipeline(api.gpu.device, present_pipeline, null);
        present_pipeline = null;
    }
    if (rcas_pipeline != null) {
        vulkan.vkDestroyPipeline(api.gpu.device, rcas_pipeline, null);
        rcas_pipeline = null;
    }
    output_format = vulkan.VK_FORMAT_UNDEFINED;
}

fn ensure_target(target: *Target, width: u32, height: u32) void {
    if (target.image != null and target.width == width and target.height == height) {
        return;
    }

    destroy_target(target);

    const device = api.gpu.device;

    var image_info = std.mem.zeroes(vulkan.VkImageCreateInfo);
    image_info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    image_info.imageType = vulkan.VK_IMAGE_TYPE_2D;
    image_info.format = intermediate_format;
    image_info.extent = .{ .width = width, .height = height, .depth = 1 };
    image_info.mipLevels = 1;
    image_info.arrayLayers = 1;
    image_info.samples = vulkan.VK_SAMPLE_COUNT_1_BIT;
    image_info.tiling = vulkan.VK_IMAGE_TILING_OPTIMAL;
    image_info.usage = vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT;
    image_info.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    image_info.initialLayout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED;

    api.gpu.check(vulkan.vkCreateImage(device, &image_info, null, &target.image), "Vulkan target image error");

    var requirements = std.mem.zeroes(vulkan.VkMemoryRequirements);
    vulkan.vkGetImageMemoryRequirements(device, target.image, &requirements);

    target.memory = api.gpu.allocate_memory(requirements, vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    api.gpu.check(vulkan.vkBindImageMemory(device, target.image, target.memory, 0), "Vulkan target bind error");

    target.view = api.gpu.create_view(target.image, intermediate_format);
    target.width = width;
    target.height = height;
}

fn destroy_target(target: *Target) void {
    if (target.image == null) {
        return;
    }

    const device = api.gpu.device;

    vulkan.vkDestroyImageView(device, target.view, null);
    vulkan.vkDestroyImage(device, target.image, null);
    vulkan.vkFreeMemory(device, target.memory, null);

    target.* = .{};
}
