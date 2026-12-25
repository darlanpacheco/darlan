//! Vulkan 1.3 (dynamic rendering): textured quads, one atlas texture and one texture per image.
const std = @import("std");
const c = @import("c");
const shaders = @import("shaders");
const Font = @import("font.zig").Font;
const atlas_size = @import("font.zig").atlas_size;
const Image = @import("images.zig").Image;

pub const Quad = extern struct {
    destination: [4]f32,
    source: [4]f32,
    color: u32, // R, G, B, A bytes
};
/// Quads [first, first + count) drawn with `texture` (0 is the atlas, else an image serial).
pub const Batch = struct { texture: u64, first: u32, count: u32 };

const Buffer = struct { handle: c.VkBuffer = null, memory: c.VkDeviceMemory = null, size: u64 = 0, mapped: [*]u8 = undefined };
const Texture = struct {
    image: c.VkImage = null,
    memory: c.VkDeviceMemory = null,
    view: c.VkImageView = null,
    set: c.VkDescriptorSet = null,
    width: u32 = 0,
    height: u32 = 0,
    used: bool = false,
};
const max_textures = 1024;
const max_images_per_swapchain = 16;

fn check(result: c.VkResult) !void {
    if (result != c.VK_SUCCESS) {
        std.log.err("vulkan error {d}", .{result});
        return error.Vulkan;
    }
}

pub const Renderer = struct {
    gpa: std.mem.Allocator,
    instance: c.VkInstance = null,
    surface: c.VkSurfaceKHR = null,
    physical: c.VkPhysicalDevice = null,
    device: c.VkDevice = null,
    queue: c.VkQueue = null,
    family: u32 = 0,
    pool: c.VkCommandPool = null,
    command: c.VkCommandBuffer = null,
    upload: c.VkCommandBuffer = null,
    fence: c.VkFence = null,
    acquired: c.VkSemaphore = null,
    rendered: [max_images_per_swapchain]c.VkSemaphore = @splat(null),
    swapchain: c.VkSwapchainKHR = null,
    format: c.VkFormat = c.VK_FORMAT_B8G8R8A8_UNORM,
    extent: c.VkExtent2D = .{},
    images: [max_images_per_swapchain]c.VkImage = @splat(null),
    views: [max_images_per_swapchain]c.VkImageView = @splat(null),
    image_count: u32 = 0,
    set_layout: c.VkDescriptorSetLayout = null,
    layout: c.VkPipelineLayout = null,
    pipeline: c.VkPipeline = null,
    descriptors: c.VkDescriptorPool = null,
    sampler: c.VkSampler = null,
    quads: Buffer = .{},
    atlas: Texture = .{},
    textures: std.AutoHashMapUnmanaged(u64, Texture) = .empty,

    pub fn init(gpa: std.mem.Allocator, window: ?*c.GLFWwindow) !Renderer {
        var r: Renderer = .{ .gpa = gpa };
        var extension_count: u32 = 0;
        const extensions = c.glfwGetRequiredInstanceExtensions(&extension_count) orelse return error.NoVulkan;
        const app: c.VkApplicationInfo = .{ .sType = c.VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "dterm", .apiVersion = c.VK_API_VERSION_1_3 };
        try check(c.vkCreateInstance(&.{
            .sType = c.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
            .pApplicationInfo = &app,
            .enabledExtensionCount = extension_count,
            .ppEnabledExtensionNames = extensions,
        }, null, &r.instance));
        try check(c.glfwCreateWindowSurface(r.instance, window, null, &r.surface));

        // A terminal is light work: the integrated GPU wins when there is one.
        var devices: [16]c.VkPhysicalDevice = undefined;
        var device_count: u32 = devices.len;
        _ = c.vkEnumeratePhysicalDevices(r.instance, &device_count, &devices);
        var best: u32 = 0;
        for (devices[0..device_count]) |physical| {
            var properties: c.VkPhysicalDeviceProperties = undefined;
            c.vkGetPhysicalDeviceProperties(physical, &properties);
            const score: u32 = switch (properties.deviceType) {
                c.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 3,
                c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 2,
                else => 1,
            };
            if (score <= best or properties.apiVersion < c.VK_API_VERSION_1_3) continue;
            var families: [16]c.VkQueueFamilyProperties = undefined;
            var family_count: u32 = families.len;
            c.vkGetPhysicalDeviceQueueFamilyProperties(physical, &family_count, &families);
            for (families[0..family_count], 0..) |family, i| {
                var present: c.VkBool32 = 0;
                _ = c.vkGetPhysicalDeviceSurfaceSupportKHR(physical, @intCast(i), r.surface, &present);
                if (family.queueFlags & c.VK_QUEUE_GRAPHICS_BIT != 0 and present != 0) {
                    best = score;
                    r.physical = physical;
                    r.family = @intCast(i);
                    break;
                }
            }
        }
        if (best == 0) return error.NoVulkanDevice;

        const priority: f32 = 1;
        const queue_info: c.VkDeviceQueueCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = r.family, .queueCount = 1, .pQueuePriorities = &priority };
        var features13: c.VkPhysicalDeviceVulkan13Features = .{ .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES, .dynamicRendering = 1, .synchronization2 = 1 };
        const swapchain_extension: [*c]const u8 = "VK_KHR_swapchain";
        try check(c.vkCreateDevice(r.physical, &.{
            .sType = c.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .pNext = &features13,
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &queue_info,
            .enabledExtensionCount = 1,
            .ppEnabledExtensionNames = &swapchain_extension,
        }, null, &r.device));
        c.vkGetDeviceQueue(r.device, r.family, 0, &r.queue);

        try check(c.vkCreateCommandPool(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = c.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, .queueFamilyIndex = r.family }, null, &r.pool));
        var commands: [2]c.VkCommandBuffer = undefined;
        try check(c.vkAllocateCommandBuffers(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = r.pool, .commandBufferCount = 2 }, &commands));
        r.command = commands[0];
        r.upload = commands[1];
        try check(c.vkCreateFence(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = c.VK_FENCE_CREATE_SIGNALED_BIT }, null, &r.fence));
        const semaphore_info: c.VkSemaphoreCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
        try check(c.vkCreateSemaphore(r.device, &semaphore_info, null, &r.acquired));
        for (&r.rendered) |*semaphore| try check(c.vkCreateSemaphore(r.device, &semaphore_info, null, semaphore));

        try check(c.vkCreateSampler(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .magFilter = c.VK_FILTER_NEAREST, // no filtering, ever
            .minFilter = c.VK_FILTER_NEAREST,
            .addressModeU = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeV = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeW = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
        }, null, &r.sampler));
        const binding: c.VkDescriptorSetLayoutBinding = .{ .binding = 0, .descriptorType = c.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = 1, .stageFlags = c.VK_SHADER_STAGE_FRAGMENT_BIT };
        try check(c.vkCreateDescriptorSetLayout(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = 1, .pBindings = &binding }, null, &r.set_layout));
        const pool_size: c.VkDescriptorPoolSize = .{ .type = c.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = max_textures };
        try check(c.vkCreateDescriptorPool(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .flags = c.VK_DESCRIPTOR_POOL_CREATE_FREE_DESCRIPTOR_SET_BIT,
            .maxSets = max_textures,
            .poolSizeCount = 1,
            .pPoolSizes = &pool_size,
        }, null, &r.descriptors));

        var format_count: u32 = 64;
        var formats: [64]c.VkSurfaceFormatKHR = undefined;
        _ = c.vkGetPhysicalDeviceSurfaceFormatsKHR(r.physical, r.surface, &format_count, &formats);
        r.format = formats[0].format;
        for (formats[0..format_count]) |format| {
            if (format.format == c.VK_FORMAT_B8G8R8A8_UNORM) r.format = format.format;
        }
        try r.createPipeline();
        r.atlas = try r.createTexture(atlas_size, atlas_size);
        return r;
    }

    fn shaderModule(r: *Renderer, code: []align(4) const u8) !c.VkShaderModule {
        var module: c.VkShaderModule = null;
        try check(c.vkCreateShaderModule(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = code.len, .pCode = @ptrCast(code.ptr) }, null, &module));
        return module;
    }

    fn createPipeline(r: *Renderer) !void {
        const push: c.VkPushConstantRange = .{ .stageFlags = c.VK_SHADER_STAGE_VERTEX_BIT, .size = 8 };
        try check(c.vkCreatePipelineLayout(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .setLayoutCount = 1, .pSetLayouts = &r.set_layout, .pushConstantRangeCount = 1, .pPushConstantRanges = &push }, null, &r.layout));
        const vert = try r.shaderModule(&shaders.vert);
        defer c.vkDestroyShaderModule(r.device, vert, null);
        const frag = try r.shaderModule(&shaders.frag);
        defer c.vkDestroyShaderModule(r.device, frag, null);
        const stages = [_]c.VkPipelineShaderStageCreateInfo{
            .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = c.VK_SHADER_STAGE_VERTEX_BIT, .module = vert, .pName = "main" },
            .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = c.VK_SHADER_STAGE_FRAGMENT_BIT, .module = frag, .pName = "main" },
        };
        const binding: c.VkVertexInputBindingDescription = .{ .binding = 0, .stride = @sizeOf(Quad), .inputRate = c.VK_VERTEX_INPUT_RATE_INSTANCE };
        const attributes = [_]c.VkVertexInputAttributeDescription{
            .{ .location = 0, .format = c.VK_FORMAT_R32G32B32A32_SFLOAT, .offset = @offsetOf(Quad, "destination") },
            .{ .location = 1, .format = c.VK_FORMAT_R32G32B32A32_SFLOAT, .offset = @offsetOf(Quad, "source") },
            .{ .location = 2, .format = c.VK_FORMAT_R8G8B8A8_UNORM, .offset = @offsetOf(Quad, "color") },
        };
        const input: c.VkPipelineVertexInputStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO, .vertexBindingDescriptionCount = 1, .pVertexBindingDescriptions = &binding, .vertexAttributeDescriptionCount = attributes.len, .pVertexAttributeDescriptions = &attributes };
        const assembly: c.VkPipelineInputAssemblyStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, .topology = c.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP };
        const viewport: c.VkPipelineViewportStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1 };
        const raster: c.VkPipelineRasterizationStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, .polygonMode = c.VK_POLYGON_MODE_FILL, .lineWidth = 1 };
        const samples: c.VkPipelineMultisampleStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, .rasterizationSamples = c.VK_SAMPLE_COUNT_1_BIT };
        const attachment: c.VkPipelineColorBlendAttachmentState = .{
            .blendEnable = 1,
            .srcColorBlendFactor = c.VK_BLEND_FACTOR_ONE,
            .dstColorBlendFactor = c.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
            .srcAlphaBlendFactor = c.VK_BLEND_FACTOR_ONE,
            .dstAlphaBlendFactor = c.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
            .colorWriteMask = 0xf,
        };
        const blend: c.VkPipelineColorBlendStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, .attachmentCount = 1, .pAttachments = &attachment };
        const dynamic_states = [_]c.VkDynamicState{ c.VK_DYNAMIC_STATE_VIEWPORT, c.VK_DYNAMIC_STATE_SCISSOR };
        const dynamic: c.VkPipelineDynamicStateCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, .dynamicStateCount = dynamic_states.len, .pDynamicStates = &dynamic_states };
        const rendering: c.VkPipelineRenderingCreateInfo = .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO, .colorAttachmentCount = 1, .pColorAttachmentFormats = &r.format };
        const info: c.VkGraphicsPipelineCreateInfo = .{
            .sType = c.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &rendering,
            .stageCount = stages.len,
            .pStages = &stages,
            .pVertexInputState = &input,
            .pInputAssemblyState = &assembly,
            .pViewportState = &viewport,
            .pRasterizationState = &raster,
            .pMultisampleState = &samples,
            .pColorBlendState = &blend,
            .pDynamicState = &dynamic,
            .layout = r.layout,
        };
        try check(c.vkCreateGraphicsPipelines(r.device, null, 1, &info, null, &r.pipeline));
    }

    fn memoryType(r: *Renderer, bits: u32, flags: u32) !u32 {
        var properties: c.VkPhysicalDeviceMemoryProperties = undefined;
        c.vkGetPhysicalDeviceMemoryProperties(r.physical, &properties);
        for (0..properties.memoryTypeCount) |i| {
            if (bits & (@as(u32, 1) << @intCast(i)) != 0 and properties.memoryTypes[i].propertyFlags & flags == flags) return @intCast(i);
        }
        return error.NoMemoryType;
    }

    fn createBuffer(r: *Renderer, size: u64, usage: u32) !Buffer {
        var buffer: Buffer = .{ .size = size };
        try check(c.vkCreateBuffer(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = size, .usage = usage }, null, &buffer.handle));
        var needs: c.VkMemoryRequirements = undefined;
        c.vkGetBufferMemoryRequirements(r.device, buffer.handle, &needs);
        try check(c.vkAllocateMemory(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = needs.size,
            .memoryTypeIndex = try r.memoryType(needs.memoryTypeBits, c.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | c.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT),
        }, null, &buffer.memory));
        try check(c.vkBindBufferMemory(r.device, buffer.handle, buffer.memory, 0));
        var mapped: ?*anyopaque = null;
        try check(c.vkMapMemory(r.device, buffer.memory, 0, size, 0, &mapped));
        buffer.mapped = @ptrCast(mapped.?);
        return buffer;
    }

    fn destroyBuffer(r: *Renderer, buffer: Buffer) void {
        c.vkDestroyBuffer(r.device, buffer.handle, null);
        c.vkFreeMemory(r.device, buffer.memory, null);
    }

    fn createTexture(r: *Renderer, width: u32, height: u32) !Texture {
        var texture: Texture = .{ .width = width, .height = height };
        errdefer r.destroyTexture(texture);
        try check(c.vkCreateImage(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = c.VK_IMAGE_TYPE_2D,
            .format = c.VK_FORMAT_B8G8R8A8_UNORM,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = c.VK_SAMPLE_COUNT_1_BIT,
            .usage = c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
        }, null, &texture.image));
        var needs: c.VkMemoryRequirements = undefined;
        c.vkGetImageMemoryRequirements(r.device, texture.image, &needs);
        try check(c.vkAllocateMemory(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = needs.size, .memoryTypeIndex = try r.memoryType(needs.memoryTypeBits, c.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT) }, null, &texture.memory));
        try check(c.vkBindImageMemory(r.device, texture.image, texture.memory, 0));
        try check(c.vkCreateImageView(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = texture.image,
            .viewType = c.VK_IMAGE_VIEW_TYPE_2D,
            .format = c.VK_FORMAT_B8G8R8A8_UNORM,
            .subresourceRange = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1 },
        }, null, &texture.view));
        try check(c.vkAllocateDescriptorSets(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = r.descriptors, .descriptorSetCount = 1, .pSetLayouts = &r.set_layout }, &texture.set));
        const image_info: c.VkDescriptorImageInfo = .{ .sampler = r.sampler, .imageView = texture.view, .imageLayout = c.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
        const write: c.VkWriteDescriptorSet = .{ .sType = c.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = texture.set, .descriptorCount = 1, .descriptorType = c.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .pImageInfo = &image_info };
        c.vkUpdateDescriptorSets(r.device, 1, &write, 0, null);
        return texture;
    }

    fn destroyTexture(r: *Renderer, texture: Texture) void {
        if (texture.set != null) _ = c.vkFreeDescriptorSets(r.device, r.descriptors, 1, &texture.set);
        c.vkDestroyImageView(r.device, texture.view, null);
        c.vkDestroyImage(r.device, texture.image, null);
        c.vkFreeMemory(r.device, texture.memory, null);
    }

    fn barrier(command: c.VkCommandBuffer, image: c.VkImage, from: c.VkImageLayout, to: c.VkImageLayout) void {
        const info: c.VkImageMemoryBarrier2 = .{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
            .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
            .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
            .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
            .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
            .oldLayout = from,
            .newLayout = to,
            .srcQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
            .image = image,
            .subresourceRange = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1 },
        };
        c.vkCmdPipelineBarrier2(command, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .imageMemoryBarrierCount = 1, .pImageMemoryBarriers = &info });
    }

    fn submitAndWait(r: *Renderer, command: c.VkCommandBuffer) !void {
        try check(c.vkQueueSubmit(r.queue, 1, &.{ .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &command }, null));
        try check(c.vkQueueWaitIdle(r.queue));
    }

    /// Uploads happen rarely (new glyph, new image), so they just wait for the GPU.
    fn fill(r: *Renderer, texture: Texture, pixels: []const u8) !void {
        const staging = try r.createBuffer(pixels.len, c.VK_BUFFER_USAGE_TRANSFER_SRC_BIT);
        defer r.destroyBuffer(staging);
        @memcpy(staging.mapped[0..pixels.len], pixels);
        try check(c.vkQueueWaitIdle(r.queue));
        try check(c.vkBeginCommandBuffer(r.upload, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO }));
        barrier(r.upload, texture.image, c.VK_IMAGE_LAYOUT_UNDEFINED, c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
        const region: c.VkBufferImageCopy = .{
            .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
            .imageExtent = .{ .width = texture.width, .height = texture.height, .depth = 1 },
        };
        c.vkCmdCopyBufferToImage(r.upload, staging.handle, texture.image, c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
        barrier(r.upload, texture.image, c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, c.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
        try check(c.vkEndCommandBuffer(r.upload));
        try r.submitAndWait(r.upload);
    }

    /// Makes sure the image has a texture and keeps it alive through this frame.
    pub fn useImage(r: *Renderer, image: *const Image) !bool {
        if (r.textures.getPtr(image.serial)) |texture| {
            texture.used = true;
            return true;
        }
        var limits: c.VkPhysicalDeviceProperties = undefined;
        c.vkGetPhysicalDeviceProperties(r.physical, &limits);
        if (image.width > limits.limits.maxImageDimension2D or image.height > limits.limits.maxImageDimension2D) return false;
        if (r.textures.count() >= max_textures - 1) return false;
        var texture = try r.createTexture(image.width, image.height);
        errdefer r.destroyTexture(texture);
        try r.fill(texture, image.pixels);
        texture.used = true;
        try r.textures.put(r.gpa, image.serial, texture);
        return true;
    }

    /// Frees the textures that the last frame did not use.
    fn collect(r: *Renderer) void {
        var dead: [64]u64 = undefined;
        var count: usize = 0;
        var iterator = r.textures.iterator();
        while (iterator.next()) |entry| {
            if (!entry.value_ptr.used and count < dead.len) {
                dead[count] = entry.key_ptr.*;
                count += 1;
            }
            entry.value_ptr.used = false;
        }
        for (dead[0..count]) |key| r.destroyTexture(r.textures.fetchRemove(key).?.value);
    }

    pub fn recreateSwapchain(r: *Renderer, width: u32, height: u32) !void {
        _ = c.vkDeviceWaitIdle(r.device);
        for (r.views[0..r.image_count]) |view| c.vkDestroyImageView(r.device, view, null);
        r.image_count = 0;

        var capabilities: c.VkSurfaceCapabilitiesKHR = undefined;
        try check(c.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(r.physical, r.surface, &capabilities));
        r.extent = capabilities.currentExtent;
        if (r.extent.width == std.math.maxInt(u32)) r.extent = .{
            .width = std.math.clamp(width, capabilities.minImageExtent.width, capabilities.maxImageExtent.width),
            .height = std.math.clamp(height, capabilities.minImageExtent.height, capabilities.maxImageExtent.height),
        };
        var minimum = capabilities.minImageCount + 1;
        if (capabilities.maxImageCount != 0) minimum = @min(minimum, capabilities.maxImageCount);
        const old = r.swapchain;
        try check(c.vkCreateSwapchainKHR(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = r.surface,
            .minImageCount = minimum,
            .imageFormat = r.format,
            .imageColorSpace = c.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR,
            .imageExtent = r.extent,
            .imageArrayLayers = 1,
            .imageUsage = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
            .preTransform = capabilities.currentTransform,
            .compositeAlpha = c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
            .presentMode = c.VK_PRESENT_MODE_FIFO_KHR,
            .clipped = 1,
            .oldSwapchain = old,
        }, null, &r.swapchain));
        c.vkDestroySwapchainKHR(r.device, old, null);
        var count: u32 = max_images_per_swapchain;
        try check(c.vkGetSwapchainImagesKHR(r.device, r.swapchain, &count, &r.images));
        for (r.images[0..count], 0..) |image, i| {
            try check(c.vkCreateImageView(r.device, &.{
                .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
                .image = image,
                .viewType = c.VK_IMAGE_VIEW_TYPE_2D,
                .format = r.format,
                .subresourceRange = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1 },
            }, null, &r.views[i]));
        }
        r.image_count = count;
    }

    /// False when the swapchain is out of date and nothing was shown.
    pub fn draw(r: *Renderer, font: *Font, quads: []const Quad, batches: []const Batch, background: [3]f32) !bool {
        try check(c.vkWaitForFences(r.device, 1, &r.fence, 1, std.math.maxInt(u64)));
        if (font.dirty) {
            try r.fill(r.atlas, font.pixels);
            font.dirty = false;
        }
        r.collect();
        var index: u32 = 0;
        const acquired = c.vkAcquireNextImageKHR(r.device, r.swapchain, std.math.maxInt(u64), r.acquired, null, &index);
        if (acquired == c.VK_ERROR_OUT_OF_DATE_KHR) return false;
        if (acquired != c.VK_SUBOPTIMAL_KHR) try check(acquired);

        const bytes = std.mem.sliceAsBytes(quads);
        if (bytes.len > r.quads.size) {
            r.destroyBuffer(r.quads);
            r.quads = .{};
            r.quads = try r.createBuffer(std.math.ceilPowerOfTwoAssert(u64, @max(bytes.len, 1 << 16)), c.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT);
        }
        @memcpy(r.quads.mapped[0..bytes.len], bytes);

        const command = r.command;
        try check(c.vkBeginCommandBuffer(command, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO }));
        barrier(command, r.images[index], c.VK_IMAGE_LAYOUT_UNDEFINED, c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
        const attachment: c.VkRenderingAttachmentInfo = .{
            .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = r.views[index],
            .imageLayout = c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
            .clearValue = .{ .color = .{ .float32 = .{ background[0], background[1], background[2], 1 } } },
        };
        c.vkCmdBeginRendering(command, &.{ .sType = c.VK_STRUCTURE_TYPE_RENDERING_INFO, .renderArea = .{ .extent = r.extent }, .layerCount = 1, .colorAttachmentCount = 1, .pColorAttachments = &attachment });
        c.vkCmdBindPipeline(command, c.VK_PIPELINE_BIND_POINT_GRAPHICS, r.pipeline);
        const viewport: c.VkViewport = .{ .width = @floatFromInt(r.extent.width), .height = @floatFromInt(r.extent.height), .maxDepth = 1 };
        c.vkCmdSetViewport(command, 0, 1, &viewport);
        const scissor: c.VkRect2D = .{ .extent = r.extent };
        c.vkCmdSetScissor(command, 0, 1, &scissor);
        const size = [2]f32{ viewport.width, viewport.height };
        c.vkCmdPushConstants(command, r.layout, c.VK_SHADER_STAGE_VERTEX_BIT, 0, 8, &size);
        const offset: u64 = 0;
        c.vkCmdBindVertexBuffers(command, 0, 1, &r.quads.handle, &offset);
        for (batches) |batch| {
            if (batch.count == 0) continue;
            const texture = if (batch.texture == 0) r.atlas else r.textures.get(batch.texture) orelse continue;
            c.vkCmdBindDescriptorSets(command, c.VK_PIPELINE_BIND_POINT_GRAPHICS, r.layout, 0, 1, &texture.set, 0, null);
            c.vkCmdDraw(command, 4, batch.count, 0, batch.first);
        }
        c.vkCmdEndRendering(command);
        barrier(command, r.images[index], c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, c.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
        try check(c.vkEndCommandBuffer(command));

        try check(c.vkResetFences(r.device, 1, &r.fence));
        const stage: c.VkPipelineStageFlags = c.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        try check(c.vkQueueSubmit(r.queue, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &r.acquired,
            .pWaitDstStageMask = &stage,
            .commandBufferCount = 1,
            .pCommandBuffers = &command,
            .signalSemaphoreCount = 1,
            .pSignalSemaphores = &r.rendered[index],
        }, r.fence));
        const presented = c.vkQueuePresentKHR(r.queue, &.{
            .sType = c.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &r.rendered[index],
            .swapchainCount = 1,
            .pSwapchains = &r.swapchain,
            .pImageIndices = &index,
        });
        if (presented == c.VK_ERROR_OUT_OF_DATE_KHR or presented == c.VK_SUBOPTIMAL_KHR) return false;
        try check(presented);
        return true;
    }
};
