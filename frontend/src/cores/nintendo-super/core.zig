const Snapshot = @import("state");
const state_apu = @import("apu.zig");
const state_bus = @import("bus.zig");
const state_dma = @import("dma.zig");
const state_ppu = @import("ppu.zig");
const state_sa1 = @import("sa1.zig");
const state_sdd1 = @import("sdd1.zig");
const state_superfx = @import("superfx.zig");
const std = @import("std");
const cart = @import("cart.zig");
const dsp = @import("dsp.zig");
const machine = @import("machine.zig");
const input = @import("input.zig");
const render = @import("render.zig");

pub const VIDEO_MODE_CPU: u32 = 0;
pub const SAMPLE_RATE: u32 = 32045;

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

const WIDTH: usize = 256;
const HEIGHT: usize = 224;

var loaded = false;
var save_shadow: [0x100000]u8 = @splat(0);

comptime {
    Snapshot.declare(walk);
}

fn walk(stream: *Snapshot.Stream) void {
    state_apu.serialize(stream);
    state_bus.serialize(stream);
    cart.serialize(stream);
    state_dma.serialize(stream);
    dsp.serialize(stream);
    input.serialize(stream);
    machine.serialize(stream);
    state_ppu.serialize(stream);
    render.serialize(stream);
    state_sa1.serialize(stream);
    state_sdd1.serialize(stream);
    state_superfx.serialize(stream);
    // the processors point at their buses
    stream.fields_except(&state_apu.spc, &.{"bus"});
    stream.fields_except(&state_bus.cpum, &.{"rw_index"});
    stream.fields_except(&machine.core_cpu, &.{"bus"});
    stream.fields_except(&state_sa1.sa1, &.{"rw_index"});
    stream.fields_except(&state_sa1.core, &.{"bus"});
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Nintendo Super Nintendo",
        .extension = "sfc",
        .video_mode = VIDEO_MODE_CPU,
        .width = WIDTH,
        .height = HEIGHT,
        .aspect = 4.0 / 3.0,
        .frames_per_second = 21477272.7 / (1364.0 * 262.0),
        .sample_rate = SAMPLE_RATE,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!machine.load(content[0..content_size], save, save_size)) {
        return false;
    }
    @memcpy(save_shadow[0..cart.ram_size], cart.save_bytes());
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

fn button(buttons: u32, bit: u5) u16 {
    return @intCast((buttons >> bit) & 1);
}

export fn core_get_keybinds() [*:0]const u8 {
    return "B B\nY Y\nSELECT SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nA A\nX X\nL L\nR R\n";
}

export fn core_set_players(count: u32) void {
    input.set_players(count);
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port >= input.PLAYERS) {
        return;
    }
    var pad: u16 = 0;
    pad = pad | (button(buttons, 1) << 0);
    pad = pad | (button(buttons, 11) << 1);
    pad = pad | (button(buttons, 2) << 2);
    pad = pad | (button(buttons, 3) << 3);
    pad = pad | (button(buttons, 6) << 4);
    pad = pad | (button(buttons, 7) << 5);
    pad = pad | (button(buttons, 5) << 6);
    pad = pad | (button(buttons, 4) << 7);
    pad = pad | (button(buttons, 0) << 8);
    pad = pad | (button(buttons, 10) << 9);
    pad = pad | (button(buttons, 9) << 10);
    pad = pad | (button(buttons, 8) << 11);
    input.set_buttons(port, pad);
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    machine.run_frame();
}

export fn core_get_video(target: *Video) void {
    render.compose();
    target.* = .{
        .pixels = &render.video,
        .width = render.video_width,
        .height = render.video_height,
        .pitch = 512,
    };
}

export fn core_get_audio(target: *Audio) void {
    const frames = dsp.output_pos;
    dsp.output_pos = 0;
    target.* = .{
        .samples = &dsp.output,
        .frames = frames,
    };
}

export fn core_get_save(target: *Save) void {
    const bytes = cart.save_bytes();
    const changed = !std.mem.eql(u8, bytes, save_shadow[0..bytes.len]);
    if (changed) {
        @memcpy(save_shadow[0..bytes.len], bytes);
    }
    target.* = .{
        .data = bytes.ptr,
        .size = bytes.len,
        .changed = changed,
    };
}

export fn core_unload() void {
    loaded = false;
}
