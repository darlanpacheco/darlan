const std = @import("std");
const vulkan = @import("vulkan");
const mp4 = @import("mp4");
const matroska = @import("matroska");
const decoder_module = @import("decoder.zig");

const Entry = struct {
    present: i64,
    digest: [16]u8,
};

fn less(_: void, left: Entry, right: Entry) bool {
    return left.present < right.present;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[1], allocator, .limited(1 << 31), .of(u8), 0);
    defer allocator.free(data);
    const Item = struct { bytes: []const u8, present: i64 };
    var items: []Item = undefined;
    var config: []const u8 = undefined;
    var is265 = false;
    var is_vp9 = false;
    if (std.mem.endsWith(u8, args[1], ".mkv") or std.mem.endsWith(u8, args[1], ".webm")) {
        const movie = try allocator.create(matroska.Movie);
        if (!matroska.open(data, movie)) {
            std.debug.print("FAIL mkv\n", .{});
            return;
        }
        var selected: usize = movie.track_count;
        for (0..movie.track_count) |index| {
            if (movie.tracks[index].kind == matroska.kind_video) {
                selected = index;
                break;
            }
        }
        const track = movie.tracks[selected];
        is265 = std.mem.startsWith(u8, track.codec[0..track.codec_length], "V_MPEGH");
        is_vp9 = std.mem.eql(u8, track.codec[0..track.codec_length], "V_VP9");
        config = track.config;
        items = try allocator.alloc(Item, track.packets.len);
        for (track.packets, 0..) |packet, index| {
            items[index] = Item{ .bytes = matroska.packet_bytes(movie, packet), .present = packet.present };
        }
        if (is_vp9) {
            config = items[0].bytes;
        }
    } else {
        const movie = try allocator.create(mp4.Movie);
        if (!mp4.open(data, movie)) {
            std.debug.print("FAIL mp4\n", .{});
            return;
        }
        var selected: usize = movie.track_count;
        for (0..movie.track_count) |index| {
            if (movie.tracks[index].kind == mp4.kind_video) {
                selected = index;
                break;
            }
        }
        const track = movie.tracks[selected];
        is265 = std.mem.eql(u8, track.codec[0..4], "hvc1") or std.mem.eql(u8, track.codec[0..4], "hev1");
        config = track.config;
        items = try allocator.alloc(Item, track.packets.len);
        for (track.packets, 0..) |packet, index| {
            items[index] = Item{ .bytes = mp4.packet_bytes(movie, packet), .present = packet.present };
        }
    }

    var app = std.mem.zeroes(vulkan.VkApplicationInfo);
    app.sType = vulkan.VK_STRUCTURE_TYPE_APPLICATION_INFO;
    app.apiVersion = (1 << 22) | (3 << 12);
    var instance_info = std.mem.zeroes(vulkan.VkInstanceCreateInfo);
    instance_info.sType = vulkan.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    instance_info.pApplicationInfo = &app;
    var instance: vulkan.VkInstance = null;
    if (vulkan.vkCreateInstance(&instance_info, null, &instance) != vulkan.VK_SUCCESS) {
        std.debug.print("FAIL instance\n", .{});
        return;
    }
    var device_count: u32 = 8;
    var physical: [8]vulkan.VkPhysicalDevice = undefined;
    _ = vulkan.vkEnumeratePhysicalDevices(instance, &device_count, &physical);
    var chosen: vulkan.VkPhysicalDevice = null;
    var family: u32 = 0;
    for (0..device_count) |index| {
        var count: u32 = 16;
        var families: [16]vulkan.VkQueueFamilyProperties = undefined;
        vulkan.vkGetPhysicalDeviceQueueFamilyProperties(physical[index], &count, &families);
        for (0..count) |number| {
            if (families[number].queueFlags & vulkan.VK_QUEUE_VIDEO_DECODE_BIT_KHR != 0 and chosen == null) {
                chosen = physical[index];
                family = @intCast(number);
            }
        }
    }
    if (chosen == null) {
        std.debug.print("FAIL no decode queue\n", .{});
        return;
    }
    const priority: f32 = 1;
    var queue_info = std.mem.zeroes(vulkan.VkDeviceQueueCreateInfo);
    queue_info.sType = vulkan.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
    queue_info.queueFamilyIndex = family;
    queue_info.queueCount = 1;
    queue_info.pQueuePriorities = &priority;
    var features13 = std.mem.zeroes(vulkan.VkPhysicalDeviceVulkan13Features);
    features13.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
    features13.synchronization2 = vulkan.VK_TRUE;
    const extensions = [_][*c]const u8{ "VK_KHR_video_queue", "VK_KHR_video_decode_queue", "VK_KHR_video_decode_h264", "VK_KHR_video_decode_h265", "VK_KHR_video_decode_vp9" };
    var vp9_feature = std.mem.zeroes(vulkan.VkPhysicalDeviceVideoDecodeVP9FeaturesKHR);
    vp9_feature.sType = vulkan.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VIDEO_DECODE_VP9_FEATURES_KHR;
    vp9_feature.videoDecodeVP9 = vulkan.VK_TRUE;
    features13.pNext = &vp9_feature;
    var device_info = std.mem.zeroes(vulkan.VkDeviceCreateInfo);
    device_info.sType = vulkan.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
    device_info.pNext = &features13;
    device_info.queueCreateInfoCount = 1;
    device_info.pQueueCreateInfos = &queue_info;
    device_info.enabledExtensionCount = extensions.len;
    device_info.ppEnabledExtensionNames = &extensions;
    var device: vulkan.VkDevice = null;
    if (vulkan.vkCreateDevice(chosen, &device_info, null, &device) != vulkan.VK_SUCCESS) {
        std.debug.print("FAIL device\n", .{});
        return;
    }
    var queue: vulkan.VkQueue = null;
    vulkan.vkGetDeviceQueue(device, family, 0, &queue);

    const decoder = try allocator.create(decoder_module.Decoder);
    const context = decoder_module.Context{
        .instance = instance,
        .physical_device = chosen,
        .device = device,
        .queue = queue,
        .queue_family = family,
        .graphics_family = family,
        .get_instance_proc_addr = vulkan.vkGetInstanceProcAddr,
    };
    if (!decoder_module.open(decoder, context, if (is_vp9) decoder_module.codec_vp9 else if (is265) decoder_module.codec_h265 else decoder_module.codec_h264, config)) {
        std.debug.print("FAIL open decoder\n", .{});
        return;
    }
    const crop_x: usize = decoder_module.crop_left(decoder);
    const crop_y: usize = decoder_module.crop_top(decoder);
    const out_width: usize = decoder_module.width(decoder);
    const out_height: usize = decoder_module.height(decoder);
    const stride: usize = decoder.coded_width;
    const entries = try allocator.alloc(Entry, items.len);
    var count: usize = 0;
    const limit: usize = if (args.len > 2) try std.fmt.parseInt(usize, args[2], 10) else items.len;
    var failed: usize = 0;
    for (items[0..@min(limit, items.len)]) |packet| {
        var frame: decoder_module.Frame = undefined;
        if (!decoder_module.decode(decoder, packet.bytes, &frame)) {
            failed = failed + 1;
            if (failed < 4) {
                std.debug.print("decode failed at packet {d}\n", .{count});
            }
            continue;
        }
        if (!frame.shown) {
            continue;
        }
        const nv12 = decoder_module.readback(decoder);
        var hash = std.crypto.hash.Md5.init(.{});
        for (0..out_height) |row| {
            hash.update(nv12[(crop_y + row) * stride + crop_x ..][0..out_width]);
        }
        var line: [8192]u8 = undefined;
        for (0..2) |plane| {
            for (0..out_height / 2) |row| {
                const base = stride * decoder.coded_height + (crop_y / 2 + row) * stride + crop_x;
                for (0..out_width / 2) |column| {
                    line[column] = nv12[base + column * 2 + plane];
                }
                hash.update(line[0 .. out_width / 2]);
            }
        }
        entries[count].present = packet.present;
        hash.final(&entries[count].digest);
        count = count + 1;
    }
    std.sort.pdq(Entry, entries[0..count], {}, less);
    for (entries[0..count]) |entry| {
        std.debug.print("{x}\n", .{entry.digest});
    }
    decoder_module.close(decoder);
    std.debug.print("frames {d} failed {d}\n", .{ count, failed });
}
