const std = @import("std");
const Snapshot = @import("state");
const state_cdaudio = @import("cdaudio.zig");
const state_cdc = @import("cdc.zig");
const state_dma = @import("dma.zig");
const state_events = @import("events.zig");
const state_irq = @import("irq.zig");
const state_mdec = @import("mdec.zig");
const state_raster = @import("raster.zig");
const state_sio = @import("sio.zig");
const state_timer = @import("timer.zig");
const state_gte = @import("cpu/x86_64/gte.zig");
const state_r3000 = @import("cpu/x86_64/r3000.zig");
const bus = @import("bus.zig");
const card = @import("card.zig");
const gpu = @import("gpu.zig");
const upscale = @import("upscale.zig");
const machine = @import("machine.zig");
const pad = @import("pad.zig");
const spu = @import("spu.zig");

const VIDEO_MODE_CPU: u32 = 0;
const STICK_THRESHOLD = 64;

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
var system_loaded = false;
var toggle_held: [pad.PLAYERS]bool = @splat(false);
var right_stick: [pad.PLAYERS]u32 = @splat(0);

comptime {
    Snapshot.declare(walk);
}

fn walk(stream: *Snapshot.Stream) void {
    bus.serialize(stream);
    card.serialize(stream);
    state_cdaudio.serialize(stream);
    state_cdc.serialize(stream);
    state_dma.serialize(stream);
    state_events.serialize(stream);
    gpu.serialize(stream);
    state_irq.serialize(stream);
    state_mdec.serialize(stream);
    pad.serialize(stream);
    pad.serialize_taps(stream);
    state_raster.serialize(stream);
    state_sio.serialize(stream);
    spu.serialize(stream);
    state_timer.serialize(stream);
    state_gte.serialize(stream);
    state_r3000.serialize(stream);
    // the larger copy of the video memory exists only when drawing above 1x
    if (upscale.scale > 1) {
        stream.slice(std.mem.sliceAsBytes(upscale.vram));
        stream.slice(std.mem.sliceAsBytes(upscale.pixels));
    }
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Sony PlayStation",
        .extension = "ps1",
        .video_mode = VIDEO_MODE_CPU,
        .width = 320,
        .height = 240,
        .aspect = 4.0 / 3.0,
        .frames_per_second = 59.826,
        .sample_rate = spu.SAMPLE_RATE,
    };
}

export fn core_get_system() [*:0]const u8 {
    return "scph5501.bin";
}

export fn core_set_system(data: [*]const u8, size: usize) void {
    system_loaded = size == bus.BIOS_SIZE;
    if (system_loaded) {
        @memcpy(&bus.bios, data[0..size]);
    }
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!system_loaded) {
        return false;
    }
    card.format();
    if (save) |data| {
        if (save_size == card.SIZE) {
            @memcpy(&card.data, data[0..save_size]);
        }
    }
    card.changed = false;
    loaded = machine.load(content[0..content_size]);
    return loaded;
}

export fn core_renders_3d() void {}

export fn core_set_options(options: *const Options) void {
    upscale.set_height(options.resolution_height);
}

export fn core_set_clock(_: i64) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return "CIRCLE A\nCROSS B\nTRIANGLE X\nSQUARE Y\nSELECT SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\nL1 L\nR1 R\nL2 L2\nR2 R2\nL3 L3\nR3 R3\n";
}

fn bit(mask: u32, source: u5) u8 {
    return @intCast((mask >> source) & 1);
}

fn axis(value: u32) u8 {
    const signed: i32 = @max(-127, @as(i32, @as(i8, @bitCast(@as(u8, @truncate(value))))));
    return @intCast(@divTrunc((signed + 127) * 255 + 127, 254));
}

export fn core_set_stick_right(port: u32, value: u32) void {
    if (port < pad.PLAYERS) {
        right_stick[port] = value;
    }
}

export fn core_set_players(count: u32) void {
    pad.set_players(count);
}

export fn core_set_input(port: u32, mask: u32) void {
    if (port >= pad.PLAYERS) {
        return;
    }
    const controller = &pad.controllers[port];
    const first = [8]u5{ 2, 14, 15, 3, 6, 4, 7, 5 };
    const second = [8]u5{ 12, 13, 9, 8, 10, 0, 1, 11 };
    var buttons: [2]u8 = @splat(0);
    for (first, second, 0..) |low, high, target| {
        buttons[0] = buttons[0] | (bit(mask, low) << @intCast(target));
        buttons[1] = buttons[1] | (bit(mask, high) << @intCast(target));
    }
    const x: i32 = @as(i8, @bitCast(@as(u8, @truncate(mask >> 16))));
    const y: i32 = @as(i8, @bitCast(@as(u8, @truncate(mask >> 24))));
    const toggle = buttons[0] & 0x07 == 0x07;
    if (toggle and !toggle_held[port] and !controller.locked) {
        controller.analog = !controller.analog;
    }
    toggle_held[port] = toggle;
    if (!controller.analog) {
        if (y > STICK_THRESHOLD) {
            buttons[0] = buttons[0] | 0x10;
        }
        if (x > STICK_THRESHOLD) {
            buttons[0] = buttons[0] | 0x20;
        }
        if (y < -STICK_THRESHOLD) {
            buttons[0] = buttons[0] | 0x40;
        }
        if (x < -STICK_THRESHOLD) {
            buttons[0] = buttons[0] | 0x80;
        }
    }
    controller.buttons = buttons;
    controller.axes[0] = .{ axis(mask >> 16), 255 - axis(mask >> 24) };
    controller.axes[1] = .{ axis(right_stick[port]), 255 - axis(right_stick[port] >> 8) };
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    machine.run_frame();
}

export fn core_get_video(target: *Video) void {
    target.* = .{
        .pixels = &gpu.pixels,
        .width = gpu.width,
        .height = gpu.height,
        .pitch = gpu.MAX_WIDTH,
    };
    if (upscale.scale > 1) {
        target.* = .{
            .pixels = upscale.pixels.ptr,
            .width = gpu.width * upscale.scale,
            .height = gpu.height * upscale.scale,
            .pitch = gpu.MAX_WIDTH * upscale.scale,
        };
    }
}

export fn core_get_audio(target: *Audio) void {
    const frames = spu.output_frames;
    spu.output_frames = 0;
    target.* = .{
        .samples = &spu.output,
        .frames = frames,
    };
}

export fn core_get_save(target: *Save) void {
    const changed = card.changed;
    card.changed = false;
    target.* = .{
        .data = &card.data,
        .size = card.SIZE,
        .changed = changed,
    };
}

export fn core_unload() void {
    if (loaded) {
        machine.unload();
    }
    loaded = false;
}
