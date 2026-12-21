const std = @import("std");
const vulkan = @import("vulkan");
const shaders = @import("shaders");

pub const ring_size = 8;

pub const Context = struct {
    physical_device: vulkan.VkPhysicalDevice,
    device: vulkan.VkDevice,
    queue: vulkan.VkQueue,
    queue_family: u32,
};

pub const Output = struct {
    image: vulkan.VkImage,
    view: vulkan.VkImageView,
    memory: vulkan.VkDeviceMemory,
};

pub const Converter = struct {
    context: Context,
    width: u32,
    height: u32,
    layout: vulkan.VkDescriptorSetLayout,
    pipeline_layout: vulkan.VkPipelineLayout,
    pipeline: vulkan.VkPipeline,
    module: vulkan.VkShaderModule,
    pool: vulkan.VkDescriptorPool,
    set: vulkan.VkDescriptorSet,
    command_pool: vulkan.VkCommandPool,
    commands: vulkan.VkCommandBuffer,
    fence: vulkan.VkFence,
    outputs: [ring_size]Output,
    created: usize,
};

const Push = extern struct {
    width: u32,
    height: u32,
    crop_x: u32,
    crop_y: u32,
    stride: u32,
    coded_height: u32,
    matrix: u32,
    full_range: u32,
};

fn ok(result: vulkan.VkResult) bool {
    return result == vulkan.VK_SUCCESS;
}

fn find_memory(converter: *Converter, bits: u32, wanted: u32) ?u32 {
    var properties = std.mem.zeroes(vulkan.VkPhysicalDeviceMemoryProperties);
    vulkan.vkGetPhysicalDeviceMemoryProperties(converter.context.physical_device, &properties);
    for (0..properties.memoryTypeCount) |index| {
        if (bits & (@as(u32, 1) << @as(u5, @intCast(index))) != 0 and properties.memoryTypes[index].propertyFlags & wanted == wanted) {
            return @intCast(index);
        }
    }
    return null;
}

pub fn open(converter: *Converter, context: Context, width: u32, height: u32, buffer: vulkan.VkBuffer, buffer_size: u64) bool {
    converter.* = std.mem.zeroes(Converter);
    converter.context = context;
    converter.width = width;
    converter.height = height;
    const device = context.device;

    var module_info = vulkan.VkShaderModuleCreateInfo{
        .sType = vulkan.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = shaders.convert_comp.len,
        .pCode = @ptrCast(&shaders.convert_comp),
    };
    if (!ok(vulkan.vkCreateShaderModule(device, &module_info, null, &converter.module))) {
        return false;
    }

    var bindings = [2]vulkan.VkDescriptorSetLayoutBinding{
        .{ .binding = 0, .descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1, .stageFlags = vulkan.VK_SHADER_STAGE_COMPUTE_BIT, .pImmutableSamplers = null },
        .{ .binding = 1, .descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = 1, .stageFlags = vulkan.VK_SHADER_STAGE_COMPUTE_BIT, .pImmutableSamplers = null },
    };
    var layout_info = vulkan.VkDescriptorSetLayoutCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = 2, .pBindings = &bindings };
    if (!ok(vulkan.vkCreateDescriptorSetLayout(device, &layout_info, null, &converter.layout))) {
        return false;
    }
    var push_range = vulkan.VkPushConstantRange{ .stageFlags = vulkan.VK_SHADER_STAGE_COMPUTE_BIT, .offset = 0, .size = @sizeOf(Push) };
    var pipeline_layout_info = vulkan.VkPipelineLayoutCreateInfo{
        .sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
        .setLayoutCount = 1,
        .pSetLayouts = &converter.layout,
        .pushConstantRangeCount = 1,
        .pPushConstantRanges = &push_range,
    };
    if (!ok(vulkan.vkCreatePipelineLayout(device, &pipeline_layout_info, null, &converter.pipeline_layout))) {
        return false;
    }
    var pipeline_info = vulkan.VkComputePipelineCreateInfo{
        .sType = vulkan.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
        .stage = .{
            .sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
            .stage = vulkan.VK_SHADER_STAGE_COMPUTE_BIT,
            .module = converter.module,
            .pName = "main",
        },
        .layout = converter.pipeline_layout,
        .basePipelineIndex = -1,
    };
    if (!ok(vulkan.vkCreateComputePipelines(device, null, 1, &pipeline_info, null, &converter.pipeline))) {
        return false;
    }

    var pool_sizes = [2]vulkan.VkDescriptorPoolSize{
        .{ .type = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1 },
        .{ .type = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = 1 },
    };
    var pool_info = vulkan.VkDescriptorPoolCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1, .poolSizeCount = 2, .pPoolSizes = &pool_sizes };
    if (!ok(vulkan.vkCreateDescriptorPool(device, &pool_info, null, &converter.pool))) {
        return false;
    }
    var set_info = vulkan.VkDescriptorSetAllocateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = converter.pool, .descriptorSetCount = 1, .pSetLayouts = &converter.layout };
    if (!ok(vulkan.vkAllocateDescriptorSets(device, &set_info, &converter.set))) {
        return false;
    }
    var buffer_descriptor = vulkan.VkDescriptorBufferInfo{ .buffer = buffer, .offset = 0, .range = buffer_size };
    var write = vulkan.VkWriteDescriptorSet{
        .sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
        .dstSet = converter.set,
        .dstBinding = 0,
        .descriptorCount = 1,
        .descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
        .pBufferInfo = &buffer_descriptor,
    };
    vulkan.vkUpdateDescriptorSets(device, 1, &write, 0, null);

    var command_pool_info = vulkan.VkCommandPoolCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = vulkan.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, .queueFamilyIndex = context.queue_family };
    if (!ok(vulkan.vkCreateCommandPool(device, &command_pool_info, null, &converter.command_pool))) {
        return false;
    }
    var allocate_info = vulkan.VkCommandBufferAllocateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = converter.command_pool, .level = vulkan.VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
    if (!ok(vulkan.vkAllocateCommandBuffers(device, &allocate_info, &converter.commands))) {
        return false;
    }
    var fence_info = vulkan.VkFenceCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
    if (!ok(vulkan.vkCreateFence(device, &fence_info, null, &converter.fence))) {
        return false;
    }

    for (0..ring_size) |index| {
        var image_info = vulkan.VkImageCreateInfo{
            .sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = vulkan.VK_IMAGE_TYPE_2D,
            .format = vulkan.VK_FORMAT_R8G8B8A8_UNORM,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = vulkan.VK_SAMPLE_COUNT_1_BIT,
            .tiling = vulkan.VK_IMAGE_TILING_OPTIMAL,
            .usage = vulkan.VK_IMAGE_USAGE_STORAGE_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT,
            .sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE,
            .initialLayout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED,
        };
        const output = &converter.outputs[index];
        if (!ok(vulkan.vkCreateImage(device, &image_info, null, &output.image))) {
            return false;
        }
        converter.created = index + 1;
        var requirements = std.mem.zeroes(vulkan.VkMemoryRequirements);
        vulkan.vkGetImageMemoryRequirements(device, output.image, &requirements);
        const memory_index = if (find_memory(converter, requirements.memoryTypeBits, vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) |value| value else return false;
        var allocation = vulkan.VkMemoryAllocateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = requirements.size, .memoryTypeIndex = memory_index };
        if (!ok(vulkan.vkAllocateMemory(device, &allocation, null, &output.memory))) {
            return false;
        }
        if (!ok(vulkan.vkBindImageMemory(device, output.image, output.memory, 0))) {
            return false;
        }
        var view_info = vulkan.VkImageViewCreateInfo{
            .sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = output.image,
            .viewType = vulkan.VK_IMAGE_VIEW_TYPE_2D,
            .format = vulkan.VK_FORMAT_R8G8B8A8_UNORM,
            .subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = 0, .layerCount = 1 },
        };
        if (!ok(vulkan.vkCreateImageView(device, &view_info, null, &output.view))) {
            return false;
        }
    }
    return true;
}

fn image_barrier(converter: *Converter, image: vulkan.VkImage, old: vulkan.VkImageLayout, new: vulkan.VkImageLayout, source_stage: u64, source_access: u64, target_stage: u64, target_access: u64) void {
    var barrier = vulkan.VkImageMemoryBarrier2{
        .sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask = source_stage,
        .srcAccessMask = source_access,
        .dstStageMask = target_stage,
        .dstAccessMask = target_access,
        .oldLayout = old,
        .newLayout = new,
        .srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED,
        .image = image,
        .subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = 0, .layerCount = 1 },
    };
    var dependency = vulkan.VkDependencyInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .imageMemoryBarrierCount = 1, .pImageMemoryBarriers = &barrier };
    vulkan.vkCmdPipelineBarrier2(converter.commands, &dependency);
}

pub fn convert(converter: *Converter, target: usize, stride: u32, coded_height: u32, crop_x: u32, crop_y: u32, matrix: u32, full_range: bool) bool {
    const device = converter.context.device;
    const output = &converter.outputs[target];

    var image_descriptor = vulkan.VkDescriptorImageInfo{ .sampler = null, .imageView = output.view, .imageLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL };
    var write = vulkan.VkWriteDescriptorSet{
        .sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
        .dstSet = converter.set,
        .dstBinding = 1,
        .descriptorCount = 1,
        .descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
        .pImageInfo = &image_descriptor,
    };
    vulkan.vkUpdateDescriptorSets(device, 1, &write, 0, null);

    _ = vulkan.vkResetCommandBuffer(converter.commands, 0);
    var begin = vulkan.VkCommandBufferBeginInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vulkan.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    if (!ok(vulkan.vkBeginCommandBuffer(converter.commands, &begin))) {
        return false;
    }
    image_barrier(converter, output.image, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, 0, vulkan.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT, vulkan.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT);
    vulkan.vkCmdBindPipeline(converter.commands, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, converter.pipeline);
    vulkan.vkCmdBindDescriptorSets(converter.commands, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, converter.pipeline_layout, 0, 1, &converter.set, 0, null);
    const push = Push{
        .width = converter.width,
        .height = converter.height,
        .crop_x = crop_x,
        .crop_y = crop_y,
        .stride = stride,
        .coded_height = coded_height,
        .matrix = matrix,
        .full_range = if (full_range) 1 else 0,
    };
    vulkan.vkCmdPushConstants(converter.commands, converter.pipeline_layout, vulkan.VK_SHADER_STAGE_COMPUTE_BIT, 0, @sizeOf(Push), &push);
    vulkan.vkCmdDispatch(converter.commands, (converter.width + 15) / 16, (converter.height + 15) / 16, 1);
    image_barrier(converter, output.image, vulkan.VK_IMAGE_LAYOUT_GENERAL, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, vulkan.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT, vulkan.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT, vulkan.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT, vulkan.VK_ACCESS_2_SHADER_SAMPLED_READ_BIT);
    if (!ok(vulkan.vkEndCommandBuffer(converter.commands))) {
        return false;
    }

    var submit = vulkan.VkSubmitInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &converter.commands };
    _ = vulkan.vkResetFences(device, 1, &converter.fence);
    if (!ok(vulkan.vkQueueSubmit(converter.context.queue, 1, &submit, converter.fence))) {
        return false;
    }
    return ok(vulkan.vkWaitForFences(device, 1, &converter.fence, vulkan.VK_TRUE, 10000000000));
}

pub fn close(converter: *Converter) void {
    const device = converter.context.device;
    for (0..converter.created) |index| {
        const output = &converter.outputs[index];
        if (output.view != null) {
            vulkan.vkDestroyImageView(device, output.view, null);
        }
        if (output.image != null) {
            vulkan.vkDestroyImage(device, output.image, null);
        }
        if (output.memory != null) {
            vulkan.vkFreeMemory(device, output.memory, null);
        }
    }
    if (converter.fence != null) {
        vulkan.vkDestroyFence(device, converter.fence, null);
    }
    if (converter.command_pool != null) {
        vulkan.vkDestroyCommandPool(device, converter.command_pool, null);
    }
    if (converter.pool != null) {
        vulkan.vkDestroyDescriptorPool(device, converter.pool, null);
    }
    if (converter.pipeline != null) {
        vulkan.vkDestroyPipeline(device, converter.pipeline, null);
    }
    if (converter.pipeline_layout != null) {
        vulkan.vkDestroyPipelineLayout(device, converter.pipeline_layout, null);
    }
    if (converter.layout != null) {
        vulkan.vkDestroyDescriptorSetLayout(device, converter.layout, null);
    }
    if (converter.module != null) {
        vulkan.vkDestroyShaderModule(device, converter.module, null);
    }
}
