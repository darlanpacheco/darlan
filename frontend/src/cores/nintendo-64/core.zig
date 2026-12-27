const cpu = @import("cpu.zig");
const device = @import("device.zig");
const cart = @import("cart.zig");
const vi = @import("vi.zig");
const renderer = @import("renderer.zig");
const scanout = @import("scanout.zig");
const commands = @import("commands.zig");
const ai = @import("ai.zig");
const rdram = @import("rdram.zig");
const controller = @import("controller.zig");
const vk = @import("vk.zig");
const output = @import("output.zig");
const state_pif = @import("pif.zig");
const state_mi = @import("mi.zig");
const state_pi = @import("pi.zig");
const state_ri = @import("ri.zig");
const state_rsp = @import("rsp.zig");
const state_rdp = @import("rdp.zig");
const state_si = @import("si.zig");
const Snapshot = @import("state");

pub const VIDEO_MODE_CPU: u32 = 0;
pub const VIDEO_MODE_VULKAN: u32 = 1;

const SAMPLE_RATE: u32 = 44100;
const AUDIO_FRAMES_MAX: usize = 4096;

const BUTTON_A: u32 = 1 << 0;
const BUTTON_B: u32 = 1 << 1;
const BUTTON_START: u32 = 1 << 3;
const BUTTON_RIGHT: u32 = 1 << 4;
const BUTTON_LEFT: u32 = 1 << 5;
const BUTTON_UP: u32 = 1 << 6;
const BUTTON_DOWN: u32 = 1 << 7;
const BUTTON_R: u32 = 1 << 8;
const BUTTON_L: u32 = 1 << 9;
const BUTTON_X: u32 = 1 << 10;
const BUTTON_Y: u32 = 1 << 11;
const BUTTON_L2: u32 = 1 << 12;
const BUTTON_R2: u32 = 1 << 13;
const BUTTON_R3: u32 = 1 << 15;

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

var loaded = false;
var empty_pixel: [1]u32 = @splat(0);
var audio_output: [AUDIO_FRAMES_MAX * 2]i16 = @splat(0);
var audio_frames: usize = 0;
var resample_phase: f64 = 0;
var last_left: i32 = 0;
var last_right: i32 = 0;
var empty_save: [1]u8 = @splat(0);

fn resample_audio() void {
    const source = ai.take_samples();
    const source_frames = source.len / 2;
    const step = @as(f64, @floatFromInt(ai.sample_rate)) / @as(f64, SAMPLE_RATE);

    audio_frames = 0;

    if (source_frames == 0) {
        return;
    }

    for (0..AUDIO_FRAMES_MAX) |_| {
        const position = resample_phase;
        const index: usize = @intFromFloat(position);

        if (index >= source_frames) {
            break;
        }

        const fraction = position - @as(f64, @floatFromInt(index));
        const left_a: f64 = @floatFromInt(source[index * 2]);
        const right_a: f64 = @floatFromInt(source[index * 2 + 1]);
        var left_b = left_a;
        var right_b = right_a;

        if (index + 1 < source_frames) {
            left_b = @floatFromInt(source[(index + 1) * 2]);
            right_b = @floatFromInt(source[(index + 1) * 2 + 1]);
        }

        audio_output[audio_frames * 2] = @intFromFloat(left_a + (left_b - left_a) * fraction);
        audio_output[audio_frames * 2 + 1] = @intFromFloat(right_a + (right_b - right_a) * fraction);
        audio_frames = audio_frames + 1;
        resample_phase = resample_phase + step;
    }

    resample_phase = resample_phase - @as(f64, @floatFromInt(source_frames));

    if (resample_phase < 0) {
        resample_phase = 0;
    }
}

fn walk(stream: *Snapshot.Stream) void {
    cpu.r4300.serialize(stream);
    ai.serialize(stream);
    cart.serialize(stream);
    commands.serialize(stream);
    rdram.serialize(stream);
    vi.serialize(stream);
    state_pif.serialize(stream);
    state_mi.serialize(stream);
    state_pi.serialize(stream);
    state_ri.serialize(stream);
    state_rsp.serialize(stream);
    state_rdp.serialize(stream);
    state_si.serialize(stream);
    renderer.serialize(stream);
    scanout.serialize(stream);
    stream.fields(.{ &audio_frames, &resample_phase, &last_left, &last_right });
}

comptime {
    Snapshot.declare(walk);
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Nintendo 64",
        .extension = "z64",
        .video_mode = VIDEO_MODE_VULKAN,
        .width = 320,
        .height = 240,
        .aspect = 4.0 / 3.0,
        .frames_per_second = 60.0,
        .sample_rate = SAMPLE_RATE,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    var save_bytes: []const u8 = &.{};

    if (save) |bytes| {
        save_bytes = bytes[0..save_size];
    }

    if (!cart.load(content[0..content_size], save_bytes)) {
        return false;
    }

    renderer.start();
    scanout.start();
    commands.start();

    device.start();
    device.poweron();
    device.boot();

    resample_phase = 0;
    audio_frames = 0;
    loaded = true;
    return true;
}

pub const VulkanFrame = extern struct {
    image: ?*anyopaque,
    view: ?*anyopaque,
    format: u32,
    width: u32,
    height: u32,
};

export fn core_set_vulkan(context: *const vk.Context) void {
    vk.start(context);
}

export fn core_get_vulkan_frame(target: *VulkanFrame) void {
    target.* = .{
        .image = @ptrCast(output.image),
        .view = @ptrCast(output.view),
        .format = @intCast(output.FORMAT),
        .width = output.width,
        .height = output.height,
    };
}

export fn core_set_options(options: *const Options) void {
    const height = options.resolution_height;
    renderer.factor = if (height == 0) 1 else @min((height + 239) / 240, 9);
}

export fn core_get_keybinds() [*:0]const u8 {
    return "A A\nB B\nZ L2\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nL L\nR R\nC-UP X\nC-DOWN R3\nC-LEFT Y\nC-RIGHT R2\n";
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port >= controller.PORT_COUNT) {
        return;
    }

    var first: u8 = 0;
    var second: u8 = 0;

    if ((buttons & BUTTON_A) != 0) first = first | 0x80;
    if ((buttons & BUTTON_B) != 0) first = first | 0x40;
    if ((buttons & BUTTON_L2) != 0) first = first | 0x20;
    if ((buttons & BUTTON_START) != 0) first = first | 0x10;
    if ((buttons & BUTTON_UP) != 0) first = first | 0x08;
    if ((buttons & BUTTON_DOWN) != 0) first = first | 0x04;
    if ((buttons & BUTTON_LEFT) != 0) first = first | 0x02;
    if ((buttons & BUTTON_RIGHT) != 0) first = first | 0x01;
    if ((buttons & BUTTON_L) != 0) second = second | 0x20;
    if ((buttons & BUTTON_R) != 0) second = second | 0x10;
    if ((buttons & BUTTON_X) != 0) second = second | 0x08;
    if ((buttons & BUTTON_R3) != 0) second = second | 0x04;
    if ((buttons & BUTTON_Y) != 0) second = second | 0x02;
    if ((buttons & BUTTON_R2) != 0) second = second | 0x01;

    controller.input[port] = .{ first, second, @truncate(buttons >> 16), @truncate(buttons >> 24) };
}

export fn core_set_players(count: u32) void {
    for (&controller.connected, 0..) |*connected, port| {
        connected.* = port == 0 or port < count;
    }
}

export fn core_set_clock(_: i64) void {}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }

    vi.frame_ready = false;

    cpu.r4300.run();

    renderer.finish_list();
    scanout.run();
    resample_audio();
}

export fn core_get_video(target: *Video) void {
    target.* = .{
        .pixels = &empty_pixel,
        .width = 1,
        .height = 1,
        .pitch = 1,
    };
}

export fn core_get_audio(target: *Audio) void {
    target.* = .{
        .samples = &audio_output,
        .frames = audio_frames,
    };
}

export fn core_get_save(target: *Save) void {
    const data = cart.get_save();

    if (data.len == 0) {
        target.* = .{
            .data = &empty_save,
            .size = 0,
            .changed = false,
        };
        return;
    }

    target.* = .{
        .data = data.ptr,
        .size = data.len,
        .changed = cart.take_save_changed(),
    };
}

export fn core_unload() void {
    loaded = false;
    output.stop();
    vk.stop();
}
