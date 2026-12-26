const std = @import("std");
const api = @import("platform");
const vulkan = api.global.vulkan;

const vulkan_version_1_3: u32 = (1 << 22) | (3 << 12);
const timeout_maximum: u64 = std.math.maxInt(u64);
const extent_any: u32 = std.math.maxInt(u32);

const devices_maximum = 16;
const families_maximum = 32;
const formats_maximum = 64;
const images_maximum = 8;
const present_modes_maximum = 16;

var instance: vulkan.VkInstance = null;
var surface: vulkan.VkSurfaceKHR = null;
var physical_device: vulkan.VkPhysicalDevice = null;
pub var device: vulkan.VkDevice = null;
var queue: vulkan.VkQueue = null;
var queue_secondary: vulkan.VkQueue = null;
var queue_family: u32 = 0;
var video_queue: vulkan.VkQueue = null;
var video_queue_family: u32 = 0;
var enabled_features: u32 = 0;

var command_pool: vulkan.VkCommandPool = null;
pub var command_buffer: vulkan.VkCommandBuffer = null;
var image_available: vulkan.VkSemaphore = null;
var frame_fence: vulkan.VkFence = null;

var vsync_enabled = true;
var swapchain: vulkan.VkSwapchainKHR = null;
var swapchain_format: vulkan.VkFormat = vulkan.VK_FORMAT_UNDEFINED;
var swapchain_size: [2]i32 = .{ 0, 0 };
var swapchain_dirty = false;
var images: [images_maximum]vulkan.VkImage = @splat(null);
var images_finished: [images_maximum]vulkan.VkSemaphore = @splat(null);
var images_count: u32 = 0;
var images_views: [images_maximum]vulkan.VkImageView = @splat(null);
var swapchain_extent: vulkan.VkExtent2D = .{ .width = 0, .height = 0 };

var staging_buffer: vulkan.VkBuffer = null;
var staging_memory: vulkan.VkDeviceMemory = null;
var staging_size: usize = 0;
var staging_pixels: [*]u8 = undefined;

var frame_image: vulkan.VkImage = null;
var frame_view: vulkan.VkImageView = null;
var frame_memory: vulkan.VkDeviceMemory = null;
var frame_size: [2]u32 = .{ 0, 0 };

pub const Effects = struct {
    fsr: bool = false,
    fsr_sharpening: f32 = 0.5,
    fxaa: bool = false,
    render_height: u32 = 0,
    stretch: bool = false,
};

pub const Needs = extern struct {
    extensions: ?[*]const [*:0]const u8,
    extensions_count: u32,
    features: ?*const anyopaque,
};

pub const NeedsFunction = *const fn (?*anyopaque, ?*anyopaque, ?*const anyopaque, *Needs) callconv(.c) void;

const needs_extensions_maximum = 64;
var needs_function: ?NeedsFunction = null;

pub const Context = extern struct {
    instance: ?*anyopaque,
    physical_device: ?*anyopaque,
    device: ?*anyopaque,
    queue: ?*anyopaque,
    queue_family: u32,
    features: u32,
    get_instance_proc_addr: ?*const anyopaque,
    queue_secondary: ?*anyopaque,
    video_queue: ?*anyopaque,
    video_queue_family: u32,
};

pub const FEATURE_SHADER_INT16: u32 = 1 << 0;
pub const FEATURE_STORAGE_16BIT: u32 = 1 << 1;
pub const FEATURE_STORAGE_8BIT: u32 = 1 << 2;
pub const FEATURE_SHADER_INT8: u32 = 1 << 3;
pub const FEATURE_SHADER_FLOAT16: u32 = 1 << 4;
pub const FEATURE_SUBGROUP_SIZE_CONTROL: u32 = 1 << 5;
pub const FEATURE_EXTERNAL_MEMORY_HOST: u32 = 1 << 6;
pub const FEATURE_SHADER_INT64: u32 = 1 << 7;
pub const FEATURE_SHADER_LAYER: u32 = 1 << 8;
pub const FEATURE_DEPTH_CLAMP: u32 = 1 << 9;
pub const FEATURE_DEPTH_BOUNDS: u32 = 1 << 10;
pub const FEATURE_LOGIC_OP: u32 = 1 << 11;
pub const FEATURE_FILL_MODE_NON_SOLID: u32 = 1 << 12;
pub const FEATURE_WIDE_LINES: u32 = 1 << 13;
pub const FEATURE_INDEPENDENT_BLEND: u32 = 1 << 14;
pub const FEATURE_SAMPLER_MINMAX: u32 = 1 << 15;
pub const FEATURE_VIDEO_DECODE: u32 = 1 << 16;
pub const FEATURE_VIDEO_DECODE_VP9: u32 = 1 << 17;

pub const External = struct {
    view: vulkan.VkImageView,
};

pub const Frame = struct {
    pixels: []const u32,
    width: u32,
    height: u32,
    aspect: f32,
    external: ?External = null,
    three_dimensional: bool = false,
};

pub fn set_vsync(enabled: bool) void {
    vsync_enabled = enabled;
}

fn select_present_mode() vulkan.VkPresentModeKHR {
    if (vsync_enabled) {
        return vulkan.VK_PRESENT_MODE_FIFO_KHR;
    }

    var modes: [present_modes_maximum]vulkan.VkPresentModeKHR = undefined;
    var modes_count: u32 = present_modes_maximum;
    const result = vulkan.vkGetPhysicalDeviceSurfacePresentModesKHR(physical_device, surface, &modes_count, &modes);
    if (result != vulkan.VK_SUCCESS and result != vulkan.VK_INCOMPLETE) {
        return vulkan.VK_PRESENT_MODE_FIFO_KHR;
    }

    for (modes[0..modes_count]) |mode| {
        if (mode == vulkan.VK_PRESENT_MODE_IMMEDIATE_KHR) {
            return mode;
        }
    }
    for (modes[0..modes_count]) |mode| {
        if (mode == vulkan.VK_PRESENT_MODE_MAILBOX_KHR) {
            return mode;
        }
    }
    return vulkan.VK_PRESENT_MODE_FIFO_KHR;
}

pub fn start(window: api.api, needs: ?NeedsFunction) void {
    needs_function = needs;
    create_instance();

    if (vulkan.glfwCreateWindowSurface(instance, window, null, &surface) != vulkan.VK_SUCCESS) {
        @panic("Vulkan surface error");
    }

    select_physical_device();
    create_device();
    create_frame_objects();
    api.effects.start();
}
pub fn stop() void {
    if (device == null) {
        return;
    }

    _ = vulkan.vkDeviceWaitIdle(device);

    api.effects.stop();
    destroy_staging();
    destroy_frame_image();
    destroy_swapchain_views();
    destroy_swapchain_semaphores();
    if (swapchain != null) {
        vulkan.vkDestroySwapchainKHR(device, swapchain, null);
        swapchain = null;
    }

    vulkan.vkDestroyFence(device, frame_fence, null);
    vulkan.vkDestroySemaphore(device, image_available, null);
    vulkan.vkDestroyCommandPool(device, command_pool, null);
    vulkan.vkDestroyDevice(device, null);
    vulkan.vkDestroySurfaceKHR(instance, surface, null);
    vulkan.vkDestroyInstance(instance, null);

    device = null;
    instance = null;
}

pub fn draw(window_size: [2]i32, color: [4]f32, frame: ?Frame, effects: Effects) void {
    if (window_size[0] <= 0 or window_size[1] <= 0) {
        return;
    }

    if (swapchain == null or swapchain_dirty or window_size[0] != swapchain_size[0] or window_size[1] != swapchain_size[1]) {
        create_swapchain(window_size);
    }

    if (swapchain == null) {
        return;
    }

    check(vulkan.vkWaitForFences(device, 1, &frame_fence, vulkan.VK_TRUE, timeout_maximum), "Vulkan fence error");

    var image_index: u32 = 0;
    const acquire_result = vulkan.vkAcquireNextImageKHR(device, swapchain, timeout_maximum, image_available, null, &image_index);

    if (acquire_result == vulkan.VK_ERROR_OUT_OF_DATE_KHR) {
        swapchain_dirty = true;
        return;
    }
    if (acquire_result == vulkan.VK_SUBOPTIMAL_KHR) {
        swapchain_dirty = true;
    } else {
        check(acquire_result, "Vulkan acquire error");
    }

    check(vulkan.vkResetFences(device, 1, &frame_fence), "Vulkan fence error");
    check(vulkan.vkResetCommandBuffer(command_buffer, 0), "Vulkan command error");

    if (frame) |current| {
        if (current.external == null) {
            upload_frame(current);
        }
    }

    record(image_index, color, frame, effects);

    const wait_stage: vulkan.VkPipelineStageFlags = vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;

    var submit_info = std.mem.zeroes(vulkan.VkSubmitInfo);
    submit_info.sType = vulkan.VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit_info.waitSemaphoreCount = 1;
    submit_info.pWaitSemaphores = &image_available;
    submit_info.pWaitDstStageMask = &wait_stage;
    submit_info.commandBufferCount = 1;
    submit_info.pCommandBuffers = &command_buffer;
    submit_info.signalSemaphoreCount = 1;
    submit_info.pSignalSemaphores = &images_finished[image_index];

    check(vulkan.vkQueueSubmit(queue, 1, &submit_info, frame_fence), "Vulkan submit error");

    var present_info = std.mem.zeroes(vulkan.VkPresentInfoKHR);
    present_info.sType = vulkan.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
    present_info.waitSemaphoreCount = 1;
    present_info.pWaitSemaphores = &images_finished[image_index];
    present_info.swapchainCount = 1;
    present_info.pSwapchains = &swapchain;
    present_info.pImageIndices = &image_index;

    const present_result = vulkan.vkQueuePresentKHR(queue, &present_info);

    if (present_result == vulkan.VK_ERROR_OUT_OF_DATE_KHR or present_result == vulkan.VK_SUBOPTIMAL_KHR) {
        swapchain_dirty = true;
        return;
    }

    check(present_result, "Vulkan present error");
}

pub fn check(result: vulkan.VkResult, message: []const u8) void {
    if (result != vulkan.VK_SUCCESS) {
        std.debug.print("{s}: VkResult {d}\n", .{ message, result });
        @panic(message);
    }
}

fn create_instance() void {
    var extensions_count: u32 = 0;
    const extensions = vulkan.glfwGetRequiredInstanceExtensions(&extensions_count);

    if (extensions == null) {
        @panic("Vulkan extensions error");
    }

    var application_info = std.mem.zeroes(vulkan.VkApplicationInfo);
    application_info.sType = vulkan.VK_STRUCTURE_TYPE_APPLICATION_INFO;
    application_info.pApplicationName = "frontend";
    application_info.applicationVersion = 1;
    application_info.pEngineName = "frontend";
    application_info.engineVersion = 1;
    application_info.apiVersion = vulkan_version_1_3;

    var instance_info = std.mem.zeroes(vulkan.VkInstanceCreateInfo);
    instance_info.sType = vulkan.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    instance_info.pApplicationInfo = &application_info;
    instance_info.enabledExtensionCount = extensions_count;
    instance_info.ppEnabledExtensionNames = extensions;

    check(vulkan.vkCreateInstance(&instance_info, null, &instance), "Vulkan instance error");
}

fn select_physical_device() void {
    var devices_count: u32 = devices_maximum;
    var devices: [devices_maximum]vulkan.VkPhysicalDevice = @splat(null);

    const result = vulkan.vkEnumeratePhysicalDevices(instance, &devices_count, &devices);
    if (result != vulkan.VK_SUCCESS and result != vulkan.VK_INCOMPLETE) {
        @panic("Vulkan devices error");
    }

    var best_score: i32 = 0;

    for (devices[0..devices_count]) |candidate| {
        const family = get_present_family(candidate);
        if (family < 0) {
            continue;
        }

        var properties = std.mem.zeroes(vulkan.VkPhysicalDeviceProperties);
        vulkan.vkGetPhysicalDeviceProperties(candidate, &properties);

        var score: i32 = 1;
        if (properties.deviceType == vulkan.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU) {
            score = 3;
        } else if (properties.deviceType == vulkan.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU) {
            score = 2;
        }

        if (score > best_score) {
            best_score = score;
            physical_device = candidate;
            queue_family = @intCast(family);
        }
    }

    if (physical_device == null) {
        @panic("Vulkan device error");
    }

    var properties = std.mem.zeroes(vulkan.VkPhysicalDeviceProperties);
    vulkan.vkGetPhysicalDeviceProperties(physical_device, &properties);

    const name: [*:0]const u8 = @ptrCast(&properties.deviceName);
    api.global.print(std.mem.span(name));
}

fn get_present_family(candidate: vulkan.VkPhysicalDevice) i32 {
    var families_count: u32 = families_maximum;
    var families: [families_maximum]vulkan.VkQueueFamilyProperties = undefined;

    vulkan.vkGetPhysicalDeviceQueueFamilyProperties(candidate, &families_count, &families);

    for (families[0..families_count], 0..) |family, index| {
        if (family.queueFlags & vulkan.VK_QUEUE_GRAPHICS_BIT == 0) {
            continue;
        }

        var supported: vulkan.VkBool32 = vulkan.VK_FALSE;
        check(vulkan.vkGetPhysicalDeviceSurfaceSupportKHR(candidate, @intCast(index), surface, &supported), "Vulkan surface support error");

        if (supported == vulkan.VK_TRUE) {
            return @intCast(index);
        }
    }

    return -1;
}

const external_memory_host_name = "VK_EXT_external_memory_host";

fn has_device_extension(name: []const u8) bool {
    var count: u32 = 0;
    _ = vulkan.vkEnumerateDeviceExtensionProperties(physical_device, null, &count, null);

    var properties: [256]vulkan.VkExtensionProperties = undefined;
    var capacity: u32 = 256;

    if (count < capacity) {
        capacity = count;
    }

    _ = vulkan.vkEnumerateDeviceExtensionProperties(physical_device, null, &capacity, &properties);

    for (properties[0..capacity]) |property| {
        const extension: [*:0]const u8 = @ptrCast(&property.extensionName);

        if (std.mem.eql(u8, std.mem.span(extension), name)) {
            return true;
        }
    }

    return false;
}

fn create_device() void {
    const priority: f32 = 1;

    var queue_info = std.mem.zeroes(vulkan.VkDeviceQueueCreateInfo);
    queue_info.sType = vulkan.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
    queue_info.queueFamilyIndex = queue_family;
    queue_info.queueCount = 1;
    queue_info.pQueuePriorities = &priority;

    if (needs_function) |function| {
        create_device_for_core(function, &queue_info);
        return;
    }

    var supported_11 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan11Features);
    supported_11.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES;

    var supported_12 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan12Features);
    supported_12.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
    supported_11.pNext = &supported_12;

    var supported_13 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan13Features);
    supported_13.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
    supported_12.pNext = &supported_13;

    var supported = std.mem.zeroes(vulkan.VkPhysicalDeviceFeatures2);
    supported.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
    supported.pNext = &supported_11;
    vulkan.vkGetPhysicalDeviceFeatures2(physical_device, &supported);

    var enable_11 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan11Features);
    enable_11.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES;

    var enable_12 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan12Features);
    enable_12.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
    enable_11.pNext = &enable_12;

    var enable_13 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan13Features);
    enable_13.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
    enable_13.dynamicRendering = vulkan.VK_TRUE;
    enable_13.synchronization2 = supported_13.synchronization2;
    enable_12.pNext = &enable_13;

    var enable = std.mem.zeroes(vulkan.VkPhysicalDeviceFeatures2);
    enable.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
    enable.pNext = &enable_11;

    enabled_features = 0;

    if (supported.features.shaderInt16 == vulkan.VK_TRUE) {
        enable.features.shaderInt16 = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_SHADER_INT16;
    }

    if (supported.features.imageCubeArray == vulkan.VK_TRUE) {
        enable.features.imageCubeArray = vulkan.VK_TRUE;
    }

    if (supported.features.depthClamp == vulkan.VK_TRUE) {
        enable.features.depthClamp = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_DEPTH_CLAMP;
    }
    if (supported.features.depthBounds == vulkan.VK_TRUE) {
        enable.features.depthBounds = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_DEPTH_BOUNDS;
    }
    if (supported.features.logicOp == vulkan.VK_TRUE) {
        enable.features.logicOp = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_LOGIC_OP;
    }
    if (supported.features.fillModeNonSolid == vulkan.VK_TRUE) {
        enable.features.fillModeNonSolid = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_FILL_MODE_NON_SOLID;
    }
    if (supported.features.wideLines == vulkan.VK_TRUE) {
        enable.features.wideLines = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_WIDE_LINES;
    }
    if (supported.features.independentBlend == vulkan.VK_TRUE) {
        enable.features.independentBlend = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_INDEPENDENT_BLEND;
    }
    if (supported.features.samplerAnisotropy == vulkan.VK_TRUE) {
        enable.features.samplerAnisotropy = vulkan.VK_TRUE;
    }

    if (supported.features.shaderInt64 == vulkan.VK_TRUE) {
        enable.features.shaderInt64 = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_SHADER_INT64;
    }

    if (supported_11.storageBuffer16BitAccess == vulkan.VK_TRUE) {
        enable_11.storageBuffer16BitAccess = vulkan.VK_TRUE;
        enable_11.uniformAndStorageBuffer16BitAccess = supported_11.uniformAndStorageBuffer16BitAccess;
        enabled_features = enabled_features | FEATURE_STORAGE_16BIT;
    }

    if (supported_12.storageBuffer8BitAccess == vulkan.VK_TRUE) {
        enable_12.storageBuffer8BitAccess = vulkan.VK_TRUE;
        enable_12.uniformAndStorageBuffer8BitAccess = supported_12.uniformAndStorageBuffer8BitAccess;
        enabled_features = enabled_features | FEATURE_STORAGE_8BIT;
    }

    if (supported_12.shaderInt8 == vulkan.VK_TRUE) {
        enable_12.shaderInt8 = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_SHADER_INT8;
    }

    if (supported_12.shaderFloat16 == vulkan.VK_TRUE) {
        enable_12.shaderFloat16 = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_SHADER_FLOAT16;
    }

    if (supported_12.shaderOutputLayer == vulkan.VK_TRUE and supported_12.shaderOutputViewportIndex == vulkan.VK_TRUE) {
        enable_12.shaderOutputLayer = vulkan.VK_TRUE;
        enable_12.shaderOutputViewportIndex = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_SHADER_LAYER;
    }

    if (supported_12.samplerFilterMinmax == vulkan.VK_TRUE) {
        enable_12.samplerFilterMinmax = vulkan.VK_TRUE;
        enabled_features = enabled_features | FEATURE_SAMPLER_MINMAX;
    }

    if (supported_13.subgroupSizeControl == vulkan.VK_TRUE) {
        enable_13.subgroupSizeControl = vulkan.VK_TRUE;
        enable_13.computeFullSubgroups = supported_13.computeFullSubgroups;
        enabled_features = enabled_features | FEATURE_SUBGROUP_SIZE_CONTROL;
    }

    var extensions: [7][*c]const u8 = undefined;
    var extensions_count: u32 = 0;

    extensions[0] = vulkan.VK_KHR_SWAPCHAIN_EXTENSION_NAME;
    extensions_count = 1;

    if (has_device_extension(external_memory_host_name)) {
        extensions[1] = external_memory_host_name;
        extensions_count = 2;
        enabled_features = enabled_features | FEATURE_EXTERNAL_MEMORY_HOST;
    }

    var queue_infos: [2]vulkan.VkDeviceQueueCreateInfo = undefined;
    queue_infos[0] = queue_info;
    var queue_infos_count: u32 = 1;
    video_queue = null;
    video_queue_family = 0;

    const decode_family = find_decode_family();
    var video_supported = decode_family >= 0 and supported_13.synchronization2 == vulkan.VK_TRUE;
    for (video_extension_names) |name| {
        if (!has_device_extension(std.mem.span(name))) {
            video_supported = false;
        }
    }
    if (video_supported) {
        for (video_extension_names) |name| {
            extensions[extensions_count] = name;
            extensions_count = extensions_count + 1;
        }
        video_queue_family = @intCast(decode_family);
        queue_infos[1] = queue_info;
        queue_infos[1].queueFamilyIndex = video_queue_family;
        queue_infos_count = 2;
        enabled_features = enabled_features | FEATURE_VIDEO_DECODE;
    }

    var vp9_feature = std.mem.zeroes(vulkan.VkPhysicalDeviceVideoDecodeVP9FeaturesKHR);
    vp9_feature.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_DECODE_VP9_FEATURES_KHR;
    vp9_feature.videoDecodeVP9 = vulkan.VK_TRUE;
    if (video_supported and has_device_extension("VK_KHR_video_decode_vp9")) {
        extensions[extensions_count] = "VK_KHR_video_decode_vp9";
        extensions_count = extensions_count + 1;
        enable_13.pNext = &vp9_feature;
        enabled_features = enabled_features | FEATURE_VIDEO_DECODE_VP9;
    }

    var device_info = std.mem.zeroes(vulkan.VkDeviceCreateInfo);
    device_info.sType = vulkan.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
    device_info.pNext = &enable;
    device_info.queueCreateInfoCount = queue_infos_count;
    device_info.pQueueCreateInfos = &queue_infos;
    device_info.enabledExtensionCount = extensions_count;
    device_info.ppEnabledExtensionNames = &extensions;

    check(vulkan.vkCreateDevice(physical_device, &device_info, null, &device), "Vulkan device error");

    vulkan.vkGetDeviceQueue(device, queue_family, 0, &queue);
    if (video_supported) {
        vulkan.vkGetDeviceQueue(device, video_queue_family, 0, &video_queue);
    }
}

const video_extension_names = [_][*:0]const u8{
    "VK_KHR_video_queue",
    "VK_KHR_video_decode_queue",
    "VK_KHR_video_decode_h264",
    "VK_KHR_video_decode_h265",
};

fn find_decode_family() i32 {
    var families_count: u32 = families_maximum;
    var families: [families_maximum]vulkan.VkQueueFamilyProperties = undefined;

    vulkan.vkGetPhysicalDeviceQueueFamilyProperties(physical_device, &families_count, &families);

    for (families[0..families_count], 0..) |family, index| {
        if (family.queueFlags & vulkan.VK_QUEUE_VIDEO_DECODE_BIT_KHR != 0 and index != queue_family) {
            return @intCast(index);
        }
    }
    return -1;
}

fn get_family_queue_count() u32 {
    var families_count: u32 = families_maximum;
    var families: [families_maximum]vulkan.VkQueueFamilyProperties = undefined;

    vulkan.vkGetPhysicalDeviceQueueFamilyProperties(physical_device, &families_count, &families);

    return families[queue_family].queueCount;
}

fn create_device_for_core(function: NeedsFunction, first_queue_info: *const vulkan.VkDeviceQueueCreateInfo) void {
    const priorities = [2]f32{ 1, 1 };
    var queue_info = first_queue_info.*;
    queue_info.queueCount = if (get_family_queue_count() >= 2) 2 else 1;
    queue_info.pQueuePriorities = &priorities;

    var needs = std.mem.zeroes(Needs);
    function(instance, physical_device, @ptrCast(&vulkan.vkGetInstanceProcAddr), &needs);

    var extensions: [needs_extensions_maximum][*c]const u8 = undefined;
    extensions[0] = vulkan.VK_KHR_SWAPCHAIN_EXTENSION_NAME;
    var extensions_count: u32 = 1;

    if (needs.extensions) |names| {
        if (needs.extensions_count + 1 > needs_extensions_maximum) {
            @panic("Vulkan extensions of the core are too many");
        }
        for (names[0..needs.extensions_count]) |name| {
            extensions[extensions_count] = name;
            extensions_count += 1;
        }
    }

    enabled_features = 0;

    var device_info = std.mem.zeroes(vulkan.VkDeviceCreateInfo);
    device_info.sType = vulkan.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
    device_info.pNext = needs.features;
    device_info.queueCreateInfoCount = 1;
    device_info.enabledExtensionCount = extensions_count;
    device_info.ppEnabledExtensionNames = &extensions;

    device_info.pQueueCreateInfos = &queue_info;

    check(vulkan.vkCreateDevice(physical_device, &device_info, null, &device), "Vulkan device error");

    if (queue_info.queueCount >= 2) {
        vulkan.vkGetDeviceQueue(device, queue_family, 0, &queue_secondary);
        vulkan.vkGetDeviceQueue(device, queue_family, 1, &queue);
    } else {
        vulkan.vkGetDeviceQueue(device, queue_family, 0, &queue);
        queue_secondary = queue;
    }
}

pub fn get_context() Context {
    return .{
        .instance = instance,
        .physical_device = physical_device,
        .device = device,
        .queue = queue,
        .queue_family = queue_family,
        .features = enabled_features,
        .get_instance_proc_addr = @ptrCast(&vulkan.vkGetInstanceProcAddr),
        .queue_secondary = if (queue_secondary != null) queue_secondary else queue,
        .video_queue = video_queue,
        .video_queue_family = video_queue_family,
    };
}

fn create_frame_objects() void {
    var pool_info = std.mem.zeroes(vulkan.VkCommandPoolCreateInfo);
    pool_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
    pool_info.flags = vulkan.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    pool_info.queueFamilyIndex = queue_family;

    check(vulkan.vkCreateCommandPool(device, &pool_info, null, &command_pool), "Vulkan command pool error");

    var buffer_info = std.mem.zeroes(vulkan.VkCommandBufferAllocateInfo);
    buffer_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    buffer_info.commandPool = command_pool;
    buffer_info.level = vulkan.VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    buffer_info.commandBufferCount = 1;

    check(vulkan.vkAllocateCommandBuffers(device, &buffer_info, &command_buffer), "Vulkan command buffer error");

    image_available = create_semaphore();

    var fence_info = std.mem.zeroes(vulkan.VkFenceCreateInfo);
    fence_info.sType = vulkan.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
    fence_info.flags = vulkan.VK_FENCE_CREATE_SIGNALED_BIT;

    check(vulkan.vkCreateFence(device, &fence_info, null, &frame_fence), "Vulkan fence error");
}

fn create_semaphore() vulkan.VkSemaphore {
    var semaphore_info = std.mem.zeroes(vulkan.VkSemaphoreCreateInfo);
    semaphore_info.sType = vulkan.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;

    var semaphore: vulkan.VkSemaphore = null;
    check(vulkan.vkCreateSemaphore(device, &semaphore_info, null, &semaphore), "Vulkan semaphore error");

    return semaphore;
}

fn destroy_swapchain_semaphores() void {
    for (0..images_maximum) |index| {
        if (images_finished[index] != null) {
            vulkan.vkDestroySemaphore(device, images_finished[index], null);
            images_finished[index] = null;
        }
    }
}

fn create_swapchain(window_size: [2]i32) void {
    check(vulkan.vkQueueWaitIdle(queue), "Vulkan wait error");

    var capabilities = std.mem.zeroes(vulkan.VkSurfaceCapabilitiesKHR);
    check(vulkan.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(physical_device, surface, &capabilities), "Vulkan capabilities error");

    var extent = capabilities.currentExtent;
    if (extent.width == extent_any) {
        extent.width = std.math.clamp(@as(u32, @intCast(window_size[0])), capabilities.minImageExtent.width, capabilities.maxImageExtent.width);
        extent.height = std.math.clamp(@as(u32, @intCast(window_size[1])), capabilities.minImageExtent.height, capabilities.maxImageExtent.height);
    }

    if (extent.width == 0 or extent.height == 0) {
        return;
    }

    if (capabilities.supportedUsageFlags & vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT == 0) {
        @panic("Vulkan swapchain usage error");
    }

    const format = select_surface_format();

    var image_count = capabilities.minImageCount + 1;
    if (capabilities.maxImageCount > 0 and image_count > capabilities.maxImageCount) {
        image_count = capabilities.maxImageCount;
    }
    if (image_count > images_maximum) {
        image_count = images_maximum;
    }

    const old_swapchain = swapchain;

    var swapchain_info = std.mem.zeroes(vulkan.VkSwapchainCreateInfoKHR);
    swapchain_info.sType = vulkan.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR;
    swapchain_info.surface = surface;
    swapchain_info.minImageCount = image_count;
    swapchain_info.imageFormat = format.format;
    swapchain_info.imageColorSpace = format.colorSpace;
    swapchain_info.imageExtent = extent;
    swapchain_info.imageArrayLayers = 1;
    swapchain_info.imageUsage = vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    swapchain_info.imageSharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    swapchain_info.preTransform = capabilities.currentTransform;
    swapchain_info.compositeAlpha = vulkan.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
    swapchain_info.presentMode = select_present_mode();
    swapchain_info.clipped = vulkan.VK_TRUE;
    swapchain_info.oldSwapchain = old_swapchain;

    var created: vulkan.VkSwapchainKHR = null;
    check(vulkan.vkCreateSwapchainKHR(device, &swapchain_info, null, &created), "Vulkan swapchain error");

    destroy_swapchain_views();
    if (old_swapchain != null) {
        vulkan.vkDestroySwapchainKHR(device, old_swapchain, null);
    }
    destroy_swapchain_semaphores();

    swapchain = created;
    swapchain_format = format.format;
    swapchain_size = window_size;
    swapchain_extent = extent;
    swapchain_dirty = false;

    images_count = images_maximum;
    const result = vulkan.vkGetSwapchainImagesKHR(device, swapchain, &images_count, &images);
    if (result != vulkan.VK_SUCCESS and result != vulkan.VK_INCOMPLETE) {
        @panic("Vulkan swapchain images error");
    }

    for (0..images_count) |index| {
        images_finished[index] = create_semaphore();
        images_views[index] = create_view(images[index], swapchain_format);
    }

    api.effects.set_output_format(swapchain_format);
}

pub fn create_view(image: vulkan.VkImage, format: vulkan.VkFormat) vulkan.VkImageView {
    var view_info = std.mem.zeroes(vulkan.VkImageViewCreateInfo);
    view_info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    view_info.image = image;
    view_info.viewType = vulkan.VK_IMAGE_VIEW_TYPE_2D;
    view_info.format = format;
    view_info.subresourceRange.aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT;
    view_info.subresourceRange.levelCount = 1;
    view_info.subresourceRange.layerCount = 1;

    var view: vulkan.VkImageView = null;
    check(vulkan.vkCreateImageView(device, &view_info, null, &view), "Vulkan image view error");

    return view;
}

fn destroy_swapchain_views() void {
    for (0..images_maximum) |index| {
        if (images_views[index] != null) {
            vulkan.vkDestroyImageView(device, images_views[index], null);
            images_views[index] = null;
        }
    }
}

fn select_surface_format() vulkan.VkSurfaceFormatKHR {
    var formats_count: u32 = formats_maximum;
    var formats: [formats_maximum]vulkan.VkSurfaceFormatKHR = undefined;

    const result = vulkan.vkGetPhysicalDeviceSurfaceFormatsKHR(physical_device, surface, &formats_count, &formats);
    if ((result != vulkan.VK_SUCCESS and result != vulkan.VK_INCOMPLETE) or formats_count == 0) {
        @panic("Vulkan surface formats error");
    }

    for (formats[0..formats_count]) |format| {
        if (format.format == vulkan.VK_FORMAT_B8G8R8A8_UNORM and format.colorSpace == vulkan.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) {
            return format;
        }
    }

    return formats[0];
}

fn find_memory_type(type_bits: u32, flags: u32) u32 {
    var properties = std.mem.zeroes(vulkan.VkPhysicalDeviceMemoryProperties);
    vulkan.vkGetPhysicalDeviceMemoryProperties(physical_device, &properties);

    for (0..properties.memoryTypeCount) |index| {
        const bit = @as(u32, 1) << @intCast(index);

        if (type_bits & bit != 0 and properties.memoryTypes[index].propertyFlags & flags == flags) {
            return @intCast(index);
        }
    }

    @panic("Vulkan memory type error");
}

pub fn allocate_memory(requirements: vulkan.VkMemoryRequirements, flags: u32) vulkan.VkDeviceMemory {
    var allocate_info = std.mem.zeroes(vulkan.VkMemoryAllocateInfo);
    allocate_info.sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    allocate_info.allocationSize = requirements.size;
    allocate_info.memoryTypeIndex = find_memory_type(requirements.memoryTypeBits, flags);

    var memory: vulkan.VkDeviceMemory = null;
    check(vulkan.vkAllocateMemory(device, &allocate_info, null, &memory), "Vulkan memory error");

    return memory;
}

fn destroy_staging() void {
    if (staging_buffer == null) {
        return;
    }

    vulkan.vkUnmapMemory(device, staging_memory);
    vulkan.vkDestroyBuffer(device, staging_buffer, null);
    vulkan.vkFreeMemory(device, staging_memory, null);

    staging_buffer = null;
    staging_memory = null;
    staging_size = 0;
}

fn ensure_staging(size: usize) void {
    if (size <= staging_size) {
        return;
    }

    destroy_staging();

    var buffer_info = std.mem.zeroes(vulkan.VkBufferCreateInfo);
    buffer_info.sType = vulkan.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
    buffer_info.size = size;
    buffer_info.usage = vulkan.VK_BUFFER_USAGE_TRANSFER_SRC_BIT;
    buffer_info.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;

    check(vulkan.vkCreateBuffer(device, &buffer_info, null, &staging_buffer), "Vulkan buffer error");

    var requirements = std.mem.zeroes(vulkan.VkMemoryRequirements);
    vulkan.vkGetBufferMemoryRequirements(device, staging_buffer, &requirements);

    staging_memory = allocate_memory(requirements, vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    check(vulkan.vkBindBufferMemory(device, staging_buffer, staging_memory, 0), "Vulkan buffer bind error");

    var mapped: ?*anyopaque = null;
    check(vulkan.vkMapMemory(device, staging_memory, 0, size, 0, &mapped), "Vulkan map error");

    staging_pixels = @ptrCast(mapped);
    staging_size = size;
}

fn destroy_frame_image() void {
    if (frame_image == null) {
        return;
    }

    vulkan.vkDestroyImageView(device, frame_view, null);
    vulkan.vkDestroyImage(device, frame_image, null);
    vulkan.vkFreeMemory(device, frame_memory, null);

    frame_view = null;
    frame_image = null;
    frame_memory = null;
    frame_size = .{ 0, 0 };
}

fn ensure_frame_image(width: u32, height: u32) void {
    if (frame_image != null and frame_size[0] == width and frame_size[1] == height) {
        return;
    }

    destroy_frame_image();

    var image_info = std.mem.zeroes(vulkan.VkImageCreateInfo);
    image_info.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    image_info.imageType = vulkan.VK_IMAGE_TYPE_2D;
    image_info.format = vulkan.VK_FORMAT_B8G8R8A8_UNORM;
    image_info.extent = .{ .width = width, .height = height, .depth = 1 };
    image_info.mipLevels = 1;
    image_info.arrayLayers = 1;
    image_info.samples = vulkan.VK_SAMPLE_COUNT_1_BIT;
    image_info.tiling = vulkan.VK_IMAGE_TILING_OPTIMAL;
    image_info.usage = vulkan.VK_IMAGE_USAGE_TRANSFER_DST_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT;
    image_info.sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE;
    image_info.initialLayout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED;

    check(vulkan.vkCreateImage(device, &image_info, null, &frame_image), "Vulkan image error");

    var requirements = std.mem.zeroes(vulkan.VkMemoryRequirements);
    vulkan.vkGetImageMemoryRequirements(device, frame_image, &requirements);

    frame_memory = allocate_memory(requirements, vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    check(vulkan.vkBindImageMemory(device, frame_image, frame_memory, 0), "Vulkan image bind error");

    frame_view = create_view(frame_image, vulkan.VK_FORMAT_B8G8R8A8_UNORM);
    frame_size = .{ width, height };
}

fn upload_frame(frame: Frame) void {
    const size = @as(usize, frame.width) * @as(usize, frame.height) * 4;

    ensure_staging(size);
    ensure_frame_image(frame.width, frame.height);

    const source: [*]const u8 = @ptrCast(frame.pixels.ptr);
    @memcpy(staging_pixels[0..size], source[0..size]);
}

fn get_target_area(aspect: f32, stretch: bool) [4]i32 {
    if (stretch) {
        return .{ 0, 0, @intCast(swapchain_extent.width), @intCast(swapchain_extent.height) };
    }

    const target_width: f32 = @floatFromInt(swapchain_extent.width);
    const target_height: f32 = @floatFromInt(swapchain_extent.height);

    var width = target_height * aspect;
    var height = target_height;

    if (width > target_width) {
        width = target_width;
        height = target_width / aspect;
    }

    const left: i32 = @intFromFloat(@floor((target_width - width) / 2));
    const top: i32 = @intFromFloat(@floor((target_height - height) / 2));

    return .{ left, top, left + @as(i32, @intFromFloat(@round(width))), top + @as(i32, @intFromFloat(@round(height))) };
}

fn record(image_index: u32, color: [4]f32, frame: ?Frame, effects: Effects) void {
    var begin_info = std.mem.zeroes(vulkan.VkCommandBufferBeginInfo);
    begin_info.sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    begin_info.flags = vulkan.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;

    check(vulkan.vkBeginCommandBuffer(command_buffer, &begin_info), "Vulkan command begin error");

    const image = images[image_index];
    const output: api.effects.Output = .{
        .view = images_views[image_index],
        .width = swapchain_extent.width,
        .height = swapchain_extent.height,
        .color = color,
    };

    image_barrier(
        image,
        vulkan.VK_IMAGE_LAYOUT_UNDEFINED,
        vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        0,
        vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
        vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
    );

    if (frame) |current| {
        var source_view = frame_view;

        if (current.external) |external| {
            source_view = external.view;
        } else {
            record_upload(current);
        }

        const area = get_target_area(current.aspect, effects.stretch);
        const source: api.effects.Source = .{
            .view = source_view,
            .width = current.width,
            .height = current.height,
            .height_limit = if (current.three_dimensional) effects.render_height else 0,
        };

        api.effects.record(source, output, area, effects);
    } else {
        api.effects.record_clear(output);
    }

    image_barrier(
        image,
        vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        vulkan.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
        vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
        0,
        vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        vulkan.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,
    );

    check(vulkan.vkEndCommandBuffer(command_buffer), "Vulkan command end error");
}

fn record_upload(frame: Frame) void {
    var layers = std.mem.zeroes(vulkan.VkImageSubresourceLayers);
    layers.aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT;
    layers.layerCount = 1;

    image_barrier(
        frame_image,
        vulkan.VK_IMAGE_LAYOUT_UNDEFINED,
        vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        0,
        vulkan.VK_ACCESS_TRANSFER_WRITE_BIT,
        vulkan.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
        vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT,
    );

    var copy_region = std.mem.zeroes(vulkan.VkBufferImageCopy);
    copy_region.imageSubresource = layers;
    copy_region.imageExtent = .{ .width = frame.width, .height = frame.height, .depth = 1 };

    vulkan.vkCmdCopyBufferToImage(command_buffer, staging_buffer, frame_image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &copy_region);

    image_barrier(
        frame_image,
        vulkan.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        vulkan.VK_ACCESS_TRANSFER_WRITE_BIT,
        vulkan.VK_ACCESS_SHADER_READ_BIT,
        vulkan.VK_PIPELINE_STAGE_TRANSFER_BIT,
        vulkan.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT,
    );
}

pub fn image_barrier(
    image: vulkan.VkImage,
    old_layout: vulkan.VkImageLayout,
    new_layout: vulkan.VkImageLayout,
    source_access: vulkan.VkAccessFlags,
    target_access: vulkan.VkAccessFlags,
    source_stage: vulkan.VkPipelineStageFlags,
    target_stage: vulkan.VkPipelineStageFlags,
) void {
    var barrier = std.mem.zeroes(vulkan.VkImageMemoryBarrier);
    barrier.sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.srcAccessMask = source_access;
    barrier.dstAccessMask = target_access;
    barrier.oldLayout = old_layout;
    barrier.newLayout = new_layout;
    barrier.srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED;
    barrier.image = image;
    barrier.subresourceRange.aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT;
    barrier.subresourceRange.levelCount = 1;
    barrier.subresourceRange.layerCount = 1;

    vulkan.vkCmdPipelineBarrier(command_buffer, source_stage, target_stage, 0, 0, null, 0, null, 1, &barrier);
}
