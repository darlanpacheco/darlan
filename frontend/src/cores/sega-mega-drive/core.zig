const Snapshot = @import("state");
const state_eeprom = @import("eeprom.zig");
const state_psg = @import("psg.zig");
const state_ym2612 = @import("ym2612.zig");
const std = @import("std");
const cart = @import("cart.zig");
const machine = @import("machine.zig");
const sound = @import("sound.zig");
const render = @import("render.zig");
const vdp = @import("vdp.zig");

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
var save_shadow: [cart.SAVE_CAPACITY]u8 = @splat(0);

comptime {
    Snapshot.declare(walk);
}

fn walk(stream: *Snapshot.Stream) void {
    cart.serialize(stream);
    state_eeprom.serialize(stream);
    machine.serialize(stream);
    state_psg.serialize(stream);
    render.serialize(stream);
    sound.serialize(stream);
    vdp.serialize(stream);
    state_ym2612.serialize(stream);
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Sega Mega Drive",
        .extension = "gen",
        .video_mode = VIDEO_MODE_CPU,
        .width = render.WIDTH,
        .height = 224,
        .aspect = 4.0 / 3.0,
        .frames_per_second = machine.frames_per_second(),
        .sample_rate = sound.SAMPLE_RATE,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!cart.load(content[0..content_size], save, save_size)) {
        return false;
    }
    machine.reset();
    @memcpy(&save_shadow, &cart.save);
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return "A Y\nB B\nC A\nX L\nY X\nZ R\nMODE SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

fn button(buttons: u32, bit: u5) u32 {
    return (buttons >> bit) & 1;
}

export fn core_set_players(count: u32) void {
    machine.players = count;
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port >= machine.PLAYERS) {
        return;
    }
    const sources = [12]u5{ 6, 7, 5, 4, 1, 0, 11, 3, 8, 10, 9, 2 };
    var pad: u32 = 0;
    for (sources, 0..) |source, index| {
        pad = pad | (button(buttons, source) << @as(u5, @intCast(index)));
    }
    machine.pads[port] = pad;
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    machine.run_frame();
}

export fn core_get_video(target: *Video) void {
    const scale: u32 = if (vdp.interlace) 2 else 1;
    const top: u32 = @as(u32, if (vdp.pal) 0 else 8) * scale;
    const height: u32 = @as(u32, if (vdp.pal) 240 else 224) * scale;
    target.* = .{
        .pixels = render.video[top * render.WIDTH ..].ptr,
        .width = render.view_width,
        .height = height,
        .pitch = render.WIDTH,
    };
}

export fn core_get_audio(target: *Audio) void {
    const frames = sound.output_frames;
    sound.output_frames = 0;
    target.* = .{
        .samples = &sound.output,
        .frames = frames,
    };
}

export fn core_get_save(target: *Save) void {
    const size = cart.save_size;
    const changed = size != 0 and !std.mem.eql(u8, cart.save[0..size], save_shadow[0..size]);
    if (changed) {
        @memcpy(&save_shadow, &cart.save);
    }
    target.* = .{
        .data = &cart.save,
        .size = size,
        .changed = changed,
    };
}

export fn core_unload() void {
    loaded = false;
    cart.unload();
}
