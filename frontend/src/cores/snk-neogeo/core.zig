const Snapshot = @import("state");
const state_rtc = @import("rtc.zig");
const state_ym2610 = @import("ym2610.zig");
const std = @import("std");
const rom = @import("rom.zig");
const machine = @import("machine.zig");
const video = @import("video.zig");

pub const VIDEO_MODE_CPU: u32 = 0;
pub const SAMPLE_RATE: u32 = 55555;

const FRAMES_PER_SECOND: f64 = 12000000.0 / @as(f64, @floatFromInt(machine.CYCLES_PER_FRAME));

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
var game_buffer: [64]u8 = undefined;
var game_length: usize = 0;

comptime {
    Snapshot.declare(walk);
}

fn walk(stream: *Snapshot.Stream) void {
    machine.serialize(stream);
    state_rtc.serialize(stream);
    video.serialize(stream);
    state_ym2610.serialize(stream);
    // the cartridge's protection chips rewrite these bytes of the program
    stream.slice(rom.code[0x100..0x104]);
    stream.slice(rom.code[0x400..0x404]);
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "SNK Neo Geo",
        .extension = "neo",
        .video_mode = VIDEO_MODE_CPU,
        .width = @intCast(video.WIDTH),
        .height = @intCast(video.HEIGHT),
        .aspect = 4.0 / 3.0,
        .frames_per_second = FRAMES_PER_SECOND,
        .sample_rate = SAMPLE_RATE,
    };
}

export fn core_get_system() [*:0]const u8 {
    return "neogeo.zip";
}

export fn core_set_system(data: [*]const u8, size: usize) void {
    system_loaded = rom.load_system(data[0..size]);
}

export fn core_set_game(name: [*]const u8, size: usize) void {
    var length = size;
    if (length > game_buffer.len) {
        length = game_buffer.len;
    }
    @memcpy(game_buffer[0..length], name[0..length]);
    game_length = length;
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!system_loaded) {
        return false;
    }
    if (!rom.load(content[0..content_size], game_buffer[0..game_length])) {
        return false;
    }
    machine.reset();
    @memset(&machine.backup_ram, 0);
    if (save) |bytes| {
        var count = save_size;
        if (count > machine.backup_ram.len) {
            count = machine.backup_ram.len;
        }
        @memcpy(machine.backup_ram[0..count], bytes[0..count]);
    }
    machine.skip_bios_intro();
    machine.backup_dirty = false;
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(seconds: i64) void {
    machine.clock_seconds = seconds;
}

fn button(buttons: u32, bit: u5) bool {
    return ((buttons >> bit) & 1) != 0;
}

fn set_bit(value: u8, mask: u8, pressed: bool) u8 {
    if (pressed) {
        return value | mask;
    }
    return value & ~mask;
}

export fn core_get_keybinds() [*:0]const u8 {
    return "A B\nB A\nC Y\nD X\nCOIN SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port > 1) {
        return;
    }
    var joystick: u8 = 0;
    joystick = set_bit(joystick, 0x01, button(buttons, 6));
    joystick = set_bit(joystick, 0x02, button(buttons, 7));
    joystick = set_bit(joystick, 0x04, button(buttons, 5));
    joystick = set_bit(joystick, 0x08, button(buttons, 4));
    joystick = set_bit(joystick, 0x10, button(buttons, 1));
    joystick = set_bit(joystick, 0x20, button(buttons, 0));
    joystick = set_bit(joystick, 0x40, button(buttons, 11));
    joystick = set_bit(joystick, 0x80, button(buttons, 10));
    var start = machine.inputs[2];
    var coin = machine.inputs[3];
    if (port == 0) {
        machine.inputs[0] = joystick;
        start = set_bit(start, 0x01, button(buttons, 3));
        coin = set_bit(coin, 0x01, button(buttons, 2));
    } else {
        machine.inputs[1] = joystick;
        start = set_bit(start, 0x04, button(buttons, 3));
        coin = set_bit(coin, 0x02, button(buttons, 2));
    }
    machine.inputs[2] = start;
    machine.inputs[3] = coin;
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    machine.run_frame();
}

export fn core_get_video(target: *Video) void {
    target.* = .{
        .pixels = &video.pixels,
        .width = @intCast(video.WIDTH),
        .height = @intCast(video.HEIGHT),
        .pitch = @intCast(video.WIDTH),
    };
}

export fn core_get_audio(target: *Audio) void {
    target.* = .{
        .samples = &machine.audio,
        .frames = machine.audio_frames,
    };
}

export fn core_get_save(target: *Save) void {
    target.* = .{
        .data = &machine.backup_ram,
        .size = machine.backup_ram.len,
        .changed = machine.take_backup_dirty(),
    };
}

export fn core_unload() void {
    loaded = false;
}
