pub const VIDEO_MODE_SOFTWARE: u32 = 0;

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

pub const Audio = extern struct {
    samples: [*]const i16,
    frames: usize,
};

pub const Save = extern struct {
    data: [*]const u8,
    size: usize,
    changed: bool,
};

extern fn ps2_load_memory(data: [*]const u8, size: usize) bool;
extern fn ps2_set_bios(data: [*]const u8, size: usize) void;
extern fn ps2_set_shader(name: [*:0]const u8, data: [*]const u8, size: usize) void;
extern fn ps2_set_save(data: [*]const u8, size: usize) void;
extern fn ps2_get_save(size: *usize, changed: *bool) ?[*]const u8;
extern fn ps2_set_input(port: u32, mask: u32) void;
extern fn ps2_set_stick_right(port: u32, stick: u32) void;
extern fn ps2_set_players(count: u32) void;
extern fn ps2_run_frame() bool;
extern fn ps2_set_options(height: u32, anisotropy: u32) void;
extern fn ps2_get_pixels(width: *u32, height: *u32) ?[*]const u32;
extern fn ps2_get_audio(frames: *u32) ?[*]const i16;
extern fn ps2_get_state(size: *usize) ?[*]const u8;
extern fn ps2_set_state(data: [*]const u8, size: usize) bool;
extern fn ps2_unload() void;

const shader_names = [_][*:0]const u8{ "tfx.glsl", "convert.glsl", "present.glsl", "interlace.glsl", "merge.glsl", "imgui.glsl" };
const shader_data = [_][]const u8{
    @embedFile("shaders/tfx.glsl"),
    @embedFile("shaders/convert.glsl"),
    @embedFile("shaders/present.glsl"),
    @embedFile("shaders/interlace.glsl"),
    @embedFile("shaders/merge.glsl"),
    @embedFile("shaders/imgui.glsl"),
};

var empty_pixel: [1]u32 = @splat(0);
var empty_sample: [2]i16 = @splat(0);
var empty_save: [1]u8 = @splat(0);

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Sony PlayStation 2",
        .extension = "ps2",
        .video_mode = VIDEO_MODE_SOFTWARE,
        .width = 640,
        .height = 448,
        .aspect = 4.0 / 3.0,
        .frames_per_second = 60.0,
        .sample_rate = 48000,
    };
}

export fn core_load(content: [*]const u8, size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (save) |bytes| {
        if (save_size > 0) ps2_set_save(bytes, save_size);
    }
    for (0..shader_names.len) |index| {
        ps2_set_shader(shader_names[index], shader_data[index].ptr, shader_data[index].len);
    }
    return ps2_load_memory(content, size);
}

export fn core_get_keybinds() [*:0]const u8 {
    return "CIRCLE A\nCROSS B\nTRIANGLE X\nSQUARE Y\nSELECT SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nL1 L\nR1 R\nL2 L2\nR2 R2\nL3 L3\nR3 R3\n";
}

export fn core_get_system() [*:0]const u8 {
    return "scph77001-us.bin";
}

export fn core_set_system(data: [*]const u8, size: usize) void {
    ps2_set_bios(data, size);
}

export fn core_renders_3d() void {}

export fn core_set_options(options: *const Options) void {
    ps2_set_options(options.resolution_height, options.anisotropic);
}

export fn core_set_input(port: u32, mask: u32) void {
    ps2_set_input(port, mask);
}

export fn core_set_stick_right(port: u32, stick: u32) void {
    ps2_set_stick_right(port, stick);
}

export fn core_set_players(count: u32) void {
    ps2_set_players(count);
}

export fn core_set_clock(_: i64) void {}

export fn core_run_frame() void {
    _ = ps2_run_frame();
}

export fn core_get_video(target: *Video) void {
    var width: u32 = 0;
    var height: u32 = 0;
    if (ps2_get_pixels(&width, &height)) |pixels| {
        target.* = .{ .pixels = pixels, .width = width, .height = height, .pitch = width };
    } else {
        target.* = .{ .pixels = &empty_pixel, .width = 1, .height = 1, .pitch = 1 };
    }
}

export fn core_get_audio(target: *Audio) void {
    var frames: u32 = 0;
    if (ps2_get_audio(&frames)) |samples| {
        target.* = .{ .samples = samples, .frames = frames };
    } else {
        target.* = .{ .samples = &empty_sample, .frames = 0 };
    }
}

export fn core_get_save(target: *Save) void {
    var size: usize = 0;
    var changed: bool = false;
    if (ps2_get_save(&size, &changed)) |data| {
        target.* = .{ .data = data, .size = size, .changed = changed };
    } else {
        target.* = .{ .data = &empty_save, .size = 0, .changed = false };
    }
}

pub const State = extern struct {
    data: [*]const u8,
    size: usize,
};

export fn core_get_state(target: *State) void {
    var size: usize = 0;
    const data = ps2_get_state(&size);
    target.* = .{
        .data = data orelse &empty_save,
        .size = if (data == null) 0 else size,
    };
}

export fn core_set_state(data: [*]const u8, size: usize) bool {
    return ps2_set_state(data, size);
}

export fn core_unload() void {
    ps2_unload();
}
