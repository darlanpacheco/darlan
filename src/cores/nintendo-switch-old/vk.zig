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

pub const Functions = struct {
    get_physical_device_memory_properties: vulkan.PFN_vkGetPhysicalDeviceMemoryProperties,
    get_physical_device_format_properties: vulkan.PFN_vkGetPhysicalDeviceFormatProperties,
    get_physical_device_features: vulkan.PFN_vkGetPhysicalDeviceFeatures,
    get_physical_device_properties: vulkan.PFN_vkGetPhysicalDeviceProperties,
    cmd_copy_buffer: vulkan.PFN_vkCmdCopyBuffer,
    cmd_fill_buffer: vulkan.PFN_vkCmdFillBuffer,
    cmd_dispatch: vulkan.PFN_vkCmdDispatch,
    create_compute_pipelines: vulkan.PFN_vkCreateComputePipelines,
    get_device_proc_addr: vulkan.PFN_vkGetDeviceProcAddr,
    create_command_pool: vulkan.PFN_vkCreateCommandPool,
    allocate_command_buffers: vulkan.PFN_vkAllocateCommandBuffers,
    reset_command_buffer: vulkan.PFN_vkResetCommandBuffer,
    begin_command_buffer: vulkan.PFN_vkBeginCommandBuffer,
    end_command_buffer: vulkan.PFN_vkEndCommandBuffer,
    create_fence: vulkan.PFN_vkCreateFence,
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
    create_sampler: vulkan.PFN_vkCreateSampler,
    cmd_pipeline_barrier: vulkan.PFN_vkCmdPipelineBarrier,
    cmd_clear_color_image: vulkan.PFN_vkCmdClearColorImage,
    cmd_copy_buffer_to_image: vulkan.PFN_vkCmdCopyBufferToImage,
    cmd_copy_image_to_buffer: vulkan.PFN_vkCmdCopyImageToBuffer,
    cmd_blit_image: vulkan.PFN_vkCmdBlitImage,
    cmd_copy_image: vulkan.PFN_vkCmdCopyImage,
    cmd_clear_depth_stencil_image: vulkan.PFN_vkCmdClearDepthStencilImage,
    create_buffer: vulkan.PFN_vkCreateBuffer,
    destroy_buffer: vulkan.PFN_vkDestroyBuffer,
    get_buffer_memory_requirements: vulkan.PFN_vkGetBufferMemoryRequirements,
    bind_buffer_memory: vulkan.PFN_vkBindBufferMemory,
    map_memory: vulkan.PFN_vkMapMemory,
    create_shader_module: vulkan.PFN_vkCreateShaderModule,
    destroy_shader_module: vulkan.PFN_vkDestroyShaderModule,
    destroy_pipeline: vulkan.PFN_vkDestroyPipeline,
    destroy_pipeline_layout: vulkan.PFN_vkDestroyPipelineLayout,
    create_descriptor_set_layout: vulkan.PFN_vkCreateDescriptorSetLayout,
    create_pipeline_layout: vulkan.PFN_vkCreatePipelineLayout,
    create_descriptor_pool: vulkan.PFN_vkCreateDescriptorPool,
    allocate_descriptor_sets: vulkan.PFN_vkAllocateDescriptorSets,
    update_descriptor_sets: vulkan.PFN_vkUpdateDescriptorSets,
    reset_descriptor_pool: vulkan.PFN_vkResetDescriptorPool,
    create_graphics_pipelines: vulkan.PFN_vkCreateGraphicsPipelines,
    cmd_bind_pipeline: vulkan.PFN_vkCmdBindPipeline,
    cmd_bind_descriptor_sets: vulkan.PFN_vkCmdBindDescriptorSets,
    cmd_push_constants: vulkan.PFN_vkCmdPushConstants,
    cmd_set_line_width: vulkan.PFN_vkCmdSetLineWidth,
    cmd_set_blend_constants: vulkan.PFN_vkCmdSetBlendConstants,
    cmd_set_depth_bounds: vulkan.PFN_vkCmdSetDepthBounds,
    cmd_bind_vertex_buffers: vulkan.PFN_vkCmdBindVertexBuffers,
    cmd_bind_index_buffer: vulkan.PFN_vkCmdBindIndexBuffer,
    cmd_draw: vulkan.PFN_vkCmdDraw,
    cmd_draw_indexed: vulkan.PFN_vkCmdDrawIndexed,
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

pub const Image = struct {
    handle: vulkan.VkImage,
    memory: vulkan.VkDeviceMemory,
    view: vulkan.VkImageView,
    format: vulkan.VkFormat,
    width: u32,
    height: u32,
    layout: vulkan.VkImageLayout,
};

pub var device: vulkan.VkDevice = null;
pub var queue: vulkan.VkQueue = null;
pub var physical_device: vulkan.VkPhysicalDevice = null;
pub var instance: vulkan.VkInstance = null;
pub var queue_family: u32 = 0;
pub var features: u32 = 0;
pub const FEATURE_SHADER_LAYER: u32 = 1 << 8;
pub const FEATURE_DEPTH_CLAMP: u32 = 1 << 9;
pub const FEATURE_DEPTH_BOUNDS: u32 = 1 << 10;
pub const FEATURE_LOGIC_OP: u32 = 1 << 11;
pub const FEATURE_FILL_MODE_NON_SOLID: u32 = 1 << 12;
pub const FEATURE_WIDE_LINES: u32 = 1 << 13;
pub const FEATURE_INDEPENDENT_BLEND: u32 = 1 << 14;
pub const FEATURE_SAMPLER_MINMAX: u32 = 1 << 15;
pub var f: Functions = undefined;
pub var started = false;
pub var cmd: vulkan.VkCommandBuffer = null;

var memory_properties: vulkan.VkPhysicalDeviceMemoryProperties = undefined;
var pool: vulkan.VkCommandPool = null;
pub const SLOTS: usize = 2;
var cmds: [SLOTS]vulkan.VkCommandBuffer = @splat(null);
var fences: [SLOTS]vulkan.VkFence = @splat(null);
var submitted: [SLOTS]bool = @splat(false);
pub var current: usize = 0;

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
    f.get_physical_device_format_properties = @ptrCast(get_instance(instance, "vkGetPhysicalDeviceFormatProperties"));
    f.get_physical_device_features = @ptrCast(get_instance(instance, "vkGetPhysicalDeviceFeatures"));
    f.get_physical_device_properties = @ptrCast(get_instance(instance, "vkGetPhysicalDeviceProperties"));
    f.get_device_proc_addr = @ptrCast(get_instance(instance, "vkGetDeviceProcAddr"));

    f.create_command_pool = @ptrCast(device_function("vkCreateCommandPool"));
    f.allocate_command_buffers = @ptrCast(device_function("vkAllocateCommandBuffers"));
    f.reset_command_buffer = @ptrCast(device_function("vkResetCommandBuffer"));
    f.begin_command_buffer = @ptrCast(device_function("vkBeginCommandBuffer"));
    f.end_command_buffer = @ptrCast(device_function("vkEndCommandBuffer"));
    f.create_fence = @ptrCast(device_function("vkCreateFence"));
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
    f.create_sampler = @ptrCast(device_function("vkCreateSampler"));
    f.cmd_pipeline_barrier = @ptrCast(device_function("vkCmdPipelineBarrier"));
    f.cmd_clear_color_image = @ptrCast(device_function("vkCmdClearColorImage"));
    f.cmd_copy_buffer_to_image = @ptrCast(device_function("vkCmdCopyBufferToImage"));
    f.cmd_copy_image_to_buffer = @ptrCast(device_function("vkCmdCopyImageToBuffer"));
    f.cmd_blit_image = @ptrCast(device_function("vkCmdBlitImage"));
    f.cmd_copy_buffer = @ptrCast(device_function("vkCmdCopyBuffer"));
    f.cmd_fill_buffer = @ptrCast(device_function("vkCmdFillBuffer"));
    f.cmd_dispatch = @ptrCast(device_function("vkCmdDispatch"));
    f.create_compute_pipelines = @ptrCast(device_function("vkCreateComputePipelines"));
    f.cmd_copy_image = @ptrCast(device_function("vkCmdCopyImage"));
    f.cmd_clear_depth_stencil_image = @ptrCast(device_function("vkCmdClearDepthStencilImage"));
    f.create_buffer = @ptrCast(device_function("vkCreateBuffer"));
    f.destroy_buffer = @ptrCast(device_function("vkDestroyBuffer"));
    f.get_buffer_memory_requirements = @ptrCast(device_function("vkGetBufferMemoryRequirements"));
    f.bind_buffer_memory = @ptrCast(device_function("vkBindBufferMemory"));
    f.map_memory = @ptrCast(device_function("vkMapMemory"));
    f.create_shader_module = @ptrCast(device_function("vkCreateShaderModule"));
    f.destroy_shader_module = @ptrCast(device_function("vkDestroyShaderModule"));
    f.destroy_pipeline = @ptrCast(device_function("vkDestroyPipeline"));
    f.destroy_pipeline_layout = @ptrCast(device_function("vkDestroyPipelineLayout"));
    f.create_descriptor_set_layout = @ptrCast(device_function("vkCreateDescriptorSetLayout"));
    f.create_pipeline_layout = @ptrCast(device_function("vkCreatePipelineLayout"));
    f.create_descriptor_pool = @ptrCast(device_function("vkCreateDescriptorPool"));
    f.allocate_descriptor_sets = @ptrCast(device_function("vkAllocateDescriptorSets"));
    f.update_descriptor_sets = @ptrCast(device_function("vkUpdateDescriptorSets"));
    f.reset_descriptor_pool = @ptrCast(device_function("vkResetDescriptorPool"));
    f.create_graphics_pipelines = @ptrCast(device_function("vkCreateGraphicsPipelines"));
    f.cmd_bind_pipeline = @ptrCast(device_function("vkCmdBindPipeline"));
    f.cmd_bind_descriptor_sets = @ptrCast(device_function("vkCmdBindDescriptorSets"));
    f.cmd_push_constants = @ptrCast(device_function("vkCmdPushConstants"));
    f.cmd_set_line_width = @ptrCast(device_function("vkCmdSetLineWidth"));
    f.cmd_set_blend_constants = @ptrCast(device_function("vkCmdSetBlendConstants"));
    f.cmd_set_depth_bounds = @ptrCast(device_function("vkCmdSetDepthBounds"));
    f.cmd_bind_vertex_buffers = @ptrCast(device_function("vkCmdBindVertexBuffers"));
    f.cmd_bind_index_buffer = @ptrCast(device_function("vkCmdBindIndexBuffer"));
    f.cmd_draw = @ptrCast(device_function("vkCmdDraw"));
    f.cmd_draw_indexed = @ptrCast(device_function("vkCmdDrawIndexed"));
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
    check(f.allocate_command_buffers.?(device, &allocate_info, &cmds), "Vulkan command buffer error");
    cmd = cmds[0];

    var fence_info = std.mem.zeroes(vulkan.VkFenceCreateInfo);
    fence_info.sType = vulkan.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
    for (0..SLOTS) |i| {
        check(f.create_fence.?(device, &fence_info, null, &fences[i]), "Vulkan fence error");
    }

    started = true;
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

pub var recording = false;
pub var wait_ns: u64 = 0;

fn global_barrier() void {
    var memory_barrier = std.mem.zeroes(vulkan.VkMemoryBarrier);
    memory_barrier.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_BARRIER;
    memory_barrier.srcAccessMask = vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    memory_barrier.dstAccessMask = vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    f.cmd_pipeline_barrier.?(cmd, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &memory_barrier, 0, null, 0, null);
}

pub fn wait(slot: usize) void {
    if (!submitted[slot]) {
        return;
    }
    const started_at = clock_ns();
    check(f.wait_for_fences.?(device, 1, &fences[slot], vulkan.VK_TRUE, 0xFFFFFFFFFFFFFFFF), "Vulkan wait error");
    check(f.reset_fences.?(device, 1, &fences[slot]), "Vulkan fence reset error");
    submitted[slot] = false;
    wait_ns = wait_ns + (clock_ns() - started_at);
}

pub fn wait_all() void {
    for (0..SLOTS) |i| {
        wait(i);
    }
}

pub fn begin() void {
    if (recording) {
        global_barrier();
        return;
    }
    wait(current);
    recording = true;
    cmd = cmds[current];
    check(f.reset_command_buffer.?(cmd, 0), "Vulkan reset error");
    var begin_info = std.mem.zeroes(vulkan.VkCommandBufferBeginInfo);
    begin_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    begin_info.flags = vulkan.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    check(f.begin_command_buffer.?(cmd, &begin_info), "Vulkan begin error");
    global_barrier();
}

extern "c" fn clock_gettime(clock: c_int, ts: *[2]i64) c_int;

pub fn clock_ns() u64 {
    var ts: [2]i64 = .{ 0, 0 };
    _ = clock_gettime(1, &ts);
    return @intCast(ts[0] * 1000000000 + ts[1]);
}

pub var submit_ns: u64 = 0;
pub var submit_count: u64 = 0;

pub fn submit() void {
    if (!recording) {
        return;
    }
    recording = false;
    const started_at = clock_ns();
    defer {
        submit_ns = submit_ns + (clock_ns() - started_at);
        submit_count = submit_count + 1;
    }
    check(f.end_command_buffer.?(cmd), "Vulkan end error");
    var submit_info = std.mem.zeroes(vulkan.VkSubmitInfo);
    submit_info.sType = vulkan.VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit_info.commandBufferCount = 1;
    submit_info.pCommandBuffers = &cmd;
    check(f.queue_submit.?(queue, 1, &submit_info, fences[current]), "Vulkan submit error");
    submitted[current] = true;
    current = (current + 1) % SLOTS;
}

pub fn create_buffer(size: u64, usage: vulkan.VkBufferUsageFlags) Buffer {
    var result: Buffer = undefined;
    result.size = size;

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
    allocate_info.memoryTypeIndex = find_memory_type(requirements.memoryTypeBits, vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    check(f.allocate_memory.?(device, &allocate_info, null, &result.memory), "Vulkan memory error");
    check(f.bind_buffer_memory.?(device, result.handle, result.memory, 0), "Vulkan bind error");

    var pointer: ?*anyopaque = null;
    check(f.map_memory.?(device, result.memory, 0, vulkan.VK_WHOLE_SIZE, 0, &pointer), "Vulkan map error");
    result.mapped = @ptrCast(pointer.?);
    return result;
}

pub fn create_image(width: u32, height: u32, format: vulkan.VkFormat, usage: vulkan.VkImageUsageFlags) Image {
    return create_image_swizzled(width, height, format, usage, vulkan.VK_COMPONENT_SWIZZLE_R, vulkan.VK_COMPONENT_SWIZZLE_G, vulkan.VK_COMPONENT_SWIZZLE_B, vulkan.VK_COMPONENT_SWIZZLE_A);
}

pub fn create_image_swizzled(width: u32, height: u32, format: vulkan.VkFormat, usage: vulkan.VkImageUsageFlags, r: vulkan.VkComponentSwizzle, g: vulkan.VkComponentSwizzle, b: vulkan.VkComponentSwizzle, a: vulkan.VkComponentSwizzle) Image {
    var result: Image = undefined;
    result.format = format;
    result.width = width;
    result.height = height;
    result.layout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED;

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
    check(f.allocate_memory.?(device, &allocate_info, null, &result.memory), "Vulkan image memory error");
    check(f.bind_image_memory.?(device, result.handle, result.memory, 0), "Vulkan image bind error");

    var view_info = std.mem.zeroes(vulkan.VkImageViewCreateInfo);
    view_info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    view_info.image = result.handle;
    view_info.viewType = vulkan.VK_IMAGE_VIEW_TYPE_2D;
    view_info.format = format;
    view_info.components = .{ .r = r, .g = g, .b = b, .a = a };
    view_info.subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = 0, .layerCount = 1 };
    check(f.create_image_view.?(device, &view_info, null, &result.view), "Vulkan image view error");
    return result;
}

pub fn destroy_image(image: *Image) void {
    f.destroy_image_view.?(device, image.view, null);
    f.destroy_image.?(device, image.handle, null);
    f.free_memory.?(device, image.memory, null);
}

pub fn transition(image: *Image, layout: vulkan.VkImageLayout) void {
    if (image.layout == layout) {
        return;
    }
    var barrier = std.mem.zeroes(vulkan.VkImageMemoryBarrier);
    barrier.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.srcAccessMask = vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    barrier.dstAccessMask = vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT;
    barrier.oldLayout = image.layout;
    barrier.newLayout = layout;
    barrier.srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    barrier.image = image.handle;
    barrier.subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = 0, .layerCount = 1 };
    f.cmd_pipeline_barrier.?(cmd, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, null, 0, null, 1, &barrier);
    image.layout = layout;
}

pub fn create_shader_module(words: []const u32) vulkan.VkShaderModule {
    var info = std.mem.zeroes(vulkan.VkShaderModuleCreateInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    info.codeSize = words.len * 4;
    info.pCode = words.ptr;
    var module: vulkan.VkShaderModule = null;
    check(f.create_shader_module.?(device, &info, null, &module), "Vulkan shader module error");
    return module;
}
