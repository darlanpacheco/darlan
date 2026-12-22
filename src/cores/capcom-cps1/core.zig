const rom = @import("rom.zig");
const boards = @import("boards.zig");
const machine = @import("machine.zig");
const video = @import("video.zig");
const sound = @import("sound.zig");
const qsound = @import("qsound.zig");
const eeprom = @import("eeprom.zig");

pub const VIDEO_MODE_CPU: u32 = 0;
pub const VIDEO_MODE_VULKAN: u32 = 1;

const FRAMES_PER_SECOND: f64 = 59.63;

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

var loaded = false;
var game_buffer: [64]u8 = undefined;
var game_length: usize = 0;
var buttons_held: [2]u32 = .{ 0, 0 };
var rotated: [@as(usize, @intCast(video.WIDTH * video.HEIGHT))]u32 = @splat(0);

fn vertical() bool {
    return loaded and rom.set.vertical;
}

fn has_qsound() bool {
    return loaded and rom.qsound_length != 0;
}

export fn core_get_info(info: *Info) void {
    var width: u32 = @intCast(video.WIDTH);
    var height: u32 = @intCast(video.HEIGHT);
    var aspect: f32 = 4.0 / 3.0;
    if (vertical()) {
        width = @intCast(video.HEIGHT);
        height = @intCast(video.WIDTH);
        aspect = 3.0 / 4.0;
    }
    var rate: u32 = sound.SAMPLE_RATE;
    if (has_qsound()) {
        rate = qsound.SAMPLE_RATE;
    }
    info.* = .{
        .name = "Capcom CPS1",
        .extension = "cps1",
        .video_mode = VIDEO_MODE_CPU,
        .width = width,
        .height = height,
        .aspect = aspect,
        .frames_per_second = FRAMES_PER_SECOND,
        .sample_rate = rate,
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
    buttons_held = .{ 0, 0 };
    apply_inputs();
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

fn button(buttons: u32, bit: u5) bool {
    return ((buttons >> bit) & 1) != 0;
}

export fn core_get_keybinds() [*:0]const u8 {
    return "LIGHT-PUNCH Y\nMEDIUM-PUNCH X\nHEAVY-PUNCH R\nLIGHT-KICK B\nMEDIUM-KICK A\nHEAVY-KICK R2\nTURN-LEFT L\nTURN-RIGHT L2\nCOIN SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

fn apply_inputs() void {
    @memset(&machine.inputs, 0);
    machine.inputs[0x1A] = rom.set.dips[0];
    machine.inputs[0x1C] = rom.set.dips[1];
    machine.inputs[0x1E] = rom.set.dips[2];
    const layout = &boards.layouts[rom.set.layout];
    for (0..2) |port| {
        const held = buttons_held[port];
        var directions: u8 = 0;
        const sources = [4]u5{ 4, 5, 7, 6 };
        for (0..4) |index| {
            if (button(held, sources[index])) {
                directions = directions | (@as(u8, 1) << @as(u3, @intCast(index)));
            }
        }
        machine.inputs[1 - port] = directions;
        if (button(held, 2)) {
            machine.inputs[0x18] = machine.inputs[0x18] | (@as(u8, 1) << @as(u3, @intCast(port)));
        }
        if (button(held, 3)) {
            machine.inputs[0x18] = machine.inputs[0x18] | (@as(u8, 1) << @as(u3, @intCast(port + 4)));
        }
        var fires = [6]bool{ button(held, 11), button(held, 10), button(held, 8), button(held, 1), button(held, 0), button(held, 13) };
        if (layout[port][3].mask == 0) {
            for (0..3) |index| {
                fires[index] = fires[index] or fires[index + 3];
            }
        }
        for (0..6) |index| {
            const line = layout[port][index];
            if (fires[index] and line.mask != 0) {
                machine.inputs[line.port] = machine.inputs[line.port] | line.mask;
            }
        }
    }
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port > 1 or !loaded) {
        return;
    }
    buttons_held[port] = buttons;
    apply_inputs();
}

fn turn_dials() void {
    for (0..2) |port| {
        if (button(buttons_held[port], 9)) {
            machine.dials[port] = machine.dials[port] -% 0x40;
        }
        if (button(buttons_held[port], 12)) {
            machine.dials[port] = machine.dials[port] +% 0x40;
        }
    }
}

fn rotate() void {
    const width: usize = @intCast(video.WIDTH);
    const height: usize = @intCast(video.HEIGHT);
    for (0..width) |y| {
        for (0..height) |x| {
            rotated[y * height + x] = video.pixels[x * width + (width - 1 - y)];
        }
    }
}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }
    if (rom.set.gfx >= 1 and rom.set.gfx <= 4) {
        turn_dials();
    }
    machine.run_frame();
    if (rom.set.vertical) {
        rotate();
    }
}

export fn core_get_video(target: *Video) void {
    var pixels: [*]const u32 = &video.pixels;
    var width: u32 = @intCast(video.WIDTH);
    var height: u32 = @intCast(video.HEIGHT);
    if (vertical()) {
        pixels = &rotated;
        width = @intCast(video.HEIGHT);
        height = @intCast(video.WIDTH);
    }
    target.* = .{
        .pixels = pixels,
        .width = width,
        .height = height,
        .pitch = width,
    };
}

export fn core_get_audio(target: *Audio) void {
    var samples = sound.take_samples();
    if (has_qsound()) {
        samples = qsound.take_samples();
    }
    target.* = .{
        .samples = samples.ptr,
        .frames = samples.len / 2,
    };
}

export fn core_get_save(target: *Save) void {
    var size: usize = 0;
    if (has_qsound() or (loaded and rom.set.gfx == 5)) {
        size = eeprom.SIZE;
    }
    target.* = .{
        .data = &eeprom.data,
        .size = size,
        .changed = eeprom.take_dirty(),
    };
}

export fn core_unload() void {
    loaded = false;
}
