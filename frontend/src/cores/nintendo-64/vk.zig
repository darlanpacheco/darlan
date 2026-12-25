const std = @import("std");
const vulkan = @import("vulkan");

pub const Context = extern struct {
    instance: ?*anyopaque,
    physical_device: ?*anyopaque,
    device: ?*anyopaque,
    queue: ?*anyopaque,
    queue_family: u32,
    features: u32,
    get_instance_proc_addr: ?*const anyopaque,
};

pub const FEATURE_SHADER_INT16: u32 = 1 << 0;
pub const FEATURE_STORAGE_16BIT: u32 = 1 << 1;
pub const FEATURE_STORAGE_8BIT: u32 = 1 << 2;
pub const FEATURE_SHADER_INT8: u32 = 1 << 3;
pub const FEATURE_SHADER_FLOAT16: u32 = 1 << 4;
pub const FEATURE_SUBGROUP_SIZE_CONTROL: u32 = 1 << 5;
pub const FEATURE_EXTERNAL_MEMORY_HOST: u32 = 1 << 6;
pub const FEATURE_SHADER_INT64: u32 = 1 << 7;

pub const Functions = struct {
    get_physical_device_memory_properties: vulkan.PFN_vkGetPhysicalDeviceMemoryProperties,
    get_device_proc_addr: vulkan.PFN_vkGetDeviceProcAddr,
    create_command_pool: vulkan.PFN_vkCreateCommandPool,
    destroy_command_pool: vulkan.PFN_vkDestroyCommandPool,
    allocate_command_buffers: vulkan.PFN_vkAllocateCommandBuffers,
    reset_command_buffer: vulkan.PFN_vkResetCommandBuffer,
    begin_command_buffer: vulkan.PFN_vkBeginCommandBuffer,
    end_command_buffer: vulkan.PFN_vkEndCommandBuffer,
    create_fence: vulkan.PFN_vkCreateFence,
    destroy_fence: vulkan.PFN_vkDestroyFence,
    wait_for_fences: vulkan.PFN_vkWaitForFences,
    reset_fences: vulkan.PFN_vkResetFences,
    queue_submit: vulkan.PFN_vkQueueSubmit,
    create_image: vulkan.PFN_vkCreateImage,
    destroy_image: vulkan.PFN_vkDestroyImage,
    get_image_memory_requirements: vulkan.PFN_vkGetImageMemoryRequirements,
    allocate_memory: vulkan.PFN_vkAllocateMemory,
    free_memory: vulkan.PFN_vkFreeMemory,
    bind_image_memory: vulkan.PFN_vkBindImageMemory,
    create_image_view: vulkan.PFN_vkCreateImageView,
    destroy_image_view: vulkan.PFN_vkDestroyImageView,
    cmd_pipeline_barrier: vulkan.PFN_vkCmdPipelineBarrier,
    cmd_clear_color_image: vulkan.PFN_vkCmdClearColorImage,
    create_buffer: vulkan.PFN_vkCreateBuffer,
    destroy_buffer: vulkan.PFN_vkDestroyBuffer,
    get_buffer_memory_requirements: vulkan.PFN_vkGetBufferMemoryRequirements,
    bind_buffer_memory: vulkan.PFN_vkBindBufferMemory,
    map_memory: vulkan.PFN_vkMapMemory,
    create_buffer_view: vulkan.PFN_vkCreateBufferView,
    cmd_copy_buffer: vulkan.PFN_vkCmdCopyBuffer,
    cmd_fill_buffer: vulkan.PFN_vkCmdFillBuffer,
    create_shader_module: vulkan.PFN_vkCreateShaderModule,
    create_descriptor_set_layout: vulkan.PFN_vkCreateDescriptorSetLayout,
    create_pipeline_layout: vulkan.PFN_vkCreatePipelineLayout,
    create_descriptor_pool: vulkan.PFN_vkCreateDescriptorPool,
    allocate_descriptor_sets: vulkan.PFN_vkAllocateDescriptorSets,
    update_descriptor_sets: vulkan.PFN_vkUpdateDescriptorSets,
    create_compute_pipelines: vulkan.PFN_vkCreateComputePipelines,
    create_graphics_pipelines: vulkan.PFN_vkCreateGraphicsPipelines,
    cmd_bind_pipeline: vulkan.PFN_vkCmdBindPipeline,
    cmd_bind_descriptor_sets: vulkan.PFN_vkCmdBindDescriptorSets,
    cmd_push_constants: vulkan.PFN_vkCmdPushConstants,
    cmd_dispatch: vulkan.PFN_vkCmdDispatch,
    cmd_dispatch_indirect: vulkan.PFN_vkCmdDispatchIndirect,
    cmd_draw: vulkan.PFN_vkCmdDraw,
    cmd_set_viewport: vulkan.PFN_vkCmdSetViewport,
    cmd_set_scissor: vulkan.PFN_vkCmdSetScissor,
    cmd_begin_rendering: vulkan.PFN_vkCmdBeginRendering,
    cmd_end_rendering: vulkan.PFN_vkCmdEndRendering,
};

pub const Buffer = struct {
    handle: vulkan.VkBuffer,
    memory: vulkan.VkDeviceMemory,
    size: u64,
    mapped: [*]u8,
};

pub const Spec = struct {
    id: u32,
    value: u32,
};

pub var instance: vulkan.VkInstance = null;
pub var physical_device: vulkan.VkPhysicalDevice = null;
pub var device: vulkan.VkDevice = null;
pub var queue: vulkan.VkQueue = null;
pub var queue_family: u32 = 0;
pub var features: u32 = 0;
pub var f: Functions = undefined;
pub var started = false;
pub var cmd: vulkan.VkCommandBuffer = null;

var memory_properties: vulkan.VkPhysicalDeviceMemoryProperties = undefined;
var pool: vulkan.VkCommandPool = null;
pub const SLOTS: u32 = 4;
pub var slot: u32 = 0;
var commands: [SLOTS]vulkan.VkCommandBuffer = @splat(null);
var fences: [SLOTS]vulkan.VkFence = @splat(null);
var pending: [SLOTS]bool = @splat(false);
var descriptor_pool: vulkan.VkDescriptorPool = null;

pub fn check(result: vulkan.VkResult, message: []const u8) void {
    if (result != vulkan.VK_SUCCESS) {
        @panic(message);
    }
}

fn device_function(name: [*:0]const u8) *const anyopaque {
    const get_proc: vulkan.PFN_vkGetDeviceProcAddr = f.get_device_proc_addr;

    if (get_proc) |unwrapped| {
        if (unwrapped(device, name)) |found| {
            return @ptrCast(found);
        }
    }

    @panic("Vulkan function error");
}

pub fn start(context: *const Context) void {
    instance = @ptrCast(context.instance);
    physical_device = @ptrCast(context.physical_device);
    device = @ptrCast(context.device);
    queue = @ptrCast(context.queue);
    queue_family = context.queue_family;
    features = context.features;

    const get_instance_proc: vulkan.PFN_vkGetInstanceProcAddr = @ptrCast(context.get_instance_proc_addr);
    const get_instance = if (get_instance_proc) |unwrapped| unwrapped else @panic("Vulkan loader error");

    f.get_physical_device_memory_properties = @ptrCast(get_instance(instance, "vkGetPhysicalDeviceMemoryProperties"));
    f.get_device_proc_addr = @ptrCast(get_instance(instance, "vkGetDeviceProcAddr"));

    f.create_command_pool = @ptrCast(device_function("vkCreateCommandPool"));
    f.destroy_command_pool = @ptrCast(device_function("vkDestroyCommandPool"));
    f.allocate_command_buffers = @ptrCast(device_function("vkAllocateCommandBuffers"));
    f.reset_command_buffer = @ptrCast(device_function("vkResetCommandBuffer"));
    f.begin_command_buffer = @ptrCast(device_function("vkBeginCommandBuffer"));
    f.end_command_buffer = @ptrCast(device_function("vkEndCommandBuffer"));
    f.create_fence = @ptrCast(device_function("vkCreateFence"));
    f.destroy_fence = @ptrCast(device_function("vkDestroyFence"));
    f.wait_for_fences = @ptrCast(device_function("vkWaitForFences"));
    f.reset_fences = @ptrCast(device_function("vkResetFences"));
    f.queue_submit = @ptrCast(device_function("vkQueueSubmit"));
    f.create_image = @ptrCast(device_function("vkCreateImage"));
    f.destroy_image = @ptrCast(device_function("vkDestroyImage"));
    f.get_image_memory_requirements = @ptrCast(device_function("vkGetImageMemoryRequirements"));
    f.allocate_memory = @ptrCast(device_function("vkAllocateMemory"));
    f.free_memory = @ptrCast(device_function("vkFreeMemory"));
    f.bind_image_memory = @ptrCast(device_function("vkBindImageMemory"));
    f.create_image_view = @ptrCast(device_function("vkCreateImageView"));
    f.destroy_image_view = @ptrCast(device_function("vkDestroyImageView"));
    f.cmd_pipeline_barrier = @ptrCast(device_function("vkCmdPipelineBarrier"));
    f.cmd_clear_color_image = @ptrCast(device_function("vkCmdClearColorImage"));
    f.create_buffer = @ptrCast(device_function("vkCreateBuffer"));
    f.destroy_buffer = @ptrCast(device_function("vkDestroyBuffer"));
    f.get_buffer_memory_requirements = @ptrCast(device_function("vkGetBufferMemoryRequirements"));
    f.bind_buffer_memory = @ptrCast(device_function("vkBindBufferMemory"));
    f.map_memory = @ptrCast(device_function("vkMapMemory"));
    f.create_buffer_view = @ptrCast(device_function("vkCreateBufferView"));
    f.cmd_copy_buffer = @ptrCast(device_function("vkCmdCopyBuffer"));
    f.cmd_fill_buffer = @ptrCast(device_function("vkCmdFillBuffer"));
    f.create_shader_module = @ptrCast(device_function("vkCreateShaderModule"));
    f.create_descriptor_set_layout = @ptrCast(device_function("vkCreateDescriptorSetLayout"));
    f.create_pipeline_layout = @ptrCast(device_function("vkCreatePipelineLayout"));
    f.create_descriptor_pool = @ptrCast(device_function("vkCreateDescriptorPool"));
    f.allocate_descriptor_sets = @ptrCast(device_function("vkAllocateDescriptorSets"));
    f.update_descriptor_sets = @ptrCast(device_function("vkUpdateDescriptorSets"));
    f.create_compute_pipelines = @ptrCast(device_function("vkCreateComputePipelines"));
    f.create_graphics_pipelines = @ptrCast(device_function("vkCreateGraphicsPipelines"));
    f.cmd_bind_pipeline = @ptrCast(device_function("vkCmdBindPipeline"));
    f.cmd_bind_descriptor_sets = @ptrCast(device_function("vkCmdBindDescriptorSets"));
    f.cmd_push_constants = @ptrCast(device_function("vkCmdPushConstants"));
    f.cmd_dispatch = @ptrCast(device_function("vkCmdDispatch"));
    f.cmd_dispatch_indirect = @ptrCast(device_function("vkCmdDispatchIndirect"));
    f.cmd_draw = @ptrCast(device_function("vkCmdDraw"));
    f.cmd_set_viewport = @ptrCast(device_function("vkCmdSetViewport"));
    f.cmd_set_scissor = @ptrCast(device_function("vkCmdSetScissor"));
    f.cmd_begin_rendering = @ptrCast(device_function("vkCmdBeginRendering"));
    f.cmd_end_rendering = @ptrCast(device_function("vkCmdEndRendering"));

    f.get_physical_device_memory_properties.?(physical_device, &memory_properties);

    var pool_info = std.mem.zeroes(vulkan.VkCommandPoolCreateInfo);
    pool_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
    pool_info.flags = vulkan.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    pool_info.queueFamilyIndex = queue_family;
    check(f.create_command_pool.?(device, &pool_info, null, &pool), "Vulkan command pool error");

    var allocate_info = std.mem.zeroes(vulkan.VkCommandBufferAllocateInfo);
    allocate_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    allocate_info.commandPool = pool;
    allocate_info.level = vulkan.VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    allocate_info.commandBufferCount = SLOTS;
    check(f.allocate_command_buffers.?(device, &allocate_info, &commands), "Vulkan command buffer error");

    var fence_info = std.mem.zeroes(vulkan.VkFenceCreateInfo);
    fence_info.sType = vulkan.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;

    for (0..SLOTS) |index| {
        check(f.create_fence.?(device, &fence_info, null, &fences[index]), "Vulkan fence error");
    }

    slot = 0;
    pending = @splat(false);

    var sizes: [5]vulkan.VkDescriptorPoolSize = undefined;
    sizes[0] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 512 };
    sizes[1] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, .descriptorCount = 32 };
    sizes[2] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, .descriptorCount = 32 };
    sizes[3] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = 8 };
    sizes[4] = .{ .type = vulkan.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = 8 };

    var descriptor_pool_info = std.mem.zeroes(vulkan.VkDescriptorPoolCreateInfo);
    descriptor_pool_info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    descriptor_pool_info.maxSets = 192;
    descriptor_pool_info.poolSizeCount = 5;
    descriptor_pool_info.pPoolSizes = &sizes;
    check(f.create_descriptor_pool.?(device, &descriptor_pool_info, null, &descriptor_pool), "Vulkan descriptor pool error");

    started = true;
}

pub fn stop() void {
    if (!started) {
        return;
    }

    wait_all();

    for (0..SLOTS) |index| {
        if (fences[index] != null) {
            f.destroy_fence.?(device, fences[index], null);
            fences[index] = null;
        }
    }

    if (pool != null) {
        f.destroy_command_pool.?(device, pool, null);
        pool = null;
    }

    started = false;
}

pub fn find_memory_type(type_bits: u32, wanted: vulkan.VkMemoryPropertyFlags) u32 {
    for (0..memory_properties.memoryTypeCount) |index| {
        const supported = (type_bits >> @intCast(index)) & 1;

        if (supported != 0 and (memory_properties.memoryTypes[index].propertyFlags & wanted) == wanted) {
            return @intCast(index);
        }
    }

    @panic("Vulkan memory type error");
}

pub fn begin() void {
    cmd = commands[slot];
    check(f.reset_command_buffer.?(cmd, 0), "Vulkan reset error");

    var begin_info = std.mem.zeroes(vulkan.VkCommandBufferBeginInfo);
    begin_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    begin_info.flags = vulkan.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    check(f.begin_command_buffer.?(cmd, &begin_info), "Vulkan begin error");
}

fn queue_commands() void {
    check(f.end_command_buffer.?(cmd), "Vulkan end error");

    var submit_info = std.mem.zeroes(vulkan.VkSubmitInfo);
    submit_info.sType = vulkan.VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit_info.commandBufferCount = 1;
    submit_info.pCommandBuffers = &cmd;
    check(f.reset_fences.?(device, 1, &fences[slot]), "Vulkan fence reset error");
    check(f.queue_submit.?(queue, 1, &submit_info, fences[slot]), "Vulkan submit error");
    pending[slot] = true;
}

fn wait_slot(index: u32) void {
    if (pending[index]) {
        check(f.wait_for_fences.?(device, 1, &fences[index], vulkan.VK_TRUE, 0xFFFFFFFFFFFFFFFF), "Vulkan wait error");
        pending[index] = false;
    }
}

pub fn wait_all() void {
    for (0..SLOTS) |index| {
        wait_slot(@intCast(index));
    }
}

pub fn submit() void {
    queue_commands();
    wait_all();
}

pub fn submit_async() void {
    queue_commands();
    slot = (slot + 1) % SLOTS;
    wait_slot(slot);
}

pub fn create_buffer(size: u64, usage: vulkan.VkBufferUsageFlags, host: bool) Buffer {
    var wanted: vulkan.VkMemoryPropertyFlags = vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
    if (host) {
        wanted = vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    }

    return allocate_buffer(size, usage, host, wanted);
}

pub fn create_readback_buffer(size: u64, usage: vulkan.VkBufferUsageFlags) Buffer {
    const wanted = vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_CACHED_BIT;
    return allocate_buffer(size, usage, true, wanted);
}

fn allocate_buffer(size: u64, usage: vulkan.VkBufferUsageFlags, host: bool, wanted: vulkan.VkMemoryPropertyFlags) Buffer {
    var result: Buffer = undefined;
    result.size = size;
    result.mapped = undefined;

    var info = std.mem.zeroes(vulkan.VkBufferCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
    info.size = size;
    info.usage = usage;
    info.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    check(f.create_buffer.?(device, &info, null, &result.handle), "Vulkan buffer error");

    var requirements: vulkan.VkMemoryRequirements = undefined;
    f.get_buffer_memory_requirements.?(device, result.handle, &requirements);

    var allocate_info = std.mem.zeroes(vulkan.VkMemoryAllocateInfo);
    allocate_info.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate_info.allocationSize = requirements.size;
    allocate_info.memoryTypeIndex = find_memory_type(requirements.memoryTypeBits, wanted);
    check(f.allocate_memory.?(device, &allocate_info, null, &result.memory), "Vulkan memory error");
    check(f.bind_buffer_memory.?(device, result.handle, result.memory, 0), "Vulkan bind error");

    if (host) {
        var pointer: ?*anyopaque = null;
        check(f.map_memory.?(device, result.memory, 0, vulkan.VK_WHOLE_SIZE, 0, &pointer), "Vulkan map error");
        result.mapped = @ptrCast(pointer.?);
    }

    return result;
}

pub fn fill_zero(buffer: Buffer) void {
    f.cmd_fill_buffer.?(cmd, buffer.handle, 0, vulkan.VK_WHOLE_SIZE, 0);
}

pub fn create_buffer_view(buffer: Buffer, format: vulkan.VkFormat) vulkan.VkBufferView {
    var info = std.mem.zeroes(vulkan.VkBufferViewCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_BUFFER_VIEW_CREATE_INFO;
    info.buffer = buffer.handle;
    info.format = format;
    info.range = vulkan.VK_WHOLE_SIZE;

    var view: vulkan.VkBufferView = null;
    check(f.create_buffer_view.?(device, &info, null, &view), "Vulkan buffer view error");
    return view;
}

pub fn create_set_layout(kinds: []const vulkan.VkDescriptorType, stages: vulkan.VkShaderStageFlags) vulkan.VkDescriptorSetLayout {
    var bindings: [16]vulkan.VkDescriptorSetLayoutBinding = undefined;

    for (kinds, 0..) |kind, index| {
        bindings[index] = std.mem.zeroes(vulkan.VkDescriptorSetLayoutBinding);
        bindings[index].binding = @intCast(index);
        bindings[index].descriptorType = kind;
        bindings[index].descriptorCount = 1;
        bindings[index].stageFlags = stages;
    }

    var info = std.mem.zeroes(vulkan.VkDescriptorSetLayoutCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    info.bindingCount = @intCast(kinds.len);
    info.pBindings = &bindings;

    var layout: vulkan.VkDescriptorSetLayout = null;
    check(f.create_descriptor_set_layout.?(device, &info, null, &layout), "Vulkan set layout error");
    return layout;
}

pub fn create_pipeline_layout(sets: []const vulkan.VkDescriptorSetLayout, push_size: u32, stages: vulkan.VkShaderStageFlags) vulkan.VkPipelineLayout {
    var range = std.mem.zeroes(vulkan.VkPushConstantRange);
    range.stageFlags = stages;
    range.size = push_size;

    var info = std.mem.zeroes(vulkan.VkPipelineLayoutCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    info.setLayoutCount = @intCast(sets.len);
    info.pSetLayouts = sets.ptr;

    if (push_size > 0) {
        info.pushConstantRangeCount = 1;
        info.pPushConstantRanges = &range;
    }

    var layout: vulkan.VkPipelineLayout = null;
    check(f.create_pipeline_layout.?(device, &info, null, &layout), "Vulkan pipeline layout error");
    return layout;
}

pub fn allocate_set(layout: vulkan.VkDescriptorSetLayout) vulkan.VkDescriptorSet {
    var info = std.mem.zeroes(vulkan.VkDescriptorSetAllocateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    info.descriptorPool = descriptor_pool;
    info.descriptorSetCount = 1;
    info.pSetLayouts = &layout;

    var set: vulkan.VkDescriptorSet = null;
    check(f.allocate_descriptor_sets.?(device, &info, &set), "Vulkan descriptor set error");
    return set;
}

pub fn write_buffer(set: vulkan.VkDescriptorSet, binding: u32, kind: vulkan.VkDescriptorType, buffer: Buffer) void {
    var buffer_info = std.mem.zeroes(vulkan.VkDescriptorBufferInfo);
    buffer_info.buffer = buffer.handle;
    buffer_info.range = vulkan.VK_WHOLE_SIZE;

    var write = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
    write.sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.dstBinding = binding;
    write.descriptorCount = 1;
    write.descriptorType = kind;
    write.pBufferInfo = &buffer_info;
    f.update_descriptor_sets.?(device, 1, &write, 0, null);
}

pub fn write_buffer_range(set: vulkan.VkDescriptorSet, binding: u32, buffer: Buffer, offset: u64, range: u64) void {
    var buffer_info = std.mem.zeroes(vulkan.VkDescriptorBufferInfo);
    buffer_info.buffer = buffer.handle;
    buffer_info.offset = offset;
    buffer_info.range = range;

    var write = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
    write.sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.dstBinding = binding;
    write.descriptorCount = 1;
    write.descriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
    write.pBufferInfo = &buffer_info;
    f.update_descriptor_sets.?(device, 1, &write, 0, null);
}

pub fn write_texel(set: vulkan.VkDescriptorSet, binding: u32, view: vulkan.VkBufferView) void {
    var write = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
    write.sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.dstBinding = binding;
    write.descriptorCount = 1;
    write.descriptorType = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER;
    write.pTexelBufferView = &view;
    f.update_descriptor_sets.?(device, 1, &write, 0, null);
}

pub fn write_image(set: vulkan.VkDescriptorSet, binding: u32, kind: vulkan.VkDescriptorType, view: vulkan.VkImageView, layout: vulkan.VkImageLayout) void {
    var image_info = std.mem.zeroes(vulkan.VkDescriptorImageInfo);
    image_info.imageView = view;
    image_info.imageLayout = layout;

    var write = std.mem.zeroes(vulkan.VkWriteDescriptorSet);
    write.sType = vulkan.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.dstBinding = binding;
    write.descriptorCount = 1;
    write.descriptorType = kind;
    write.pImageInfo = &image_info;
    f.update_descriptor_sets.?(device, 1, &write, 0, null);
}

fn create_module(code: []const u8) vulkan.VkShaderModule {
    var info = std.mem.zeroes(vulkan.VkShaderModuleCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    info.codeSize = code.len;
    info.pCode = @ptrCast(@alignCast(code.ptr));

    var module: vulkan.VkShaderModule = null;
    check(f.create_shader_module.?(device, &info, null, &module), "Vulkan shader module error");
    return module;
}

var spec_entries: [16]vulkan.VkSpecializationMapEntry = undefined;
var spec_values: [16]u32 = undefined;

fn fill_specialization(specs: []const Spec) vulkan.VkSpecializationInfo {
    for (specs, 0..) |spec, index| {
        spec_entries[index] = .{ .constantID = spec.id, .offset = @intCast(index * 4), .size = 4 };
        spec_values[index] = spec.value;
    }

    var info = std.mem.zeroes(vulkan.VkSpecializationInfo);
    info.mapEntryCount = @intCast(specs.len);
    info.pMapEntries = &spec_entries;
    info.dataSize = specs.len * 4;
    info.pData = &spec_values;
    return info;
}

pub fn create_compute(code: []const u8, layout: vulkan.VkPipelineLayout, specs: []const Spec) vulkan.VkPipeline {
    const specialization = fill_specialization(specs);

    var info = std.mem.zeroes(vulkan.VkComputePipelineCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
    info.layout = layout;
    info.stage.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    info.stage.stage = vulkan.VK_SHADER_STAGE_COMPUTE_BIT;
    info.stage.module = create_module(code);
    info.stage.pName = "main";
    info.stage.pSpecializationInfo = &specialization;

    var pipeline: vulkan.VkPipeline = null;
    check(f.create_compute_pipelines.?(device, null, 1, &info, null, &pipeline), "Vulkan compute pipeline error");
    return pipeline;
}

pub fn create_graphics(vertex: []const u8, fragment: []const u8, layout: vulkan.VkPipelineLayout, specs: []const Spec, format: vulkan.VkFormat) vulkan.VkPipeline {
    const specialization = fill_specialization(specs);

    var stages: [2]vulkan.VkPipelineShaderStageCreateInfo = undefined;
    stages[0] = std.mem.zeroes(vulkan.VkPipelineShaderStageCreateInfo);
    stages[0].sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = vulkan.VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = create_module(vertex);
    stages[0].pName = "main";
    stages[1] = std.mem.zeroes(vulkan.VkPipelineShaderStageCreateInfo);
    stages[1].sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = create_module(fragment);
    stages[1].pName = "main";
    stages[1].pSpecializationInfo = &specialization;

    var vertex_input = std.mem.zeroes(vulkan.VkPipelineVertexInputStateCreateInfo);
    vertex_input.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;

    var input_assembly = std.mem.zeroes(vulkan.VkPipelineInputAssemblyStateCreateInfo);
    input_assembly.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    input_assembly.topology = vulkan.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;

    var viewport_state = std.mem.zeroes(vulkan.VkPipelineViewportStateCreateInfo);
    viewport_state.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    viewport_state.viewportCount = 1;
    viewport_state.scissorCount = 1;

    var raster = std.mem.zeroes(vulkan.VkPipelineRasterizationStateCreateInfo);
    raster.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    raster.polygonMode = vulkan.VK_POLYGON_MODE_FILL;
    raster.cullMode = vulkan.VK_CULL_MODE_NONE;
    raster.frontFace = vulkan.VK_FRONT_FACE_COUNTER_CLOCKWISE;
    raster.lineWidth = 1.0;

    var multisample = std.mem.zeroes(vulkan.VkPipelineMultisampleStateCreateInfo);
    multisample.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    multisample.rasterizationSamples = vulkan.VK_SAMPLE_COUNT_1_BIT;

    var attachment = std.mem.zeroes(vulkan.VkPipelineColorBlendAttachmentState);
    attachment.colorWriteMask = vulkan.VK_COLOR_COMPONENT_R_BIT | vulkan.VK_COLOR_COMPONENT_G_BIT | vulkan.VK_COLOR_COMPONENT_B_BIT | vulkan.VK_COLOR_COMPONENT_A_BIT;

    var blend = std.mem.zeroes(vulkan.VkPipelineColorBlendStateCreateInfo);
    blend.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    blend.attachmentCount = 1;
    blend.pAttachments = &attachment;

    const dynamic_states = [_]vulkan.VkDynamicState{ vulkan.VK_DYNAMIC_STATE_VIEWPORT, vulkan.VK_DYNAMIC_STATE_SCISSOR };
    var dynamic = std.mem.zeroes(vulkan.VkPipelineDynamicStateCreateInfo);
    dynamic.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dynamic.dynamicStateCount = 2;
    dynamic.pDynamicStates = &dynamic_states;

    var formats = [_]vulkan.VkFormat{format};
    var rendering = std.mem.zeroes(vulkan.VkPipelineRenderingCreateInfo);
    rendering.sType = vulkan.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO;
    rendering.colorAttachmentCount = 1;
    rendering.pColorAttachmentFormats = &formats;

    var info = std.mem.zeroes(vulkan.VkGraphicsPipelineCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    info.pNext = &rendering;
    info.stageCount = 2;
    info.pStages = &stages;
    info.pVertexInputState = &vertex_input;
    info.pInputAssemblyState = &input_assembly;
    info.pViewportState = &viewport_state;
    info.pRasterizationState = &raster;
    info.pMultisampleState = &multisample;
    info.pColorBlendState = &blend;
    info.pDynamicState = &dynamic;
    info.layout = layout;

    var pipeline: vulkan.VkPipeline = null;
    check(f.create_graphics_pipelines.?(device, null, 1, &info, null, &pipeline), "Vulkan graphics pipeline error");
    return pipeline;
}

pub fn compute_barrier() void {
    var memory_barrier = std.mem.zeroes(vulkan.VkMemoryBarrier);
    memory_barrier.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_BARRIER;
    memory_barrier.srcAccessMask = vulkan.VK_ACCESS_SHADER_WRITE_BIT | vulkan.VK_ACCESS_TRANSFER_WRITE_BIT;
    memory_barrier.dstAccessMask = vulkan.VK_ACCESS_SHADER_READ_BIT | vulkan.VK_ACCESS_SHADER_WRITE_BIT | vulkan.VK_ACCESS_TRANSFER_READ_BIT | vulkan.VK_ACCESS_TRANSFER_WRITE_BIT | vulkan.VK_ACCESS_INDIRECT_COMMAND_READ_BIT;

    const stages = vulkan.VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT | vulkan.VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT | vulkan.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT | vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    f.cmd_pipeline_barrier.?(cmd, stages, stages, 0, 1, &memory_barrier, 0, null, 0, null);
}

pub fn copy_buffer(source: Buffer, target: Buffer, size: u64) void {
    copy_region(source, target, 0, size);
}

pub fn copy_region(source: Buffer, target: Buffer, offset: u64, size: u64) void {
    var region = vulkan.VkBufferCopy{ .srcOffset = offset, .dstOffset = offset, .size = size };
    f.cmd_copy_buffer.?(cmd, source.handle, target.handle, 1, &region);
}

pub const Image = struct {
    handle: vulkan.VkImage,
    memory: vulkan.VkDeviceMemory,
    view: vulkan.VkImageView,
};

pub fn create_image(width: u32, height: u32, format: vulkan.VkFormat, usage: vulkan.VkImageUsageFlags, view_type: vulkan.VkImageViewType) Image {
    var result: Image = undefined;

    var info = std.mem.zeroes(vulkan.VkImageCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    info.imageType = vulkan.VK_IMAGE_TYPE_2D;
    info.format = format;
    info.extent = .{ .width = width, .height = height, .depth = 1 };
    info.mipLevels = 1;
    info.arrayLayers = 1;
    info.samples = vulkan.VK_SAMPLE_COUNT_1_BIT;
    info.tiling = vulkan.VK_IMAGE_TILING_OPTIMAL;
    info.usage = usage;
    info.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    info.initialLayout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED;
    check(f.create_image.?(device, &info, null, &result.handle), "Vulkan image error");

    var requirements: vulkan.VkMemoryRequirements = undefined;
    f.get_image_memory_requirements.?(device, result.handle, &requirements);

    var allocate_info = std.mem.zeroes(vulkan.VkMemoryAllocateInfo);
    allocate_info.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate_info.allocationSize = requirements.size;
    allocate_info.memoryTypeIndex = find_memory_type(requirements.memoryTypeBits, vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    check(f.allocate_memory.?(device, &allocate_info, null, &result.memory), "Vulkan memory error");
    check(f.bind_image_memory.?(device, result.handle, result.memory, 0), "Vulkan bind error");

    var view_info = std.mem.zeroes(vulkan.VkImageViewCreateInfo);
    view_info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    view_info.image = result.handle;
    view_info.viewType = view_type;
    view_info.format = format;
    view_info.subresourceRange = subresource_range();
    check(f.create_image_view.?(device, &view_info, null, &result.view), "Vulkan view error");

    return result;
}

pub fn destroy_image(image: Image) void {
    f.destroy_image_view.?(device, image.view, null);
    f.destroy_image.?(device, image.handle, null);
    f.free_memory.?(device, image.memory, null);
}

pub fn subresource_range() vulkan.VkImageSubresourceRange {
    var range = std.mem.zeroes(vulkan.VkImageSubresourceRange);
    range.aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT;
    range.levelCount = 1;
    range.layerCount = 1;
    return range;
}

pub fn image_barrier(image: vulkan.VkImage, old_layout: vulkan.VkImageLayout, new_layout: vulkan.VkImageLayout, source_access: vulkan.VkAccessFlags, target_access: vulkan.VkAccessFlags, source_stage: vulkan.VkPipelineStageFlags, target_stage: vulkan.VkPipelineStageFlags) void {
    var barrier = std.mem.zeroes(vulkan.VkImageMemoryBarrier);
    barrier.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.srcAccessMask = source_access;
    barrier.dstAccessMask = target_access;
    barrier.oldLayout = old_layout;
    barrier.newLayout = new_layout;
    barrier.srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    barrier.image = image;
    barrier.subresourceRange = subresource_range();
    f.cmd_pipeline_barrier.?(cmd, source_stage, target_stage, 0, 0, null, 0, null, 1, &barrier);
}
