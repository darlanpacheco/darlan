const State = @import("state");
const vdp = @import("vdp.zig");
const std = @import("std");
const cart = @import("cart.zig");
const machine = @import("machine.zig");
const psg = @import("psg.zig");
const render = @import("render.zig");

const VIDEO_MODE_CPU: u32 = 0;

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
var save_shadow: [cart.RAM_SIZE]u8 = @splat(0);

comptime {
    State.declare(walk);
}

fn walk(stream: *State.Stream) void {
    for (&[_]*const fn (*State.Stream) void{ cart.serialize, machine.serialize, psg.serialize, render.serialize, vdp.serialize }) |module| {
        module(stream);
    }
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Sega Master System",
        .extension = "sms",
        .video_mode = VIDEO_MODE_CPU,
        .width = render.WIDTH,
        .height = render.HEIGHT,
        .aspect = 4.0 / 3.0,
        .frames_per_second = machine.frames_per_second(),
        .sample_rate = psg.SAMPLE_RATE,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!cart.load(content[0..content_size], save, save_size)) {
        return false;
    }
    machine.reset();
    @memcpy(&save_shadow, &cart.ram);
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return "BUTTON-1 B\nBUTTON-2 A\nPAUSE START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

fn button(buttons: u32, bit: u5) u8 {
    return @intCast((buttons >> bit) & 1);
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port > 1) {
        return;
    }
    var pad: u8 = 0;
    pad = pad | (button(buttons, 6) << 0);
    pad = pad | (button(buttons, 7) << 1);
    pad = pad | (button(buttons, 5) << 2);
    pad = pad | (button(buttons, 4) << 3);
    pad = pad | (button(buttons, 1) << 4);
    pad = pad | (button(buttons, 0) << 5);
    machine.pads[port] = pad;
    if (port == 0) {
        machine.set_pause(button(buttons, 3) != 0);
    }
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    machine.run_frame();
}

export fn core_get_video(target: *Video) void {
    target.* = .{
        .pixels = &render.video,
        .width = render.WIDTH,
        .height = render.HEIGHT,
        .pitch = render.WIDTH,
    };
}

export fn core_get_audio(target: *Audio) void {
    const frames = psg.output_frames;
    psg.output_frames = 0;
    target.* = .{
        .samples = &psg.output,
        .frames = frames,
    };
}

export fn core_get_save(target: *Save) void {
    const size: usize = if (cart.ram_used) cart.RAM_SIZE else 0;
    const changed = size != 0 and !std.mem.eql(u8, &cart.ram, &save_shadow);
    if (changed) {
        @memcpy(&save_shadow, &cart.ram);
    }
    target.* = .{
        .data = &cart.ram,
        .size = size,
        .changed = changed,
    };
}

export fn core_unload() void {
    loaded = false;
}
