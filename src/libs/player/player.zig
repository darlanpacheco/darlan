const std = @import("std");
const vulkan = @import("vulkan");
const decoder_module = @import("vkvideo");
const convert = @import("convert.zig");
const controls = @import("controls");
const core = @import("root");

pub const version: u32 = 1;

pub const Packet = struct {
    offset: usize,
    size: usize,
    present: i64,
    key: bool,
};

pub const Source = struct {
    data: []const u8,
    video_codec: u32,
    video_config: []const u8,
    video: []const Packet,
    has_audio: bool,
    audio_config: []const u8,
    audio: []const Packet,
    audio_channels: u32,
    audio_rate: u32,
    video_strip: []const u8 = &.{},
    audio_strip: []const u8 = &.{},
};

pub const Info = extern struct {
    name: [*:0]const u8,
    extension: [*:0]const u8,
    video_mode: u32,
    width: u32,
    height: u32,
    aspect: f32,
    frames_per_second: f64,
    sample_rate: u32,
};

pub const Options = extern struct {
    resolution_scale: u32,
    anisotropic: u32,
};

pub const Video = extern struct {
    pixels: [*]const u32,
    width: u32,
    height: u32,
    pitch: u32,
};

pub const Audio = extern struct {
    samples: [*]const i16,
    frames: usize,
};

pub const Save = extern struct {
    data: [*]const u8,
    size: usize,
    changed: bool,
};

pub const Item = extern struct {
    data: [*]const u8,
    size: usize,
};

const Context = extern struct {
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

pub const VulkanFrame = extern struct {
    image: ?*anyopaque,
    view: ?*anyopaque,
    format: u32,
    width: u32,
    height: u32,
};

const output_rate: u32 = 48000;
const audio_frames_maximum: usize = 16384;
const pcm_capacity: usize = 1 << 21;
const depth: usize = 5;
const pending_maximum: usize = 8;
const nanoseconds: i64 = 1000000000;

const button_start = controls.button_start;
const button_right = controls.button_right;
const button_left = controls.button_left;
const button_x = controls.button_x;
const button_y = controls.button_y;

var context: Context = std.mem.zeroes(Context);
var source: Source = undefined;
var loaded = false;
var decoder: *decoder_module.Decoder = undefined;
var converter: convert.Converter = undefined;
var video_width: u32 = 1920;
var video_height: u32 = 1080;
var frames_per_second: f64 = 24;
var first_present: i64 = 0;
var last_present: i64 = 0;

var video_index: usize = 0;
var skip_until: i64 = 0;
var pending_present: [pending_maximum]i64 = undefined;
var pending_output: [pending_maximum]usize = undefined;
var pending_count: usize = 0;
var next_output: usize = 0;
var shown_output: usize = 0;
var shown_valid = false;
var shown_present: i64 = 0;
var ended = false;
var edge: i32 = 0;
var paused = false;
var buttons: u32 = 0;
var previous_buttons: u32 = 0;

var audio_index: usize = 0;
var pcm: []f32 = &.{};
var pcm_fill: usize = 0;
var video_joined: []u8 = &.{};
var audio_joined: []u8 = &.{};

fn packet_bytes(packet: Packet, strip: []const u8, joined: *[]u8) []const u8 {
    const stored = source.data[packet.offset..][0..packet.size];
    if (strip.len == 0) {
        return stored;
    }
    const size = strip.len + stored.len;
    if (size > joined.len) {
        std.heap.page_allocator.free(joined.*);
        const grown = std.heap.page_allocator.alloc(u8, size * 2);
        if (grown) |buffer| {
            joined.* = buffer;
        } else |_| {
            joined.* = &.{};
            return stored;
        }
    }
    @memcpy(joined.*[0..strip.len], strip);
    @memcpy(joined.*[strip.len..size], stored);
    return joined.*[0..size];
}
var pcm_position: f64 = 0;
var audio_out: [audio_frames_maximum * 2]i16 = undefined;
var audio_count: usize = 0;
var frames_played: u64 = 0;
var silence: [2]i16 = .{ 0, 0 };
var dummy_pixel: [1]u32 = .{0};
var no_save: [1]u8 = .{0};

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = core.name,
        .extension = core.extension,
        .video_mode = 1,
        .width = video_width,
        .height = video_height,
        .aspect = @as(f32, @floatFromInt(video_width)) / @as(f32, @floatFromInt(video_height)),
        .frames_per_second = frames_per_second,
        .sample_rate = output_rate,
    };
}

export fn core_set_vulkan(value: *const Context) void {
    context = value.*;
}

export fn core_load(content: [*]const u8, content_size: usize, _: ?[*]const u8, _: usize) bool {
    if (loaded) {
        core_unload();
    }
    if (context.video_queue == null or context.device == null) {
        return false;
    }
    source = std.mem.zeroes(Source);
    if (!core.open(content[0..content_size], &source)) {
        return false;
    }
    if (source.video.len == 0) {
        core.close();
        return false;
    }

    first_present = source.video[0].present;
    last_present = source.video[0].present;
    for (source.video) |packet| {
        first_present = @min(first_present, packet.present);
        last_present = @max(last_present, packet.present);
    }
    if (source.video.len > 1 and last_present > first_present) {
        const span: f64 = @floatFromInt(last_present - first_present);
        frames_per_second = @as(f64, @floatFromInt(source.video.len - 1)) * 1.0e9 / span;
    }
    if (frames_per_second < 1 or frames_per_second > 240) {
        frames_per_second = 24;
    }

    const created = std.heap.page_allocator.create(decoder_module.Decoder);
    decoder = if (created) |value| value else |_| {
        core.close();
        return false;
    };
    const decoder_context = decoder_module.Context{
        .instance = @ptrCast(context.instance),
        .physical_device = @ptrCast(context.physical_device),
        .device = @ptrCast(context.device),
        .queue = @ptrCast(context.video_queue),
        .queue_family = context.video_queue_family,
        .graphics_family = context.queue_family,
        .get_instance_proc_addr = @ptrCast(context.get_instance_proc_addr),
    };
    if (!decoder_module.open(decoder, decoder_context, source.video_codec, source.video_config)) {
        decoder_module.close(decoder);
        std.heap.page_allocator.destroy(decoder);
        core.close();
        return false;
    }
    video_width = decoder_module.width(decoder);
    video_height = decoder_module.height(decoder);

    const converter_context = convert.Context{
        .physical_device = @ptrCast(context.physical_device),
        .device = @ptrCast(context.device),
        .queue = @ptrCast(context.queue_secondary),
        .queue_family = context.queue_family,
    };
    if (!convert.open(&converter, converter_context, video_width, video_height, decoder_module.frame_buffer(decoder), decoder_module.frame_buffer_size(decoder))) {
        convert.close(&converter);
        decoder_module.close(decoder);
        std.heap.page_allocator.destroy(decoder);
        core.close();
        return false;
    }

    pcm = if (std.heap.page_allocator.alloc(f32, pcm_capacity)) |value| value else |_| &.{};
    if (source.has_audio and pcm.len > 0 and !core.audio_open(&source)) {
        source.has_audio = false;
    }

    video_index = 0;
    skip_until = 0;
    pending_count = 0;
    next_output = 0;
    shown_valid = false;
    shown_present = first_present;
    ended = false;
    edge = 0;
    paused = false;
    buttons = 0;
    previous_buttons = 0;
    audio_index = 0;
    pcm_fill = 0;
    pcm_position = 0;
    audio_count = 0;
    frames_played = 0;
    loaded = true;
    return true;
}

export fn core_load_many(list: [*]const Item, count: usize) bool {
    if (count == 0) {
        return false;
    }
    return core_load(list[0].data, list[0].size, null, 0);
}

export fn core_take_edge() i32 {
    const result = edge;
    edge = 0;
    return result;
}

export fn core_set_options(_: *const Options) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return controls.keybinds;
}

export fn core_get_keybinds_file() [*:0]const u8 {
    return controls.file;
}

export fn core_set_input(port: u32, value: u32) void {
    if (port == 0) {
        buttons = value;
    }
}

export fn core_set_clock(_: i64) void {}

fn decode_next() bool {
    if (video_index >= source.video.len) {
        return false;
    }
    const packet = source.video[video_index];
    video_index = video_index + 1;
    var frame: decoder_module.Frame = undefined;
    if (!decoder_module.decode(decoder, packet_bytes(packet, source.video_strip, &video_joined), &frame)) {
        return true;
    }
    if (!frame.shown or packet.present < skip_until) {
        return true;
    }
    if (pending_count >= pending_maximum) {
        return true;
    }
    const target = next_output;
    next_output = (next_output + 1) % convert.ring_size;
    if (!convert.convert(&converter, target, decoder.coded_width, decoder.coded_height, decoder_module.crop_left(decoder), decoder_module.crop_top(decoder), decoder_module.matrix(decoder), decoder_module.full_range(decoder))) {
        return true;
    }
    pending_present[pending_count] = packet.present;
    pending_output[pending_count] = target;
    pending_count = pending_count + 1;
    return true;
}

fn fill_pending() void {
    for (0..64) |_| {
        if (pending_count >= depth) {
            return;
        }
        if (!decode_next()) {
            return;
        }
    }
}

fn pop_pending() bool {
    if (pending_count == 0) {
        return false;
    }
    var best: usize = 0;
    for (1..pending_count) |index| {
        if (pending_present[index] < pending_present[best]) {
            best = index;
        }
    }
    shown_output = pending_output[best];
    shown_present = pending_present[best];
    shown_valid = true;
    for (best + 1..pending_count) |index| {
        pending_present[index - 1] = pending_present[index];
        pending_output[index - 1] = pending_output[index];
    }
    pending_count = pending_count - 1;
    return true;
}

fn seek(target_request: i64) void {
    const target = std.math.clamp(target_request, first_present, last_present);
    var key_index: usize = 0;
    for (source.video, 0..) |packet, index| {
        if (packet.key and packet.present <= target) {
            key_index = index;
        }
    }
    decoder_module.flush(decoder);
    pending_count = 0;
    video_index = key_index;
    skip_until = target;
    ended = false;
    if (source.has_audio) {
        audio_index = source.audio.len;
        for (source.audio, 0..) |packet, index| {
            if (packet.present >= target) {
                audio_index = index;
                break;
            }
        }
        core.audio_close();
        _ = core.audio_open(&source);
        pcm_fill = 0;
        pcm_position = 0;
    }
    fill_pending();
}

fn pcm_pull(wanted_source_frames: usize) void {
    for (0..4096) |_| {
        if (pcm_fill / 2 >= wanted_source_frames or audio_index >= source.audio.len) {
            return;
        }
        const packet = source.audio[audio_index];
        audio_index = audio_index + 1;
        const samples = core.audio_decode(packet_bytes(packet, source.audio_strip, &audio_joined));
        const channels: usize = source.audio_channels;
        if (channels == 0) {
            continue;
        }
        const count = samples.len / channels;
        if (pcm_fill + count * 2 > pcm.len) {
            const consumed: usize = @as(usize, @intFromFloat(pcm_position)) * 2;
            if (consumed > 0 and consumed <= pcm_fill) {
                std.mem.copyForwards(f32, pcm[0 .. pcm_fill - consumed], pcm[consumed..pcm_fill]);
                pcm_fill = pcm_fill - consumed;
                pcm_position = pcm_position - @as(f64, @floatFromInt(consumed / 2));
            } else {
                continue;
            }
        }
        for (0..count) |index| {
            const base = index * channels;
            var left: f32 = samples[base];
            var right: f32 = if (channels > 1) samples[base + 1] else samples[base];
            if (channels >= 6) {
                const center = samples[base + 2] * 0.707;
                left = (left + center + samples[base + 4] * 0.707) * 0.5;
                right = (right + center + samples[base + 5] * 0.707) * 0.5;
            }
            pcm[pcm_fill + index * 2] = left;
            pcm[pcm_fill + index * 2 + 1] = right;
        }
        pcm_fill = pcm_fill + count * 2;
    }
}

fn make_audio() void {
    audio_count = 0;
    if (!source.has_audio or pcm.len == 0 or source.audio_rate == 0) {
        return;
    }
    const rate: f64 = @floatFromInt(output_rate);
    const before: u64 = @intFromFloat(@as(f64, @floatFromInt(frames_played)) * rate / frames_per_second);
    const after: u64 = @intFromFloat(@as(f64, @floatFromInt(frames_played + 1)) * rate / frames_per_second);
    const count: usize = @min(@as(usize, @intCast(after - before)), audio_frames_maximum);
    const step: f64 = @as(f64, @floatFromInt(source.audio_rate)) / rate;
    const needed: usize = @as(usize, @intFromFloat(pcm_position + step * @as(f64, @floatFromInt(count)))) + 3;
    pcm_pull(needed);
    for (0..count) |index| {
        const whole: usize = @intFromFloat(pcm_position);
        if ((whole + 1) * 2 + 1 >= pcm_fill) {
            audio_out[index * 2] = 0;
            audio_out[index * 2 + 1] = 0;
        } else {
            const fraction: f32 = @floatCast(pcm_position - @as(f64, @floatFromInt(whole)));
            for (0..2) |channel| {
                const a = pcm[whole * 2 + channel];
                const b = pcm[(whole + 1) * 2 + channel];
                const value = std.math.clamp((a + (b - a) * fraction) * 32767.0, -32768.0, 32767.0);
                audio_out[index * 2 + channel] = @intFromFloat(value);
            }
        }
        pcm_position = pcm_position + step;
    }
    audio_count = count;
}

fn pressed(mask: u32) bool {
    return buttons & mask != 0 and previous_buttons & mask == 0;
}

export fn core_run_frame() void {
    audio_count = 0;
    if (!loaded) {
        return;
    }

    if (pressed(button_start)) {
        paused = !paused;
    }
    var jump: i64 = 0;
    if (pressed(button_right)) {
        jump = 10 * nanoseconds;
    }
    if (pressed(button_left)) {
        jump = -10 * nanoseconds;
    }
    if (pressed(button_x)) {
        jump = 60 * nanoseconds;
    }
    if (pressed(button_y)) {
        jump = -60 * nanoseconds;
    }
    previous_buttons = buttons;
    if (jump != 0) {
        seek(shown_present + jump);
    }
    if (paused) {
        return;
    }

    fill_pending();
    if (pop_pending()) {
        make_audio();
        frames_played = frames_played + 1;
    } else if (!ended) {
        ended = true;
        edge = 1;
    }
}

export fn core_get_vulkan_frame(frame: *VulkanFrame) void {
    if (!loaded or !shown_valid) {
        frame.* = std.mem.zeroes(VulkanFrame);
        return;
    }
    const output = converter.outputs[shown_output];
    frame.* = .{
        .image = @ptrCast(output.image),
        .view = @ptrCast(output.view),
        .format = vulkan.VK_FORMAT_R8G8B8A8_UNORM,
        .width = video_width,
        .height = video_height,
    };
}

export fn core_get_video(target: *Video) void {
    target.* = .{ .pixels = &dummy_pixel, .width = 1, .height = 1, .pitch = 1 };
}

export fn core_get_audio(target: *Audio) void {
    target.* = .{
        .samples = if (audio_count > 0) &audio_out else &silence,
        .frames = audio_count,
    };
}

export fn core_get_save(target: *Save) void {
    target.* = .{ .data = &no_save, .size = 0, .changed = false };
}

export fn core_unload() void {
    if (!loaded) {
        return;
    }
    loaded = false;
    convert.close(&converter);
    decoder_module.close(decoder);
    std.heap.page_allocator.destroy(decoder);
    if (source.has_audio) {
        core.audio_close();
    }
    if (pcm.len > 0) {
        std.heap.page_allocator.free(pcm);
        pcm = &.{};
    }
    core.close();
}
