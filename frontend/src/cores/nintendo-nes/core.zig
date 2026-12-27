const std = @import("std");
const State = @import("state");
const boards = @import("boards.zig");
const counters = @import("counters.zig");
const cpu = @import("cpu/x86_64/m6502.zig");
const discrete = @import("discrete.zig");
const eeprom = @import("eeprom.zig");
const expansion = @import("expansion.zig");
const konami = @import("konami.zig");
const mmc1 = @import("mmc1.zig");
const mmc3 = @import("mmc3.zig");
const mmc5 = @import("mmc5.zig");
const apu = @import("apu.zig");
const cart = @import("cart.zig");
const machine = @import("machine.zig");
const ppu = @import("ppu.zig");
const rom = @import("rom.zig");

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
var save_shadow: [cart.WRAM_SIZE]u8 = @splat(0);

comptime {
    State.declare(walk);
}

fn walk(stream: *State.Stream) void {
    cart.serialize(stream, .{ &mmc5.exram, mmc5.fill_memory(), discrete.open_memory() });
    for (&[_]*const fn (*State.Stream) void{
        machine.serialize, cpu.serialize, ppu.serialize, apu.serialize, expansion.serialize, boards.serialize,   mmc1.serialize,
        mmc3.serialize,    mmc5.serialize, konami.serialize, counters.serialize, discrete.serialize, eeprom.serialize,
    }) |module| {
        module(stream);
    }
    var namco: [*]u8 = expansion.namco_ram;
    stream.pointer(&namco, &.{&cart.wram});
    expansion.namco_ram = namco[0..128];
}

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = "Nintendo NES",
        .extension = "nes",
        .video_mode = VIDEO_MODE_CPU,
        .width = ppu.WIDTH,
        .height = ppu.HEIGHT,
        .aspect = 4.0 / 3.0,
        .frames_per_second = machine.frames_per_second(),
        .sample_rate = apu.SAMPLE_RATE,
    };
}

export fn core_set_game(name: [*]const u8, size: usize) void {
    rom.set_name(name[0..size]);
}

export fn core_load(content: [*]const u8, content_size: usize, save: ?[*]const u8, save_size: usize) bool {
    if (!rom.load(content[0..content_size])) {
        return false;
    }
    machine.power();
    const size = rom.save_size();
    if (save) |data| {
        const count = @min(save_size, size);
        @memcpy(cart.wram[0..count], data[0..count]);
    }
    @memcpy(&save_shadow, &cart.wram);
    loaded = true;
    return true;
}

export fn core_set_options(_: *const Options) void {}

export fn core_set_clock(_: i64) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return "A A\nB B\nSELECT SELECT\nSTART START\nUP UP\nDOWN DOWN\nLEFT LEFT\nRIGHT RIGHT\n";
}

fn button(buttons: u32, bit: u5) u8 {
    return @intCast((buttons >> bit) & 1);
}

export fn core_set_players(count: u32) void {
    machine.four_score = count > 2;
}

export fn core_set_input(port: u32, buttons: u32) void {
    if (port > 3) {
        return;
    }
    const order = [8]u5{ 0, 1, 2, 3, 6, 7, 5, 4 };
    var pad: u8 = 0;
    for (order, 0..) |source, target| {
        pad = pad | (button(buttons, source) << @intCast(target));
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
    target.* = .{
        .pixels = &ppu.video,
        .width = ppu.WIDTH,
        .height = ppu.HEIGHT,
        .pitch = ppu.WIDTH,
    };
}

export fn core_get_audio(target: *Audio) void {
    apu.flush();
    const frames = apu.output_frames;
    apu.output_frames = 0;
    target.* = .{
        .samples = &apu.output,
        .frames = frames,
    };
}

export fn core_get_save(target: *Save) void {
    const size = rom.save_size();
    const changed = size != 0 and !std.mem.eql(u8, cart.wram[0..size], save_shadow[0..size]);
    if (changed) {
        @memcpy(save_shadow[0..size], cart.wram[0..size]);
    }
    target.* = .{
        .data = &cart.wram,
        .size = size,
        .changed = changed,
    };
}

export fn core_unload() void {
    loaded = false;
}
