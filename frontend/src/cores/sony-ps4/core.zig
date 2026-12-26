extern fn ps4_load(content: [*]const u8, size: usize, save: ?[*]const u8, save_size: usize) bool;
extern fn ps4_get_vulkan_needs(instance: ?*anyopaque, physical_device: ?*anyopaque, get_instance_proc_addr: ?*const anyopaque, needs: *Needs) void;
extern fn ps4_set_vulkan(context: *const Context) void;
extern fn ps4_set_options(scale: u32, anisotropy: u32) void;
extern fn ps4_set_input(port: u32, buttons: u32) void;
extern fn ps4_set_players(count: u32) void;
extern fn ps4_set_stick_right(port: u32, stick: u32) void;
extern fn ps4_run_frame() void;
extern fn ps4_get_vulkan_frame(frame: *VulkanFrame) void;
extern fn ps4_get_audio(frames: *u32) ?[*]const i16;
extern fn ps4_get_save(size: *usize, changed: *bool) ?[*]const u8;
extern fn ps4_unload() void;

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
    anisotropic: u32,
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

var empty_pixel: [1]u32 = @splat(0);
var empty_sample: [2]i16 = @splat(0);
var empty_save: [1]u8 = @splat(0);

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "PlayStation 4",
        .extension = "tar",
        .video_mode = VIDEO_MODE_VULKAN,
        .width = 1920,
        .height = 1080,
        .aspect = 16.0 / 9.0,
        .frames_per_second = 60.0,
        .sample_rate = 48000,
    };
}

export fn core_get_vulkan_needs(instance: ?*anyopaque, physical_device: ?*anyopaque, get_instance_proc_addr: ?*const anyopaque, needs: *Needs) void {
    ps4_get_vulkan_needs(instance, physical_device, get_instance_proc_addr, needs);
}

export fn core_set_vulkan(context: *const Context) void {
    ps4_set_vulkan(context);
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    return ps4_load(content, content_size, save, save_size);
}

export fn core_set_options(options: *const Options) void {
    ps4_set_options(options.resolution_height, options.anisotropic);
}

export fn core_get_keybinds() [*:0]const u8 {
    return "CIRCLE A\nCROSS B\nTRIANGLE X\nSQUARE Y\nSHARE SELECT\nOPTIONS START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nL1 L\nR1 R\nR2 R2\nL2 L2\nL3 L3\nR3 R3\n";
}

export fn core_set_input(port: u32, buttons: u32) void {
    ps4_set_input(port, buttons);
}

export fn core_set_stick_right(port: u32, stick: u32) void {
    ps4_set_stick_right(port, stick);
}

export fn core_set_players(count: u32) void {
    ps4_set_players(count);
}

export fn core_set_clock(_: i64) void {}

export fn core_run_frame() void {
    ps4_run_frame();
}

export fn core_get_video(target: *Video) void {
    target.* = .{ .pixels = &empty_pixel, .width = 1, .height = 1, .pitch = 1 };
}

export fn core_get_vulkan_frame(frame: *VulkanFrame) void {
    ps4_get_vulkan_frame(frame);
}

export fn core_get_audio(target: *Audio) void {
    var frames: u32 = 0;
    if (ps4_get_audio(&frames)) |samples| {
        target.* = .{ .samples = samples, .frames = frames };
        return;
    }
    target.* = .{ .samples = &empty_sample, .frames = 0 };
}

export fn core_get_save(target: *Save) void {
    var size: usize = 0;
    var changed: bool = false;
    if (ps4_get_save(&size, &changed)) |data| {
        target.* = .{ .data = data, .size = size, .changed = changed };
        return;
    }
    target.* = .{ .data = &empty_save, .size = 0, .changed = false };
}

export fn core_unload() void {
    ps4_unload();
}
