const State = @import("state");
const save_state = @import("save.zig");
const std = @import("std");
const arm7 = @import("cpu.zig").arm7;
const gba = @import("gba.zig");
const memory = @import("memory.zig");
const video = @import("video.zig");
const renderer = @import("renderer.zig");
const audio = @import("audio.zig");
const savedata = @import("savedata.zig");
const overrides = @import("overrides.zig");
const gpio = @import("gpio.zig");

pub const VIDEO_MODE_CPU: u32 = 0;
pub const VIDEO_MODE_VULKAN: u32 = 1;

const FRAMES_PER_SECOND: f64 = 16777216.0 / 280896.0;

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
var started = false;

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Game Boy Advance",
        .extension = "gba",
        .video_mode = VIDEO_MODE_CPU,
        .width = video.HORIZONTAL_PIXELS,
        .height = video.VERTICAL_PIXELS,
        .aspect = 3.0 / 2.0,
        .frames_per_second = FRAMES_PER_SECOND,
        .sample_rate = audio.SAMPLE_RATE,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (content_size < 0xC0) {
        return false;
    }

    if (!started) {
        gba.start();
        started = true;
    }

    memory.load_rom(content[0..content_size]);

    if (save) |bytes| {
        savedata.load(bytes[0..save_size]);
    } else {
        savedata.load(&.{});
    }

    gpio.clear();
    overrides.apply_defaults(content_size);
    gba.reset();

    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return "A A\nB B\nSELECT SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nL L\nR R\n";
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port != 0) {
        return;
    }

    gba.set_keys(buttons & 0x3FF);
}

export fn core_set_clock(seconds: i64) void {
    gpio.clock_seconds = seconds;
}

comptime {
    State.declare(save_state.walk);
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }

    video.frame_ready = false;

    for (0..std.math.maxInt(usize)) |_| {
        if (video.frame_ready) {
            break;
        }

        arm7.run_loop(&gba.cpu);
    }
}

export fn core_get_video(target: *Video) void {
    target.* = .{
        .pixels = renderer.get_output().ptr,
        .width = video.HORIZONTAL_PIXELS,
        .height = video.VERTICAL_PIXELS,
        .pitch = video.HORIZONTAL_PIXELS,
    };
}

export fn core_get_audio(target: *Audio) void {
    const samples = audio.take_samples();

    target.* = .{
        .samples = samples.ptr,
        .frames = samples.len / 2,
    };
}

export fn core_get_save(target: *Save) void {
    target.* = .{
        .data = &savedata.data,
        .size = savedata.get_size(),
        .changed = savedata.take_dirty(),
    };
}

export fn core_unload() void {
    if (!loaded) {
        return;
    }

    gba.shutdown();
    loaded = false;
}
