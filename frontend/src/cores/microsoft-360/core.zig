comptime {
    _ = @import("gpu/scaled_shaders.zig");
}

extern fn xenia_load_memory(content: [*]const u8, size: usize, save: ?[*]const u8, save_size: usize) bool;
extern fn xenia_get_save(size: *usize, changed: *bool) ?[*]const u8;
extern fn xenia_set_input(port: u32, mask: u32) void;
extern fn xenia_set_stick_right(port: u32, stick: u32) void;
extern fn xenia_set_players(count: u32) void;
extern fn xenia_get_audio(frames: *u32) ?[*]const i16;
extern fn xenia_run_frame() bool;
extern fn xenia_set_options(height: u32) void;
extern fn xenia_get_vulkan_needs(instance: ?*anyopaque, physical_device: ?*anyopaque, get_instance_proc_addr: ?*const anyopaque, needs: *Needs) void;
extern fn xenia_set_vulkan(context: *const Context) void;
extern fn xenia_get_vulkan_frame(frame: *VulkanFrame) void;
extern fn xenia_unload() void;
extern fn xenia_get_state(size: *usize) ?[*]const u8;
extern fn xenia_set_state(data: [*]const u8, size: usize) bool;

pub const VIDEO_MODE_VULKAN: u32 = 1;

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
    resolution_height: u32,
};

pub const Video = extern struct {
    pixels: [*]const u32,
    width: u32,
    height: u32,
    pitch: u32,
};

pub const Needs = extern struct {
    extensions: ?[*]const [*:0]const u8,
    extensions_count: u32,
    features: ?*const anyopaque,
};

pub const Context = extern struct {
    instance: ?*anyopaque,
    physical_device: ?*anyopaque,
    device: ?*anyopaque,
    queue: ?*anyopaque,
    queue_family: u32,
    features: u32,
    get_instance_proc_addr: ?*const anyopaque,
    queue_secondary: ?*anyopaque,
};

pub const VulkanFrame = extern struct {
    image: ?*anyopaque,
    view: ?*anyopaque,
    format: u32,
    width: u32,
    height: u32,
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

pub const Blob = extern struct {
    data: [*]const u8,
    size: usize,
};

var empty_pixel: [1]u32 = @splat(0);
var empty_sample: [2]i16 = @splat(0);
var empty_save: [1]u8 = @splat(0);

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Xbox 360",
        .extension = "iso",
        .video_mode = VIDEO_MODE_VULKAN,
        .width = 1280,
        .height = 720,
        .aspect = 16.0 / 9.0,
        .frames_per_second = 60.0,
        .sample_rate = 48000,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    return xenia_load_memory(content, content_size, save, save_size);
}

export fn core_renders_3d() void {}

export fn core_set_options(options: *const Options) void {
    xenia_set_options(options.resolution_height);
}

export fn core_set_input(port: u32, buttons: u32) void {
    xenia_set_input(port, buttons);
}

export fn core_get_keybinds() [*:0]const u8 {
    return "A B\nB A\nX Y\nY X\nBACK SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nLB L\nRB R\nLT L2\nRT R2\nL-STICK L3\nR-STICK R3\n";
}

export fn core_set_stick_right(port: u32, stick: u32) void {
    xenia_set_stick_right(port, stick);
}

export fn core_set_players(count: u32) void {
    xenia_set_players(count);
}

export fn core_set_clock(_: i64) void {}

export fn core_run_frame() void {
    _ = xenia_run_frame();
}

export fn core_get_vulkan_needs(instance: ?*anyopaque, physical_device: ?*anyopaque, get_instance_proc_addr: ?*const anyopaque, needs: *Needs) void {
    xenia_get_vulkan_needs(instance, physical_device, get_instance_proc_addr, needs);
}

export fn core_set_vulkan(context: *const Context) void {
    xenia_set_vulkan(context);
}

export fn core_get_vulkan_frame(frame: *VulkanFrame) void {
    xenia_get_vulkan_frame(frame);
}

export fn core_get_video(target: *Video) void {
    target.* = .{ .pixels = &empty_pixel, .width = 1, .height = 1, .pitch = 1 };
}

export fn core_get_audio(target: *Audio) void {
    var frames: u32 = 0;
    if (xenia_get_audio(&frames)) |samples| {
        target.* = .{ .samples = samples, .frames = frames };
        return;
    }
    target.* = .{ .samples = &empty_sample, .frames = 0 };
}

export fn core_get_save(target: *Save) void {
    var size: usize = 0;
    var changed = false;
    if (xenia_get_save(&size, &changed)) |data| {
        if (size > 0) {
            target.* = .{ .data = data, .size = size, .changed = changed };
            return;
        }
    }
    target.* = .{ .data = &empty_save, .size = 0, .changed = false };
}

export fn core_get_state(target: *Blob) void {
    var size: usize = 0;
    if (xenia_get_state(&size)) |data| {
        target.* = .{ .data = data, .size = size };
        return;
    }
    target.* = .{ .data = &empty_save, .size = 0 };
}

export fn core_set_state(data: [*]const u8, size: usize) bool {
    return xenia_set_state(data, size);
}

export fn core_unload() void {
    xenia_unload();
}
