const std = @import("std");
const vulkan = @import("vulkan");
const h264 = @import("h264.zig");
const h265 = @import("h265.zig");
const vp9 = @import("vp9.zig");
const types = @import("types.zig");

pub const Context = struct {
    instance: vulkan.VkInstance,
    physical_device: vulkan.VkPhysicalDevice,
    device: vulkan.VkDevice,
    queue: vulkan.VkQueue,
    queue_family: u32,
    graphics_family: u32,
    get_instance_proc_addr: vulkan.PFN_vkGetInstanceProcAddr,
};

const Functions = struct {
    get_device_proc_addr: vulkan.PFN_vkGetDeviceProcAddr,
    get_capabilities: vulkan.PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR,
    get_formats: vulkan.PFN_vkGetPhysicalDeviceVideoFormatPropertiesKHR,
    get_memory_properties: vulkan.PFN_vkGetPhysicalDeviceMemoryProperties,
    create_session: vulkan.PFN_vkCreateVideoSessionKHR,
    destroy_session: vulkan.PFN_vkDestroyVideoSessionKHR,
    get_session_memory: vulkan.PFN_vkGetVideoSessionMemoryRequirementsKHR,
    bind_session_memory: vulkan.PFN_vkBindVideoSessionMemoryKHR,
    create_parameters: vulkan.PFN_vkCreateVideoSessionParametersKHR,
    destroy_parameters: vulkan.PFN_vkDestroyVideoSessionParametersKHR,
    update_parameters: vulkan.PFN_vkUpdateVideoSessionParametersKHR,
    cmd_begin_coding: vulkan.PFN_vkCmdBeginVideoCodingKHR,
    cmd_end_coding: vulkan.PFN_vkCmdEndVideoCodingKHR,
    cmd_control_coding: vulkan.PFN_vkCmdControlVideoCodingKHR,
    cmd_decode: vulkan.PFN_vkCmdDecodeVideoKHR,
    create_image: vulkan.PFN_vkCreateImage,
    destroy_image: vulkan.PFN_vkDestroyImage,
    get_image_memory: vulkan.PFN_vkGetImageMemoryRequirements,
    allocate_memory: vulkan.PFN_vkAllocateMemory,
    free_memory: vulkan.PFN_vkFreeMemory,
    bind_image_memory: vulkan.PFN_vkBindImageMemory,
    create_view: vulkan.PFN_vkCreateImageView,
    destroy_view: vulkan.PFN_vkDestroyImageView,
    create_buffer: vulkan.PFN_vkCreateBuffer,
    destroy_buffer: vulkan.PFN_vkDestroyBuffer,
    get_buffer_memory: vulkan.PFN_vkGetBufferMemoryRequirements,
    bind_buffer_memory: vulkan.PFN_vkBindBufferMemory,
    map_memory: vulkan.PFN_vkMapMemory,
    create_pool: vulkan.PFN_vkCreateCommandPool,
    destroy_pool: vulkan.PFN_vkDestroyCommandPool,
    allocate_commands: vulkan.PFN_vkAllocateCommandBuffers,
    begin_commands: vulkan.PFN_vkBeginCommandBuffer,
    end_commands: vulkan.PFN_vkEndCommandBuffer,
    reset_commands: vulkan.PFN_vkResetCommandBuffer,
    cmd_barrier: vulkan.PFN_vkCmdPipelineBarrier2,
    cmd_copy_image: vulkan.PFN_vkCmdCopyImageToBuffer,
    create_fence: vulkan.PFN_vkCreateFence,
    destroy_fence: vulkan.PFN_vkDestroyFence,
    wait_fences: vulkan.PFN_vkWaitForFences,
    reset_fences: vulkan.PFN_vkResetFences,
    queue_submit: vulkan.PFN_vkQueueSubmit,
};

pub const slice_offsets_maximum = 256;
pub const bitstream_size: usize = 8 << 20;

pub const codec_h264: u32 = 0;
pub const codec_h265: u32 = 1;
pub const codec_vp9: u32 = 2;

pub const Frame = struct {
    slot: usize,
    poc: i32,
    reference: bool,
    shown: bool,
};

const Request = struct {
    slot: usize,
    used: usize,
    slice_count: u32,
    ref_count: usize,
    ref_slots: [17]u32,
    ref_next: [17]?*const anyopaque,
    setup_next: ?*const anyopaque,
    picture_next: ?*const anyopaque,
};

pub const Decoder = struct {
    context: Context,
    f: Functions,
    codec: u32,
    parameters: *h264.Parameters,
    state: h264.State,
    parameters265: *h265.Parameters,
    state265: h265.State,
    state_vp9: vp9.State,
    vp9_width: u32,
    vp9_height: u32,
    sent_vps: [h265.vps_maximum]bool,
    sent_sps265: [h265.sps_maximum]bool,
    sent_pps265: [h265.pps_maximum]bool,
    length_size: usize,
    session: vulkan.VkVideoSessionKHR,
    session_parameters: vulkan.VkVideoSessionParametersKHR,
    session_memory: [16]vulkan.VkDeviceMemory,
    session_memory_count: usize,
    update_count: u32,
    sent_sps: [h264.sps_maximum]bool,
    sent_pps: [h264.pps_maximum]bool,
    image: vulkan.VkImage,
    image_memory: vulkan.VkDeviceMemory,
    views: [h264.slots_maximum]vulkan.VkImageView,
    slot_count: usize,
    format: vulkan.VkFormat,
    coded_width: u32,
    coded_height: u32,
    image_width: u32,
    image_height: u32,
    bitstream: vulkan.VkBuffer,
    bitstream_memory: vulkan.VkDeviceMemory,
    bitstream_pointer: [*]u8,
    offset_alignment: u64,
    size_alignment: u64,
    readback: vulkan.VkBuffer,
    readback_memory: vulkan.VkDeviceMemory,
    readback_pointer: [*]u8,
    pool: vulkan.VkCommandPool,
    commands: vulkan.VkCommandBuffer,
    fence: vulkan.VkFence,
    started: bool,
    max_references: u32,
    sps_id: usize,
};

fn ok(result: vulkan.VkResult) bool {
    return result == vulkan.VK_SUCCESS;
}

fn align_up(value: u64, alignment: u64) u64 {
    if (alignment <= 1) {
        return value;
    }
    return (value + alignment - 1) / alignment * alignment;
}

fn load_device(decoder: *Decoder) void {
    const get = decoder.f.get_device_proc_addr.?;
    const device = decoder.context.device;
    decoder.f.create_session = @ptrCast(get(device, "vkCreateVideoSessionKHR"));
    decoder.f.destroy_session = @ptrCast(get(device, "vkDestroyVideoSessionKHR"));
    decoder.f.get_session_memory = @ptrCast(get(device, "vkGetVideoSessionMemoryRequirementsKHR"));
    decoder.f.bind_session_memory = @ptrCast(get(device, "vkBindVideoSessionMemoryKHR"));
    decoder.f.create_parameters = @ptrCast(get(device, "vkCreateVideoSessionParametersKHR"));
    decoder.f.destroy_parameters = @ptrCast(get(device, "vkDestroyVideoSessionParametersKHR"));
    decoder.f.update_parameters = @ptrCast(get(device, "vkUpdateVideoSessionParametersKHR"));
    decoder.f.cmd_begin_coding = @ptrCast(get(device, "vkCmdBeginVideoCodingKHR"));
    decoder.f.cmd_end_coding = @ptrCast(get(device, "vkCmdEndVideoCodingKHR"));
    decoder.f.cmd_control_coding = @ptrCast(get(device, "vkCmdControlVideoCodingKHR"));
    decoder.f.cmd_decode = @ptrCast(get(device, "vkCmdDecodeVideoKHR"));
    decoder.f.create_image = @ptrCast(get(device, "vkCreateImage"));
    decoder.f.destroy_image = @ptrCast(get(device, "vkDestroyImage"));
    decoder.f.get_image_memory = @ptrCast(get(device, "vkGetImageMemoryRequirements"));
    decoder.f.allocate_memory = @ptrCast(get(device, "vkAllocateMemory"));
    decoder.f.free_memory = @ptrCast(get(device, "vkFreeMemory"));
    decoder.f.bind_image_memory = @ptrCast(get(device, "vkBindImageMemory"));
    decoder.f.create_view = @ptrCast(get(device, "vkCreateImageView"));
    decoder.f.destroy_view = @ptrCast(get(device, "vkDestroyImageView"));
    decoder.f.create_buffer = @ptrCast(get(device, "vkCreateBuffer"));
    decoder.f.destroy_buffer = @ptrCast(get(device, "vkDestroyBuffer"));
    decoder.f.get_buffer_memory = @ptrCast(get(device, "vkGetBufferMemoryRequirements"));
    decoder.f.bind_buffer_memory = @ptrCast(get(device, "vkBindBufferMemory"));
    decoder.f.map_memory = @ptrCast(get(device, "vkMapMemory"));
    decoder.f.create_pool = @ptrCast(get(device, "vkCreateCommandPool"));
    decoder.f.destroy_pool = @ptrCast(get(device, "vkDestroyCommandPool"));
    decoder.f.allocate_commands = @ptrCast(get(device, "vkAllocateCommandBuffers"));
    decoder.f.begin_commands = @ptrCast(get(device, "vkBeginCommandBuffer"));
    decoder.f.end_commands = @ptrCast(get(device, "vkEndCommandBuffer"));
    decoder.f.reset_commands = @ptrCast(get(device, "vkResetCommandBuffer"));
    decoder.f.cmd_barrier = @ptrCast(get(device, "vkCmdPipelineBarrier2"));
    decoder.f.cmd_copy_image = @ptrCast(get(device, "vkCmdCopyImageToBuffer"));
    decoder.f.create_fence = @ptrCast(get(device, "vkCreateFence"));
    decoder.f.destroy_fence = @ptrCast(get(device, "vkDestroyFence"));
    decoder.f.wait_fences = @ptrCast(get(device, "vkWaitForFences"));
    decoder.f.reset_fences = @ptrCast(get(device, "vkResetFences"));
    decoder.f.queue_submit = @ptrCast(get(device, "vkQueueSubmit"));
}

fn memory_type(decoder: *Decoder, bits: u32, wanted: u32) ?u32 {
    var properties = std.mem.zeroes(vulkan.VkPhysicalDeviceMemoryProperties);
    decoder.f.get_memory_properties.?(decoder.context.physical_device, &properties);
    for (0..properties.memoryTypeCount) |index| {
        if (bits & (@as(u32, 1) << @as(u5, @intCast(index))) != 0 and properties.memoryTypes[index].propertyFlags & wanted == wanted) {
            return @intCast(index);
        }
    }
    return null;
}

fn allocate(decoder: *Decoder, requirements: vulkan.VkMemoryRequirements, wanted: u32) ?vulkan.VkDeviceMemory {
    const index = if (memory_type(decoder, requirements.memoryTypeBits, wanted)) |value| value else return null;
    var info = vulkan.VkMemoryAllocateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = requirements.size, .memoryTypeIndex = index };
    var memory: vulkan.VkDeviceMemory = null;
    if (!ok(decoder.f.allocate_memory.?(decoder.context.device, &info, null, &memory))) {
        return null;
    }
    return memory;
}

fn create_buffer(decoder: *Decoder, size: u64, usage: u32, profile_list: ?*const anyopaque, wanted: u32, shared: bool, buffer: *vulkan.VkBuffer, memory: *vulkan.VkDeviceMemory, pointer: *[*]u8) bool {
    const families = [2]u32{ decoder.context.queue_family, decoder.context.graphics_family };
    const concurrent = shared and decoder.context.graphics_family != decoder.context.queue_family;
    var info = vulkan.VkBufferCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .pNext = profile_list, .size = size, .usage = usage, .sharingMode = if (concurrent) vulkan.VK_SHARING_MODE_CONCURRENT else vulkan.VK_SHARING_MODE_EXCLUSIVE, .queueFamilyIndexCount = if (concurrent) 2 else 0, .pQueueFamilyIndices = if (concurrent) &families else null };
    if (!ok(decoder.f.create_buffer.?(decoder.context.device, &info, null, buffer))) {
        return false;
    }
    var requirements = std.mem.zeroes(vulkan.VkMemoryRequirements);
    decoder.f.get_buffer_memory.?(decoder.context.device, buffer.*, &requirements);
    memory.* = if (allocate(decoder, requirements, wanted)) |value| value else return false;
    if (!ok(decoder.f.bind_buffer_memory.?(decoder.context.device, buffer.*, memory.*, 0))) {
        return false;
    }
    var mapped: ?*anyopaque = null;
    if (!ok(decoder.f.map_memory.?(decoder.context.device, memory.*, 0, size, 0, &mapped))) {
        return false;
    }
    pointer.* = @ptrCast(mapped.?);
    return true;
}

fn parse_config(decoder: *Decoder, config: []const u8) bool {
    if (config.len < 7) {
        return false;
    }
    decoder.length_size = (config[4] & 3) + 1;
    const sps_count = config[5] & 31;
    var position: usize = 6;
    for (0..sps_count) |_| {
        if (position + 2 > config.len) {
            return false;
        }
        const length = std.mem.readInt(u16, config[position..][0..2], .big);
        if (position + 2 + length > config.len or !h264.parse_sps(decoder.parameters, config[position + 2 ..][0..length])) {
            return false;
        }
        position = position + 2 + length;
    }
    if (position >= config.len) {
        return false;
    }
    const pps_count = config[position];
    position = position + 1;
    for (0..pps_count) |_| {
        if (position + 2 > config.len) {
            return false;
        }
        const length = std.mem.readInt(u16, config[position..][0..2], .big);
        if (position + 2 + length > config.len or !h264.parse_pps(decoder.parameters, config[position + 2 ..][0..length])) {
            return false;
        }
        position = position + 2 + length;
    }
    return true;
}

fn send_parameters(decoder: *Decoder, creating: bool) bool {
    var sps_list: [h264.sps_maximum]types.Sps = undefined;
    var pps_list: [h264.pps_maximum]types.Pps = undefined;
    var sps_count: u32 = 0;
    var pps_count: u32 = 0;
    for (0..h264.sps_maximum) |index| {
        if (decoder.parameters.sps[index].present and !decoder.sent_sps[index]) {
            sps_list[sps_count] = decoder.parameters.sps[index].std;
            sps_count = sps_count + 1;
            decoder.sent_sps[index] = true;
        }
    }
    for (0..h264.pps_maximum) |index| {
        if (decoder.parameters.pps[index].present and !decoder.sent_pps[index]) {
            pps_list[pps_count] = decoder.parameters.pps[index].std;
            pps_count = pps_count + 1;
            decoder.sent_pps[index] = true;
        }
    }
    if (sps_count == 0 and pps_count == 0 and !creating) {
        return true;
    }
    var add = vulkan.VkVideoDecodeH264SessionParametersAddInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_SESSION_PARAMETERS_ADD_INFO_KHR,
        .stdSPSCount = sps_count,
        .pStdSPSs = @ptrCast(&sps_list),
        .stdPPSCount = pps_count,
        .pStdPPSs = @ptrCast(&pps_list),
    };
    if (creating) {
        var create = vulkan.VkVideoDecodeH264SessionParametersCreateInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .maxStdSPSCount = h264.sps_maximum,
            .maxStdPPSCount = h264.pps_maximum,
            .pParametersAddInfo = &add,
        };
        var info = vulkan.VkVideoSessionParametersCreateInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .pNext = &create,
            .videoSession = decoder.session,
        };
        return ok(decoder.f.create_parameters.?(decoder.context.device, &info, null, &decoder.session_parameters));
    }
    decoder.update_count = decoder.update_count + 1;
    var update = vulkan.VkVideoSessionParametersUpdateInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_UPDATE_INFO_KHR,
        .pNext = &add,
        .updateSequenceCount = decoder.update_count,
    };
    return ok(decoder.f.update_parameters.?(decoder.context.device, decoder.session_parameters, &update));
}

fn parse_config265(decoder: *Decoder, config: []const u8) bool {
    if (config.len < 23) {
        return false;
    }
    decoder.length_size = (config[21] & 3) + 1;
    const arrays = config[22];
    var position: usize = 23;
    for (0..arrays) |_| {
        if (position + 3 > config.len) {
            return false;
        }
        const kind = config[position] & 63;
        const count = std.mem.readInt(u16, config[position + 1 ..][0..2], .big);
        position = position + 3;
        for (0..count) |_| {
            if (position + 2 > config.len) {
                return false;
            }
            const length = std.mem.readInt(u16, config[position..][0..2], .big);
            if (position + 2 + length > config.len) {
                return false;
            }
            const nal = config[position + 2 ..][0..length];
            position = position + 2 + length;
            if (kind == 32) {
                if (!h265.parse_vps(decoder.parameters265, nal)) {
                    return false;
                }
            } else if (kind == 33) {
                if (!h265.parse_sps(decoder.parameters265, nal)) {
                    return false;
                }
            } else if (kind == 34) {
                if (!h265.parse_pps(decoder.parameters265, nal)) {
                    return false;
                }
            }
        }
    }
    return true;
}

fn send_parameters265(decoder: *Decoder, creating: bool) bool {
    var vps_list: [h265.vps_maximum]types.H265Vps = undefined;
    var sps_list: [h265.sps_maximum]types.H265Sps = undefined;
    var pps_list: [h265.pps_maximum]types.H265Pps = undefined;
    var vps_count: u32 = 0;
    var sps_count: u32 = 0;
    var pps_count: u32 = 0;
    for (0..h265.vps_maximum) |index| {
        if (decoder.parameters265.vps[index].present and !decoder.sent_vps[index]) {
            vps_list[vps_count] = decoder.parameters265.vps[index].std;
            vps_count = vps_count + 1;
            decoder.sent_vps[index] = true;
        }
    }
    for (0..h265.sps_maximum) |index| {
        if (decoder.parameters265.sps[index].present and !decoder.sent_sps265[index]) {
            sps_list[sps_count] = decoder.parameters265.sps[index].std;
            sps_count = sps_count + 1;
            decoder.sent_sps265[index] = true;
        }
    }
    for (0..h265.pps_maximum) |index| {
        if (decoder.parameters265.pps[index].present and !decoder.sent_pps265[index]) {
            pps_list[pps_count] = decoder.parameters265.pps[index].std;
            pps_count = pps_count + 1;
            decoder.sent_pps265[index] = true;
        }
    }
    if (vps_count == 0 and sps_count == 0 and pps_count == 0 and !creating) {
        return true;
    }
    var add = vulkan.VkVideoDecodeH265SessionParametersAddInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_SESSION_PARAMETERS_ADD_INFO_KHR,
        .stdVPSCount = vps_count,
        .pStdVPSs = @ptrCast(&vps_list),
        .stdSPSCount = sps_count,
        .pStdSPSs = @ptrCast(&sps_list),
        .stdPPSCount = pps_count,
        .pStdPPSs = @ptrCast(&pps_list),
    };
    if (creating) {
        var create = vulkan.VkVideoDecodeH265SessionParametersCreateInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .maxStdVPSCount = h265.vps_maximum,
            .maxStdSPSCount = h265.sps_maximum,
            .maxStdPPSCount = h265.pps_maximum,
            .pParametersAddInfo = &add,
        };
        var info = vulkan.VkVideoSessionParametersCreateInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_CREATE_INFO_KHR,
            .pNext = &create,
            .videoSession = decoder.session,
        };
        return ok(decoder.f.create_parameters.?(decoder.context.device, &info, null, &decoder.session_parameters));
    }
    decoder.update_count = decoder.update_count + 1;
    var update = vulkan.VkVideoSessionParametersUpdateInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_SESSION_PARAMETERS_UPDATE_INFO_KHR,
        .pNext = &add,
        .updateSequenceCount = decoder.update_count,
    };
    return ok(decoder.f.update_parameters.?(decoder.context.device, decoder.session_parameters, &update));
}

pub fn open(decoder: *Decoder, context: Context, codec: u32, config: []const u8) bool {
    decoder.* = undefined;
    decoder.context = context;
    decoder.codec = codec;
    decoder.sent_vps = std.mem.zeroes([h265.vps_maximum]bool);
    decoder.sent_sps265 = std.mem.zeroes([h265.sps_maximum]bool);
    decoder.sent_pps265 = std.mem.zeroes([h265.pps_maximum]bool);
    decoder.f = std.mem.zeroes(Functions);
    decoder.session = null;
    decoder.session_parameters = null;
    decoder.session_memory = std.mem.zeroes([16]vulkan.VkDeviceMemory);
    decoder.session_memory_count = 0;
    decoder.slot_count = 0;
    decoder.update_count = 0;
    decoder.sent_sps = std.mem.zeroes([h264.sps_maximum]bool);
    decoder.sent_pps = std.mem.zeroes([h264.pps_maximum]bool);
    decoder.image = null;
    decoder.image_memory = null;
    decoder.views = std.mem.zeroes([h264.slots_maximum]vulkan.VkImageView);
    decoder.bitstream = null;
    decoder.bitstream_memory = null;
    decoder.readback = null;
    decoder.readback_memory = null;
    decoder.pool = null;
    decoder.commands = null;
    decoder.fence = null;
    decoder.started = false;
    const parameters = if (std.heap.page_allocator.create(h264.Parameters)) |value| value else |_| return false;
    parameters.* = std.mem.zeroes(h264.Parameters);
    decoder.parameters = parameters;
    const parameters265 = if (std.heap.page_allocator.create(h265.Parameters)) |value| value else |_| return false;
    parameters265.* = std.mem.zeroes(h265.Parameters);
    decoder.parameters265 = parameters265;

    decoder.f.get_device_proc_addr = @ptrCast(context.get_instance_proc_addr.?(context.instance, "vkGetDeviceProcAddr"));
    decoder.f.get_capabilities = @ptrCast(context.get_instance_proc_addr.?(context.instance, "vkGetPhysicalDeviceVideoCapabilitiesKHR"));
    decoder.f.get_formats = @ptrCast(context.get_instance_proc_addr.?(context.instance, "vkGetPhysicalDeviceVideoFormatPropertiesKHR"));
    decoder.f.get_memory_properties = @ptrCast(context.get_instance_proc_addr.?(context.instance, "vkGetPhysicalDeviceMemoryProperties"));
    load_device(decoder);

    var coded_width: u32 = 0;
    var coded_height: u32 = 0;
    var profile_idc: u32 = 0;
    var dpb_slots: usize = 0;
    var reference_frames: u32 = 0;
    if (codec == codec_h264) {
        if (!parse_config(decoder, config)) {
            return false;
        }
        var sps_index: usize = h264.sps_maximum;
        for (0..h264.sps_maximum) |index| {
            if (decoder.parameters.sps[index].present) {
                sps_index = index;
                break;
            }
        }
        if (sps_index == h264.sps_maximum) {
            return false;
        }
        decoder.sps_id = sps_index;
        const sps = &decoder.parameters.sps[sps_index];
        coded_width = sps.coded_width;
        coded_height = sps.coded_height;
        profile_idc = @intCast(sps.std.profile_idc);
        dpb_slots = @as(usize, sps.std.max_num_ref_frames) + 1;
        reference_frames = sps.std.max_num_ref_frames;
    } else if (codec == codec_vp9) {
        vp9.reset(&decoder.state_vp9);
        var parts: [vp9.frames_maximum]vp9.Part = undefined;
        const count = vp9.split(config, &parts);
        var first_header: vp9.Header = undefined;
        if (count == 0 or !vp9.parse(&decoder.state_vp9, config[parts[0].offset..][0..parts[0].size], &first_header) or !first_header.key) {
            return false;
        }
        vp9.reset(&decoder.state_vp9);
        if (first_header.profile != 0) {
            return false;
        }
        decoder.vp9_width = first_header.width;
        decoder.vp9_height = first_header.height;
        coded_width = first_header.width + (first_header.width & 1);
        coded_height = first_header.height + (first_header.height & 1);
        profile_idc = first_header.profile;
        dpb_slots = vp9.slots_maximum;
        reference_frames = 3;
    } else {
        if (!parse_config265(decoder, config)) {
            return false;
        }
        var sps_index: usize = h265.sps_maximum;
        for (0..h265.sps_maximum) |index| {
            if (decoder.parameters265.sps[index].present) {
                sps_index = index;
                break;
            }
        }
        if (sps_index == h265.sps_maximum) {
            return false;
        }
        decoder.sps_id = sps_index;
        const sps = &decoder.parameters265.sps[sps_index];
        coded_width = sps.coded_width;
        coded_height = sps.coded_height;
        profile_idc = @intCast(sps.ptl.general_profile_idc);
        dpb_slots = @as(usize, sps.slots) + 1;
        reference_frames = sps.slots;
    }

    var h264_profile = vulkan.VkVideoDecodeH264ProfileInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_PROFILE_INFO_KHR,
        .stdProfileIdc = @intCast(profile_idc),
        .pictureLayout = vulkan.VK_VIDEO_DECODE_H264_PICTURE_LAYOUT_PROGRESSIVE_KHR,
    };
    var h265_profile = vulkan.VkVideoDecodeH265ProfileInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_PROFILE_INFO_KHR,
        .stdProfileIdc = @intCast(profile_idc),
    };
    var vp9_profile = vulkan.VkVideoDecodeVP9ProfileInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_PROFILE_INFO_KHR,
        .stdProfile = @intCast(profile_idc),
    };
    var profile = vulkan.VkVideoProfileInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_PROFILE_INFO_KHR,
        .pNext = if (codec == codec_h264) @as(?*const anyopaque, &h264_profile) else if (codec == codec_vp9) @as(?*const anyopaque, &vp9_profile) else @as(?*const anyopaque, &h265_profile),
        .videoCodecOperation = if (codec == codec_h264) vulkan.VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR else if (codec == codec_vp9) vulkan.VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR else vulkan.VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR,
        .chromaSubsampling = vulkan.VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR,
        .lumaBitDepth = vulkan.VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR,
        .chromaBitDepth = vulkan.VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR,
    };
    var profile_list = vulkan.VkVideoProfileListInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_PROFILE_LIST_INFO_KHR,
        .profileCount = 1,
        .pProfiles = &profile,
    };

    var h264_caps = vulkan.VkVideoDecodeH264CapabilitiesKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_CAPABILITIES_KHR };
    var h265_caps = vulkan.VkVideoDecodeH265CapabilitiesKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_CAPABILITIES_KHR };
    var vp9_caps = vulkan.VkVideoDecodeVP9CapabilitiesKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_CAPABILITIES_KHR };
    var decode_caps = vulkan.VkVideoDecodeCapabilitiesKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_CAPABILITIES_KHR, .pNext = if (codec == codec_h264) @as(?*anyopaque, &h264_caps) else if (codec == codec_vp9) @as(?*anyopaque, &vp9_caps) else @as(?*anyopaque, &h265_caps) };
    var caps = vulkan.VkVideoCapabilitiesKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_CAPABILITIES_KHR, .pNext = &decode_caps };
    if (!ok(decoder.f.get_capabilities.?(context.physical_device, &profile, &caps))) {
        return false;
    }
    if (decode_caps.flags & vulkan.VK_VIDEO_DECODE_CAPABILITY_DPB_AND_OUTPUT_COINCIDE_BIT_KHR == 0) {
        return false;
    }
    decoder.offset_alignment = caps.minBitstreamBufferOffsetAlignment;
    decoder.size_alignment = caps.minBitstreamBufferSizeAlignment;

    decoder.coded_width = coded_width;
    decoder.coded_height = coded_height;
    const granularity_x: u64 = @max(caps.pictureAccessGranularity.width, 1);
    const granularity_y: u64 = @max(caps.pictureAccessGranularity.height, 1);
    decoder.image_width = @intCast(align_up(@max(coded_width, caps.minCodedExtent.width), granularity_x));
    decoder.image_height = @intCast(align_up(@max(coded_height, caps.minCodedExtent.height), granularity_y));
    if (decoder.image_width > caps.maxCodedExtent.width or decoder.image_height > caps.maxCodedExtent.height) {
        return false;
    }

    decoder.slot_count = @min(dpb_slots, @as(usize, caps.maxDpbSlots));
    decoder.max_references = @min(reference_frames, caps.maxActiveReferencePictures);
    if (decoder.slot_count < 2) {
        decoder.slot_count = 2;
    }
    if (codec == codec_h264) {
        h264.reset(&decoder.state, decoder.slot_count);
    } else if (codec == codec_h265) {
        h265.reset(&decoder.state265, decoder.slot_count);
    }

    var format_info = vulkan.VkPhysicalDeviceVideoFormatInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_FORMAT_INFO_KHR,
        .pNext = &profile_list,
        .imageUsage = vulkan.VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR | vulkan.VK_IMAGE_USAGE_VIDEO_DECODE_DPB_BIT_KHR | vulkan.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
    };
    var formats: [16]vulkan.VkVideoFormatPropertiesKHR = undefined;
    for (0..formats.len) |index| {
        formats[index] = vulkan.VkVideoFormatPropertiesKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_FORMAT_PROPERTIES_KHR };
    }
    var format_count: u32 = formats.len;
    if (!ok(decoder.f.get_formats.?(context.physical_device, &format_info, &format_count, &formats)) or format_count == 0) {
        return false;
    }
    var chosen: usize = 0;
    for (0..format_count) |index| {
        if (formats[index].format == vulkan.VK_FORMAT_G8_B8R8_2PLANE_420_UNORM) {
            chosen = index;
            break;
        }
    }
    const properties = formats[chosen];
    decoder.format = properties.format;

    var session_info = vulkan.VkVideoSessionCreateInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_SESSION_CREATE_INFO_KHR,
        .queueFamilyIndex = context.queue_family,
        .pVideoProfile = &profile,
        .pictureFormat = decoder.format,
        .maxCodedExtent = .{ .width = decoder.image_width, .height = decoder.image_height },
        .referencePictureFormat = decoder.format,
        .maxDpbSlots = @intCast(decoder.slot_count),
        .maxActiveReferencePictures = decoder.max_references,
        .pStdHeaderVersion = &caps.stdHeaderVersion,
    };
    if (!ok(decoder.f.create_session.?(context.device, &session_info, null, &decoder.session))) {
        return false;
    }

    var requirement_count: u32 = 0;
    _ = decoder.f.get_session_memory.?(context.device, decoder.session, &requirement_count, null);
    if (requirement_count > decoder.session_memory.len) {
        return false;
    }
    var requirements: [16]vulkan.VkVideoSessionMemoryRequirementsKHR = undefined;
    for (0..requirements.len) |index| {
        requirements[index] = vulkan.VkVideoSessionMemoryRequirementsKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_SESSION_MEMORY_REQUIREMENTS_KHR };
    }
    _ = decoder.f.get_session_memory.?(context.device, decoder.session, &requirement_count, &requirements);
    var binds: [16]vulkan.VkBindVideoSessionMemoryInfoKHR = undefined;
    for (0..requirement_count) |index| {
        const memory = if (allocate(decoder, requirements[index].memoryRequirements, 0)) |value| value else return false;
        decoder.session_memory[index] = memory;
        binds[index] = vulkan.VkBindVideoSessionMemoryInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_BIND_VIDEO_SESSION_MEMORY_INFO_KHR,
            .memoryBindIndex = requirements[index].memoryBindIndex,
            .memory = memory,
            .memoryOffset = 0,
            .memorySize = requirements[index].memoryRequirements.size,
        };
    }
    decoder.session_memory_count = requirement_count;
    if (!ok(decoder.f.bind_session_memory.?(context.device, decoder.session, requirement_count, &binds))) {
        return false;
    }

    if (codec == codec_h264) {
        if (!send_parameters(decoder, true)) {
            return false;
        }
    } else if (codec == codec_h265) {
        if (!send_parameters265(decoder, true)) {
            return false;
        }
    }

    var image_info = vulkan.VkImageCreateInfo{
        .sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
        .pNext = &profile_list,
        .flags = properties.imageCreateFlags,
        .imageType = properties.imageType,
        .format = decoder.format,
        .extent = .{ .width = decoder.image_width, .height = decoder.image_height, .depth = 1 },
        .mipLevels = 1,
        .arrayLayers = @intCast(decoder.slot_count),
        .samples = vulkan.VK_SAMPLE_COUNT_1_BIT,
        .tiling = properties.imageTiling,
        .usage = vulkan.VK_IMAGE_USAGE_VIDEO_DECODE_DST_BIT_KHR | vulkan.VK_IMAGE_USAGE_VIDEO_DECODE_DPB_BIT_KHR | vulkan.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        .sharingMode = vulkan.VK_SHARING_MODE_EXCLUSIVE,
        .initialLayout = vulkan.VK_IMAGE_LAYOUT_UNDEFINED,
    };
    if (!ok(decoder.f.create_image.?(context.device, &image_info, null, &decoder.image))) {
        return false;
    }
    var image_requirements = std.mem.zeroes(vulkan.VkMemoryRequirements);
    decoder.f.get_image_memory.?(context.device, decoder.image, &image_requirements);
    decoder.image_memory = if (allocate(decoder, image_requirements, vulkan.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) |value| value else return false;
    if (!ok(decoder.f.bind_image_memory.?(context.device, decoder.image, decoder.image_memory, 0))) {
        return false;
    }
    for (0..decoder.slot_count) |index| {
        var view_info = vulkan.VkImageViewCreateInfo{
            .sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = decoder.image,
            .viewType = vulkan.VK_IMAGE_VIEW_TYPE_2D,
            .format = decoder.format,
            .subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = @intCast(index), .layerCount = 1 },
        };
        if (!ok(decoder.f.create_view.?(context.device, &view_info, null, &decoder.views[index]))) {
            return false;
        }
    }

    if (!create_buffer(decoder, bitstream_size, vulkan.VK_BUFFER_USAGE_VIDEO_DECODE_SRC_BIT_KHR, &profile_list, vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT, false, &decoder.bitstream, &decoder.bitstream_memory, &decoder.bitstream_pointer)) {
        return false;
    }
    const readback_size: u64 = @as(u64, decoder.coded_width) * decoder.coded_height * 3 / 2;
    if (!create_buffer(decoder, readback_size, vulkan.VK_BUFFER_USAGE_TRANSFER_DST_BIT | vulkan.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, null, vulkan.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vulkan.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT, true, &decoder.readback, &decoder.readback_memory, &decoder.readback_pointer)) {
        return false;
    }

    var pool_info = vulkan.VkCommandPoolCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = vulkan.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, .queueFamilyIndex = context.queue_family };
    if (!ok(decoder.f.create_pool.?(context.device, &pool_info, null, &decoder.pool))) {
        return false;
    }
    var allocate_info = vulkan.VkCommandBufferAllocateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = decoder.pool, .level = vulkan.VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
    if (!ok(decoder.f.allocate_commands.?(context.device, &allocate_info, &decoder.commands))) {
        return false;
    }
    var fence_info = vulkan.VkFenceCreateInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
    return ok(decoder.f.create_fence.?(context.device, &fence_info, null, &decoder.fence));
}

pub fn width(decoder: *const Decoder) u32 {
    if (decoder.codec == codec_vp9) {
        return decoder.vp9_width;
    }
    if (decoder.codec == codec_h265) {
        return decoder.parameters265.sps[decoder.sps_id].width;
    }
    return decoder.parameters.sps[decoder.sps_id].width;
}

pub fn height(decoder: *const Decoder) u32 {
    if (decoder.codec == codec_vp9) {
        return decoder.vp9_height;
    }
    if (decoder.codec == codec_h265) {
        return decoder.parameters265.sps[decoder.sps_id].height;
    }
    return decoder.parameters.sps[decoder.sps_id].height;
}

pub fn crop_left(decoder: *const Decoder) u32 {
    if (decoder.codec == codec_vp9) {
        return 0;
    }
    if (decoder.codec == codec_h265) {
        return decoder.parameters265.sps[decoder.sps_id].std.conf_win_left_offset * 2;
    }
    return decoder.parameters.sps[decoder.sps_id].std.frame_crop_left_offset * 2;
}

pub fn crop_top(decoder: *const Decoder) u32 {
    if (decoder.codec == codec_vp9) {
        return 0;
    }
    if (decoder.codec == codec_h265) {
        return decoder.parameters265.sps[decoder.sps_id].std.conf_win_top_offset * 2;
    }
    return decoder.parameters.sps[decoder.sps_id].std.frame_crop_top_offset * 2;
}

pub fn frame_buffer(decoder: *const Decoder) vulkan.VkBuffer {
    return decoder.readback;
}

pub fn frame_buffer_size(decoder: *const Decoder) u64 {
    return @as(u64, decoder.coded_width) * decoder.coded_height * 3 / 2;
}

pub fn full_range(decoder: *const Decoder) bool {
    if (decoder.codec == codec_vp9) {
        return decoder.state_vp9.color.flags & 1 != 0;
    }
    if (decoder.codec == codec_h265) {
        return decoder.parameters265.sps[decoder.sps_id].full_range;
    }
    return false;
}

pub fn matrix(decoder: *const Decoder) u32 {
    if (decoder.codec == codec_vp9) {
        const space = decoder.state_vp9.color.color_space;
        if (space == 2) {
            return 1;
        }
        if (space == 5) {
            return 9;
        }
        if (space == 1 or space == 3) {
            return 6;
        }
    }
    if (decoder.codec == codec_h265) {
        const value: u32 = decoder.parameters265.sps[decoder.sps_id].matrix;
        if (value == 1 or value == 5 or value == 6 or value == 9) {
            return value;
        }
    }
    return if (height(decoder) >= 720) 1 else 6;
}

pub fn flush(decoder: *Decoder) void {
    if (decoder.codec == codec_vp9) {
        vp9.reset(&decoder.state_vp9);
    } else if (decoder.codec == codec_h265) {
        h265.reset(&decoder.state265, decoder.slot_count);
    } else {
        h264.reset(&decoder.state, decoder.slot_count);
    }
}

pub fn close(decoder: *Decoder) void {
    const device = decoder.context.device;
    if (decoder.fence != null) {
        decoder.f.destroy_fence.?(device, decoder.fence, null);
    }
    if (decoder.pool != null) {
        decoder.f.destroy_pool.?(device, decoder.pool, null);
    }
    if (decoder.readback != null) {
        decoder.f.destroy_buffer.?(device, decoder.readback, null);
        decoder.f.free_memory.?(device, decoder.readback_memory, null);
    }
    if (decoder.bitstream != null) {
        decoder.f.destroy_buffer.?(device, decoder.bitstream, null);
        decoder.f.free_memory.?(device, decoder.bitstream_memory, null);
    }
    for (0..decoder.slot_count) |index| {
        if (decoder.views[index] != null) {
            decoder.f.destroy_view.?(device, decoder.views[index], null);
        }
    }
    if (decoder.image != null) {
        decoder.f.destroy_image.?(device, decoder.image, null);
        decoder.f.free_memory.?(device, decoder.image_memory, null);
    }
    if (decoder.session_parameters != null) {
        decoder.f.destroy_parameters.?(device, decoder.session_parameters, null);
    }
    if (decoder.session != null) {
        decoder.f.destroy_session.?(device, decoder.session, null);
    }
    for (0..decoder.session_memory_count) |index| {
        decoder.f.free_memory.?(device, decoder.session_memory[index], null);
    }
    std.heap.page_allocator.destroy(decoder.parameters);
    std.heap.page_allocator.destroy(decoder.parameters265);
}

pub fn readback(decoder: *const Decoder) []const u8 {
    return decoder.readback_pointer[0 .. @as(usize, decoder.coded_width) * decoder.coded_height * 3 / 2];
}

fn barrier(decoder: *Decoder, old: vulkan.VkImageLayout, new: vulkan.VkImageLayout, first_layer: u32, layers: u32) void {
    var image_barrier = vulkan.VkImageMemoryBarrier2{
        .sType = vulkan.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask = vulkan.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = vulkan.VK_ACCESS_2_MEMORY_READ_BIT | vulkan.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = vulkan.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = vulkan.VK_ACCESS_2_MEMORY_READ_BIT | vulkan.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .oldLayout = old,
        .newLayout = new,
        .srcQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = vulkan.VK_QUEUE_FAMILY_IGNORED,
        .image = decoder.image,
        .subresourceRange = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_COLOR_BIT, .baseMipLevel = 0, .levelCount = 1, .baseArrayLayer = first_layer, .layerCount = layers },
    };
    var dependency = vulkan.VkDependencyInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .imageMemoryBarrierCount = 1, .pImageMemoryBarriers = &image_barrier };
    decoder.f.cmd_barrier.?(decoder.commands, &dependency);
}

fn resource(decoder: *Decoder, slot: usize) vulkan.VkVideoPictureResourceInfoKHR {
    return vulkan.VkVideoPictureResourceInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR,
        .codedOffset = .{ .x = 0, .y = 0 },
        .codedExtent = .{ .width = decoder.coded_width, .height = decoder.coded_height },
        .baseArrayLayer = 0,
        .imageViewBinding = decoder.views[slot],
    };
}

fn decode_h264(decoder: *Decoder, packet: []const u8, frame: *Frame) bool {
    var offsets: [slice_offsets_maximum]u32 = undefined;
    var slice_count: u32 = 0;
    var used: usize = 0;
    var first: h264.Slice = undefined;
    var have_first = false;
    var position: usize = 0;
    var changed = false;

    for (0..1024) |_| {
        if (position + decoder.length_size > packet.len) {
            break;
        }
        var length: usize = 0;
        for (0..decoder.length_size) |step| {
            length = (length << 8) | packet[position + step];
        }
        position = position + decoder.length_size;
        if (length == 0 or position + length > packet.len) {
            break;
        }
        const nal = packet[position .. position + length];
        position = position + length;
        const kind = nal[0] & 31;
        if (kind == 7) {
            if (h264.parse_sps(decoder.parameters, nal)) {
                changed = true;
            }
        } else if (kind == 8) {
            if (h264.parse_pps(decoder.parameters, nal)) {
                changed = true;
            }
        } else if (kind == 1 or kind == 5) {
            if (!have_first) {
                if (!h264.parse_slice(decoder.parameters, nal, &first)) {
                    return false;
                }
                have_first = true;
            }
            if (slice_count >= slice_offsets_maximum or used + 3 + nal.len > bitstream_size) {
                return false;
            }
            offsets[slice_count] = @intCast(used);
            slice_count = slice_count + 1;
            decoder.bitstream_pointer[used] = 0;
            decoder.bitstream_pointer[used + 1] = 0;
            decoder.bitstream_pointer[used + 2] = 1;
            @memcpy(decoder.bitstream_pointer[used + 3 .. used + 3 + nal.len], nal);
            used = used + 3 + nal.len;
        }
    }
    if (!have_first) {
        return false;
    }
    if (changed and !send_parameters(decoder, false)) {
        return false;
    }

    var picture: h264.Picture = undefined;
    if (!h264.begin_picture(&decoder.state, decoder.parameters, &first, &picture)) {
        return false;
    }

    var request = std.mem.zeroes(Request);
    request.slot = picture.slot;
    request.used = used;
    request.slice_count = slice_count;

    var dpb_infos: [h264.slots_maximum]vulkan.VkVideoDecodeH264DpbSlotInfoKHR = undefined;
    var reference_infos: [h264.slots_maximum]types.ReferenceInfo = undefined;
    for (0..decoder.slot_count) |index| {
        const entry = decoder.state.slots[index];
        if (entry.used and index != picture.slot and picture.info.flags & types.picture_idr == 0) {
            var flags: u32 = 0;
            if (entry.long_term) {
                flags = flags | types.reference_long_term;
            }
            const count = request.ref_count;
            reference_infos[count] = types.ReferenceInfo{ .flags = flags, .frame_num = @intCast(entry.frame_num), .reserved = 0, .pic_order_cnt = entry.poc };
            dpb_infos[count] = vulkan.VkVideoDecodeH264DpbSlotInfoKHR{
                .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_DPB_SLOT_INFO_KHR,
                .pStdReferenceInfo = @ptrCast(&reference_infos[count]),
            };
            request.ref_slots[count] = @intCast(index);
            request.ref_next[count] = &dpb_infos[count];
            request.ref_count = count + 1;
        }
    }

    var setup_reference = types.ReferenceInfo{
        .flags = 0,
        .frame_num = @intCast(first.frame_num),
        .reserved = 0,
        .pic_order_cnt = .{ picture.info.pic_order_cnt[0], picture.info.pic_order_cnt[1] },
    };
    var setup_dpb = vulkan.VkVideoDecodeH264DpbSlotInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_DPB_SLOT_INFO_KHR,
        .pStdReferenceInfo = @ptrCast(&setup_reference),
    };
    request.setup_next = &setup_dpb;

    var h264_picture = vulkan.VkVideoDecodeH264PictureInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_PICTURE_INFO_KHR,
        .pStdPictureInfo = @ptrCast(&picture.info),
        .sliceCount = slice_count,
        .pSliceOffsets = &offsets,
    };
    request.picture_next = &h264_picture;

    if (!run(decoder, &request)) {
        return false;
    }

    h264.end_picture(&decoder.state, decoder.parameters, &first);
    frame.slot = picture.slot;
    frame.poc = picture.poc;
    frame.reference = picture.reference;
    frame.shown = true;
    return true;
}

fn record_copy(decoder: *Decoder, slot: usize) void {
    barrier(decoder, vulkan.VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, @intCast(slot), 1);
    var regions: [2]vulkan.VkBufferImageCopy = undefined;
    regions[0] = vulkan.VkBufferImageCopy{
        .bufferOffset = 0,
        .bufferRowLength = 0,
        .bufferImageHeight = 0,
        .imageSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_PLANE_0_BIT, .mipLevel = 0, .baseArrayLayer = @intCast(slot), .layerCount = 1 },
        .imageOffset = .{ .x = 0, .y = 0, .z = 0 },
        .imageExtent = .{ .width = decoder.coded_width, .height = decoder.coded_height, .depth = 1 },
    };
    regions[1] = vulkan.VkBufferImageCopy{
        .bufferOffset = @as(u64, decoder.coded_width) * decoder.coded_height,
        .bufferRowLength = 0,
        .bufferImageHeight = 0,
        .imageSubresource = .{ .aspectMask = vulkan.VK_IMAGE_ASPECT_PLANE_1_BIT, .mipLevel = 0, .baseArrayLayer = @intCast(slot), .layerCount = 1 },
        .imageOffset = .{ .x = 0, .y = 0, .z = 0 },
        .imageExtent = .{ .width = decoder.coded_width / 2, .height = decoder.coded_height / 2, .depth = 1 },
    };
    decoder.f.cmd_copy_image.?(decoder.commands, decoder.image, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, decoder.readback, 2, &regions);
    barrier(decoder, vulkan.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR, @intCast(slot), 1);
}

fn run(decoder: *Decoder, request: *const Request) bool {
    const used = request.used;
    const slot = request.slot;
    const range = align_up(used, @max(decoder.size_alignment, 1));
    if (range > bitstream_size) {
        return false;
    }
    for (used..@intCast(range)) |index| {
        decoder.bitstream_pointer[index] = 0;
    }

    var resources: [h264.slots_maximum]vulkan.VkVideoPictureResourceInfoKHR = undefined;
    for (0..decoder.slot_count) |index| {
        resources[index] = resource(decoder, index);
    }

    var begin_slots: [h264.slots_maximum + 1]vulkan.VkVideoReferenceSlotInfoKHR = undefined;
    var decode_slots: [h264.slots_maximum]vulkan.VkVideoReferenceSlotInfoKHR = undefined;
    for (0..request.ref_count) |index| {
        const target = request.ref_slots[index];
        decode_slots[index] = vulkan.VkVideoReferenceSlotInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR,
            .pNext = request.ref_next[index],
            .slotIndex = @intCast(target),
            .pPictureResource = &resources[target],
        };
        begin_slots[index] = vulkan.VkVideoReferenceSlotInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR,
            .slotIndex = @intCast(target),
            .pPictureResource = &resources[target],
        };
    }
    const decode_count = request.ref_count;
    var begin_count = request.ref_count;
    begin_slots[begin_count] = vulkan.VkVideoReferenceSlotInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR,
        .slotIndex = -1,
        .pPictureResource = &resources[slot],
    };
    begin_count = begin_count + 1;
    var setup_slot = vulkan.VkVideoReferenceSlotInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR,
        .pNext = request.setup_next,
        .slotIndex = @intCast(slot),
        .pPictureResource = &resources[slot],
    };
    var decode_info = vulkan.VkVideoDecodeInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_INFO_KHR,
        .pNext = request.picture_next,
        .srcBuffer = decoder.bitstream,
        .srcBufferOffset = 0,
        .srcBufferRange = range,
        .dstPictureResource = resources[slot],
        .pSetupReferenceSlot = &setup_slot,
        .referenceSlotCount = @intCast(decode_count),
        .pReferenceSlots = &decode_slots,
    };
    var begin_info = vulkan.VkVideoBeginCodingInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_BEGIN_CODING_INFO_KHR,
        .videoSession = decoder.session,
        .videoSessionParameters = decoder.session_parameters,
        .referenceSlotCount = @intCast(begin_count),
        .pReferenceSlots = &begin_slots,
    };
    var end_info = vulkan.VkVideoEndCodingInfoKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_END_CODING_INFO_KHR };

    _ = decoder.f.reset_commands.?(decoder.commands, 0);
    var command_begin = vulkan.VkCommandBufferBeginInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vulkan.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    if (!ok(decoder.f.begin_commands.?(decoder.commands, &command_begin))) {
        return false;
    }
    if (!decoder.started) {
        barrier(decoder, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, vulkan.VK_IMAGE_LAYOUT_VIDEO_DECODE_DPB_KHR, 0, @intCast(decoder.slot_count));
    }
    decoder.f.cmd_begin_coding.?(decoder.commands, &begin_info);
    if (!decoder.started) {
        var control = vulkan.VkVideoCodingControlInfoKHR{ .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_CODING_CONTROL_INFO_KHR, .flags = vulkan.VK_VIDEO_CODING_CONTROL_RESET_BIT_KHR };
        decoder.f.cmd_control_coding.?(decoder.commands, &control);
        decoder.started = true;
    }
    decoder.f.cmd_decode.?(decoder.commands, &decode_info);
    decoder.f.cmd_end_coding.?(decoder.commands, &end_info);

    record_copy(decoder, slot);
    if (!ok(decoder.f.end_commands.?(decoder.commands))) {
        return false;
    }

    var submit = vulkan.VkSubmitInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &decoder.commands };
    _ = decoder.f.reset_fences.?(decoder.context.device, 1, &decoder.fence);
    if (!ok(decoder.f.queue_submit.?(decoder.context.queue, 1, &submit, decoder.fence))) {
        return false;
    }
    if (!ok(decoder.f.wait_fences.?(decoder.context.device, 1, &decoder.fence, vulkan.VK_TRUE, 10000000000))) {
        return false;
    }

    return true;
}

fn decode_h265(decoder: *Decoder, packet: []const u8, frame: *Frame) bool {
    var offsets: [slice_offsets_maximum]u32 = undefined;
    var slice_count: u32 = 0;
    var used: usize = 0;
    var first: h265.Slice = undefined;
    var have_first = false;
    var position: usize = 0;
    var changed = false;

    for (0..1024) |_| {
        if (position + decoder.length_size > packet.len) {
            break;
        }
        var length: usize = 0;
        for (0..decoder.length_size) |step| {
            length = (length << 8) | packet[position + step];
        }
        position = position + decoder.length_size;
        if (length < 3 or position + length > packet.len) {
            break;
        }
        const nal = packet[position .. position + length];
        position = position + length;
        const kind = (nal[0] >> 1) & 63;
        if (kind == 32) {
            if (h265.parse_vps(decoder.parameters265, nal)) {
                changed = true;
            }
        } else if (kind == 33) {
            if (h265.parse_sps(decoder.parameters265, nal)) {
                changed = true;
            }
        } else if (kind == 34) {
            if (h265.parse_pps(decoder.parameters265, nal)) {
                changed = true;
            }
        } else if (kind < 32) {
            if (!have_first) {
                if (!h265.parse_slice(decoder.parameters265, nal, &first)) {
                    return false;
                }
                have_first = true;
            }
            if (slice_count >= slice_offsets_maximum or used + 3 + nal.len > bitstream_size) {
                return false;
            }
            offsets[slice_count] = @intCast(used);
            slice_count = slice_count + 1;
            decoder.bitstream_pointer[used] = 0;
            decoder.bitstream_pointer[used + 1] = 0;
            decoder.bitstream_pointer[used + 2] = 1;
            @memcpy(decoder.bitstream_pointer[used + 3 .. used + 3 + nal.len], nal);
            used = used + 3 + nal.len;
        }
    }
    if (!have_first) {
        return false;
    }
    if (changed and !send_parameters265(decoder, false)) {
        return false;
    }

    var picture: h265.Picture = undefined;
    const result = h265.begin_picture(&decoder.state265, decoder.parameters265, &first, &picture);
    if (result == .fail) {
        return false;
    }
    if (result == .skip) {
        frame.shown = false;
        return true;
    }

    var request = std.mem.zeroes(Request);
    request.slot = picture.slot;
    request.used = used;
    request.slice_count = slice_count;

    var dpb_infos: [h265.slots_maximum]vulkan.VkVideoDecodeH265DpbSlotInfoKHR = undefined;
    var reference_infos: [h265.slots_maximum]types.H265ReferenceInfo = undefined;
    for (0..decoder.slot_count) |index| {
        const entry = decoder.state265.slots[index];
        if (entry.used and index != picture.slot and picture.info.flags & types.h265_picture_idr == 0) {
            const count = request.ref_count;
            reference_infos[count] = types.H265ReferenceInfo{ .flags = if (entry.long_term) types.h265_reference_long_term else 0, .pic_order_cnt_val = entry.poc };
            dpb_infos[count] = vulkan.VkVideoDecodeH265DpbSlotInfoKHR{
                .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_DPB_SLOT_INFO_KHR,
                .pStdReferenceInfo = @ptrCast(&reference_infos[count]),
            };
            request.ref_slots[count] = @intCast(index);
            request.ref_next[count] = &dpb_infos[count];
            request.ref_count = count + 1;
        }
    }

    var setup_reference = types.H265ReferenceInfo{ .flags = 0, .pic_order_cnt_val = picture.poc };
    var setup_dpb = vulkan.VkVideoDecodeH265DpbSlotInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_DPB_SLOT_INFO_KHR,
        .pStdReferenceInfo = @ptrCast(&setup_reference),
    };
    request.setup_next = &setup_dpb;

    var h265_picture = vulkan.VkVideoDecodeH265PictureInfoKHR{
        .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_PICTURE_INFO_KHR,
        .pStdPictureInfo = @ptrCast(&picture.info),
        .sliceSegmentCount = slice_count,
        .pSliceSegmentOffsets = &offsets,
    };
    request.picture_next = &h265_picture;

    if (!run(decoder, &request)) {
        return false;
    }

    h265.end_picture(&decoder.state265);
    frame.slot = picture.slot;
    frame.poc = picture.poc;
    frame.reference = picture.reference;
    frame.shown = picture.output;
    return true;
}

fn copy_out(decoder: *Decoder, slot: usize) bool {
    _ = decoder.f.reset_commands.?(decoder.commands, 0);
    var command_begin = vulkan.VkCommandBufferBeginInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = vulkan.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    if (!ok(decoder.f.begin_commands.?(decoder.commands, &command_begin))) {
        return false;
    }
    record_copy(decoder, slot);
    if (!ok(decoder.f.end_commands.?(decoder.commands))) {
        return false;
    }
    var submit = vulkan.VkSubmitInfo{ .sType = vulkan.VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &decoder.commands };
    _ = decoder.f.reset_fences.?(decoder.context.device, 1, &decoder.fence);
    if (!ok(decoder.f.queue_submit.?(decoder.context.queue, 1, &submit, decoder.fence))) {
        return false;
    }
    return ok(decoder.f.wait_fences.?(decoder.context.device, 1, &decoder.fence, vulkan.VK_TRUE, 10000000000));
}

fn decode_vp9(decoder: *Decoder, packet: []const u8, frame: *Frame) bool {
    var parts: [vp9.frames_maximum]vp9.Part = undefined;
    const count = vp9.split(packet, &parts);
    frame.shown = false;
    frame.reference = true;
    frame.poc = 0;
    var last_decoded: usize = vp9.slots_maximum;
    var shown_slot: usize = vp9.slots_maximum;
    for (0..count) |part_index| {
        const data = packet[parts[part_index].offset..][0..parts[part_index].size];
        var header: vp9.Header = undefined;
        if (!vp9.parse(&decoder.state_vp9, data, &header)) {
            return false;
        }
        if (header.show_existing) {
            const existing = decoder.state_vp9.ref_map[header.existing_index];
            if (existing == vp9.none) {
                return false;
            }
            shown_slot = existing;
            vp9.end_existing(&decoder.state_vp9);
            continue;
        }
        if (header.width != decoder.vp9_width or header.height != decoder.vp9_height or data.len > bitstream_size) {
            return false;
        }
        const slot = vp9.free_slot(&decoder.state_vp9);
        if (slot == vp9.none or slot >= decoder.slot_count) {
            return false;
        }
        @memcpy(decoder.bitstream_pointer[0..data.len], data);

        var request = std.mem.zeroes(Request);
        request.slot = slot;
        request.used = data.len;
        request.slice_count = 1;
        var seen = std.mem.zeroes([vp9.slots_maximum]bool);
        for (0..8) |index| {
            const mapped = decoder.state_vp9.ref_map[index];
            if (mapped != vp9.none and !seen[mapped]) {
                seen[mapped] = true;
                request.ref_slots[request.ref_count] = mapped;
                request.ref_next[request.ref_count] = null;
                request.ref_count = request.ref_count + 1;
            }
        }
        var names = [3]i32{ -1, -1, -1 };
        if (!header.key and !header.intra_only) {
            for (0..3) |index| {
                const mapped = decoder.state_vp9.ref_map[header.ref_index[index]];
                if (mapped == vp9.none) {
                    return false;
                }
                names[index] = mapped;
            }
        }
        var vp9_picture = vulkan.VkVideoDecodeVP9PictureInfoKHR{
            .sType = vulkan.VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_PICTURE_INFO_KHR,
            .pStdPictureInfo = @ptrCast(&header.info),
            .referenceNameSlotIndices = names,
            .uncompressedHeaderOffset = 0,
            .compressedHeaderOffset = header.uncompressed_size,
            .tilesOffset = header.uncompressed_size + header.compressed_size,
        };
        request.picture_next = &vp9_picture;
        if (!run(decoder, &request)) {
            return false;
        }
        vp9.end_frame(&decoder.state_vp9, &header, slot);
        last_decoded = slot;
        if (header.show_frame) {
            shown_slot = slot;
        }
    }
    if (shown_slot < vp9.slots_maximum) {
        if (shown_slot != last_decoded and !copy_out(decoder, shown_slot)) {
            return false;
        }
        frame.slot = shown_slot;
        frame.shown = true;
    }
    return true;
}

pub fn decode(decoder: *Decoder, packet: []const u8, frame: *Frame) bool {
    if (decoder.codec == codec_vp9) {
        return decode_vp9(decoder, packet, frame);
    }
    if (decoder.codec == codec_h265) {
        return decode_h265(decoder, packet, frame);
    }
    return decode_h264(decoder, packet, frame);
}
