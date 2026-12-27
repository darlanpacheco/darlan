const Snapshot = @import("state");
const state_sound = @import("sound.zig");
const std = @import("std");
const rom = @import("rom.zig");
const machine = @import("machine.zig");
const video = @import("video.zig");
const qsound = @import("qsound.zig");
const eeprom = @import("eeprom.zig");
const players = @import("players.zig");

var buttons_held: [players.PLAYERS]u32 = @splat(0);

pub const VIDEO_MODE_CPU: u32 = 0;
pub const VIDEO_MODE_VULKAN: u32 = 1;

const FRAMES_PER_SECOND: f64 = 11800000.0 / @as(f64, machine.CYCLES_PER_FRAME);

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
var game_buffer: [64]u8 = undefined;
var game_length: usize = 0;

comptime {
    Snapshot.declare(walk);
}

fn walk(stream: *Snapshot.Stream) void {
    eeprom.serialize(stream);
    machine.serialize(stream);
    qsound.serialize(stream);
    state_sound.serialize(stream);
    video.serialize(stream);
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Capcom CPS2",
        .extension = "cps2",
        .video_mode = VIDEO_MODE_CPU,
        .width = @intCast(video.WIDTH),
        .height = @intCast(video.HEIGHT),
        .aspect = 4.0 / 3.0,
        .frames_per_second = FRAMES_PER_SECOND,
        .sample_rate = qsound.SAMPLE_RATE,
    };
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
    if (!rom.load(content[0..content_size], game_buffer[0..game_length])) {
        return false;
    }
    if (save) |bytes| {
        eeprom.load(bytes[0..save_size]);
    } else {
        eeprom.load(&.{});
    }
    machine.reset();
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

fn set_bit(value: u8, mask: u8, pressed: bool) u8 {
    if (pressed) {
        return value | mask;
    }
    return value & ~mask;
}

fn button(buttons: u32, bit: u5) bool {
    return ((buttons >> bit) & 1) != 0;
}

export fn core_get_keybinds() [*:0]const u8 {
    return "LIGHT-PUNCH Y\nMEDIUM-PUNCH X\nHEAVY-PUNCH R\nLIGHT-KICK B\nMEDIUM-KICK A\nHEAVY-KICK R2\nCOIN SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

const line_sources = [players.BUTTONS]u5{ 6, 7, 5, 4, 2, 3, 11, 10, 8, 1, 0, 13 };
const FIRE_FIRST: usize = 6;

fn line_pressed(layout: *const players.Layout, port: usize, index: usize) bool {
    const held = buttons_held[port];
    const pressed = button(held, line_sources[index]);
    if (index < FIRE_FIRST or index >= FIRE_FIRST + 3 or layout[port][FIRE_FIRST + 3].mask != 0) {
        return pressed;
    }
    return pressed or button(held, line_sources[index + 3]);
}

fn apply_players(set: *const players.Set) void {
    const used = [_]usize{ 0x00, 0x01, 0x10, 0x11, 0x20 };
    for (used) |address| {
        machine.inputs[address] = 0;
    }
    for (0..players.PLAYERS) |port| {
        for (0..players.BUTTONS) |index| {
            const line = set.layout[port][index];
            if (line.mask != 0 and line_pressed(set.layout, port, index)) {
                machine.inputs[line.port] = machine.inputs[line.port] | line.mask;
            }
        }
    }
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port >= players.PLAYERS) {
        return;
    }
    buttons_held[port] = buttons;
    if (players.find(game_buffer[0..game_length])) |set| {
        apply_players(set);
        return;
    }
    if (port > 1) {
        return;
    }
    var directions: u8 = 0;
    directions = set_bit(directions, 0x01, button(buttons, 4));
    directions = set_bit(directions, 0x02, button(buttons, 5));
    directions = set_bit(directions, 0x04, button(buttons, 7));
    directions = set_bit(directions, 0x08, button(buttons, 6));
    directions = set_bit(directions, 0x10, button(buttons, 11));
    directions = set_bit(directions, 0x20, button(buttons, 10));
    directions = set_bit(directions, 0x40, button(buttons, 8));
    var kicks: u8 = 0;
    kicks = set_bit(kicks, 0x01, button(buttons, 1));
    kicks = set_bit(kicks, 0x02, button(buttons, 0));
    kicks = set_bit(kicks, 0x04, button(buttons, 13));
    var system = machine.inputs[0x20];
    if (port == 0) {
        machine.inputs[0x01] = directions;
        kicks = kicks & 0x07;
        machine.inputs[0x11] = (machine.inputs[0x11] & 0xF0) | kicks;
        system = set_bit(system, 0x10, button(buttons, 2));
        system = set_bit(system, 0x01, button(buttons, 3));
    } else {
        machine.inputs[0x00] = directions;
        machine.inputs[0x11] = (machine.inputs[0x11] & 0x0F) | ((kicks & 0x03) << 4);
        system = set_bit(system, 0x40, (kicks & 0x04) != 0);
        system = set_bit(system, 0x20, button(buttons, 2));
        system = set_bit(system, 0x02, button(buttons, 3));
    }
    machine.inputs[0x20] = system;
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
    const samples = qsound.take_samples();
    target.* = .{
        .samples = samples.ptr,
        .frames = samples.len / 2,
    };
}

export fn core_get_save(target: *Save) void {
    target.* = .{
        .data = &eeprom.data,
        .size = eeprom.SIZE,
        .changed = eeprom.take_dirty(),
    };
}

export fn core_unload() void {
    loaded = false;
}
