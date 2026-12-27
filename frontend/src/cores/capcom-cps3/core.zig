const Snapshot = @import("state");
const std = @import("std");
const rom = @import("rom.zig");
const machine = @import("machine.zig");
const video = @import("video.zig");
const sound = @import("sound.zig");
const state = @import("state.zig");

pub const VIDEO_MODE_CPU: u32 = 0;

const FRAMES_PER_SECOND: f64 = @as(f64, @floatFromInt(machine.CPU_CLOCK)) / @as(f64, @floatFromInt(machine.FRAME_CYCLES));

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

const SAVE_SIZE: usize = 0x200;

var loaded = false;
var game_buffer: [64]u8 = undefined;
var game_length: usize = 0;
var save_shadow: [SAVE_SIZE]u8 = @splat(0);

comptime {
    Snapshot.declare(walk);
}

fn walk(stream: *Snapshot.Stream) void {
    machine.serialize(stream);
    // the fetch page is a pointer and the loop skip starts over
    stream.fields_except(&machine.cpu, &.{ "code_words", "code_page" });
    if (stream.mode == .load) {
        machine.cpu.code_page = 0xFFFFFFFF;
        machine.cpu.busy = true;
    }
    // the region patch of the BIOS
    stream.slice(std.mem.asBytes(&rom.bios));
    sound.serialize(stream);
    state.serialize(stream);
    video.serialize(stream);
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Capcom CPS-3",
        .extension = "cps3",
        .video_mode = VIDEO_MODE_CPU,
        .width = 384,
        .height = @intCast(video.HEIGHT),
        .aspect = 4.0 / 3.0,
        .frames_per_second = FRAMES_PER_SECOND,
        .sample_rate = sound.RATE,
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

fn save_bytes() []u8 {
    return std.mem.sliceAsBytes(state.eeprom[0..]);
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!rom.load(content[0..content_size], game_buffer[0..game_length])) {
        return false;
    }
    @memset(&state.eeprom, 0);
    if (save) |bytes| {
        var count = save_size;
        if (count > SAVE_SIZE) {
            count = SAVE_SIZE;
        }
        @memcpy(save_bytes()[0..count], bytes[0..count]);
    }
    machine.dip = rom.default_dip;
    machine.reset();
    @memcpy(&save_shadow, save_bytes()[0..SAVE_SIZE]);
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

fn button(buttons: u32, bit: u5) bool {
    return ((buttons >> bit) & 1) != 0;
}

fn set_bit(value: u32, mask: u32, pressed: bool) u32 {
    if (pressed) {
        return value | mask;
    }
    return value & ~mask;
}

export fn core_get_keybinds() [*:0]const u8 {
    return "LIGHT-PUNCH Y\nMEDIUM-PUNCH X\nHEAVY-PUNCH R\nLIGHT-KICK B\nMEDIUM-KICK A\nHEAVY-KICK R2\nCOIN SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port > 1) {
        return;
    }
    var directions = machine.inputs[0];
    var kicks = machine.inputs[3];
    var system = machine.inputs[1];
    const shift: u5 = if (port == 0) 0 else 8;
    directions = set_bit(directions, @as(u32, 1) << (shift + 0), button(buttons, 6));
    directions = set_bit(directions, @as(u32, 1) << (shift + 1), button(buttons, 7));
    directions = set_bit(directions, @as(u32, 1) << (shift + 2), button(buttons, 5));
    directions = set_bit(directions, @as(u32, 1) << (shift + 3), button(buttons, 4));
    directions = set_bit(directions, @as(u32, 1) << (shift + 4), button(buttons, 11));
    directions = set_bit(directions, @as(u32, 1) << (shift + 5), button(buttons, 10));
    directions = set_bit(directions, @as(u32, 1) << (shift + 6), button(buttons, 8));
    if (port == 0) {
        kicks = set_bit(kicks, 1 << 3, button(buttons, 1));
        kicks = set_bit(kicks, 1 << 2, button(buttons, 0));
        kicks = set_bit(kicks, 1 << 1, button(buttons, 13));
        system = set_bit(system, 1 << 8, button(buttons, 2));
        system = set_bit(system, 1 << 12, button(buttons, 3));
    } else {
        kicks = set_bit(kicks, 1 << 4, button(buttons, 1));
        kicks = set_bit(kicks, 1 << 5, button(buttons, 0));
        system = set_bit(system, 1 << 10, button(buttons, 13));
        system = set_bit(system, 1 << 9, button(buttons, 2));
        system = set_bit(system, 1 << 13, button(buttons, 3));
    }
    machine.inputs[0] = directions;
    machine.inputs[3] = kicks;
    machine.inputs[1] = system;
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
        .width = @intCast(video.width),
        .height = @intCast(video.HEIGHT),
        .pitch = @intCast(video.width),
    };
}

export fn core_get_audio(target: *Audio) void {
    target.* = .{
        .samples = &machine.audio,
        .frames = machine.audio_frames,
    };
}

export fn core_get_save(target: *Save) void {
    const bytes = save_bytes();
    const changed = !std.mem.eql(u8, bytes[0..SAVE_SIZE], &save_shadow);
    if (changed) {
        @memcpy(&save_shadow, bytes[0..SAVE_SIZE]);
    }
    target.* = .{
        .data = bytes.ptr,
        .size = SAVE_SIZE,
        .changed = changed,
    };
}

export fn core_unload() void {
    loaded = false;
}
