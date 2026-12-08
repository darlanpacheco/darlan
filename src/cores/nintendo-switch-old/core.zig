const std = @import("std");
const pfs = @import("pfs.zig");
const nca = @import("nca.zig");
const keys_module = @import("keys.zig");
const kernel = @import("kernel.zig");
const services = @import("services.zig");
const am = @import("am.zig");
const render = @import("render.zig");
const vk = @import("vk.zig");
const hid = @import("hid.zig");
const audio = @import("audio.zig");

pub const VIDEO_MODE_VULKAN: u32 = 1;

const FRAME_INSTRUCTIONS: u64 = 20480000;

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

var keys: keys_module.Keys = .{};
var program_nca: nca.Nca = undefined;
var loaded = false;
var empty_pixel: [1]u32 = @splat(0);
var empty_save: [1]u8 = @splat(0);

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Nintendo Switch",
        .extension = "nsp",
        .video_mode = VIDEO_MODE_VULKAN,
        .width = 1920,
        .height = 1080,
        .aspect = 16.0 / 9.0,
        .frames_per_second = 60.0,
        .sample_rate = 48000,
    };
}

export fn core_get_system() [*:0]const u8 {
    return "prod.keys";
}

export fn core_set_system(data: [*]const u8, size: usize) void {
    keys.load(data[0..size]);
}

export fn core_set_vulkan(context: *const vk.Context) void {
    render.start(context);
}

export fn core_load(content: [*]const u8, content_size: usize, _: ?[*]const u8, _: usize) bool {
    const container = if (pfs.open(content[0..content_size])) |found| found else return false;
    var title_key: ?[16]u8 = null;
    for (0..container.count) |i| {
        if (pfs.ends_with(container.name(@intCast(i)), ".tik")) {
            if (nca.parse_ticket(container.bytes(@intCast(i)))) |ticket| {
                title_key = ticket.title_key;
            }
        }
    }
    var exefs: ?pfs.Container = null;
    for (0..container.count) |i| {
        const index: u32 = @intCast(i);
        if (!pfs.ends_with(container.name(index), ".nca")) {
            continue;
        }
        const opened = if (nca.open(container.bytes(index), &keys, title_key)) |found| found else continue;
        if (opened.content_type != 0) {
            continue;
        }
        program_nca = opened;
        for (0..4) |s| {
            if (opened.sections[s].present and opened.sections[s].fs_type == nca.FS_ROMFS) {
                services.set_romfs(&program_nca, s);
            }
        }
        for (0..4) |s| {
            const region = if (nca.pfs_region(&opened.sections[s])) |found| found else continue;
            const size: usize = @intCast(region[1]);
            const buffer = if (std.heap.page_allocator.alloc(u8, size)) |found| found else |_| return false;
            if (!opened.read(s, region[0], buffer)) {
                continue;
            }
            exefs = pfs.open(buffer);
            if (exefs) |candidate| {
                if (candidate.find("main.npdm") != null) {
                    break;
                }
            }
            exefs = null;
        }
    }
    const program = if (exefs) |found| found else return false;
    kernel.a64.jit_module.start();
    services.init();
    if (!kernel.boot(&program)) {
        return false;
    }
    am.start(kernel.program_id);
    loaded = true;
    return true;
}

export fn core_set_options(options: *const Options) void {
    render.anisotropy_option = options.anisotropic;
}

export fn core_get_keybinds() [*:0]const u8 {
    return "A A\nB B\nX X\nY Y\nMINUS SELECT\nPLUS START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nL L\nR R\nZL L2\nZR R2\nL-STICK L3\nR-STICK R3\n";
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port == 0) {
        hid.buttons = buttons;
    }
}

export fn core_set_clock(_: i64) void {}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    const result = kernel.run(FRAME_INSTRUCTIONS);
    if (result != .running) {
        loaded = false;
    }
}

export fn core_get_video(target: *Video) void {
    target.* = .{ .pixels = &empty_pixel, .width = 1, .height = 1, .pitch = 1 };
}

export fn core_get_vulkan_frame(target: *render.Frame) void {
    target.* = render.front_frame();
}

export fn core_get_audio(target: *Audio) void {
    var frames: usize = 0;
    const samples = audio.take(&frames);
    target.* = .{ .samples = samples, .frames = frames };
}

export fn core_get_save(target: *Save) void {
    target.* = .{ .data = &empty_save, .size = 0, .changed = false };
}

export fn core_unload() void {
    loaded = false;
    kernel.stop_cores();
}
