pub const Chip = enum { none, vrc6, mmc5, namco, sunsoft };

pub var chip: Chip = .none;

pub var vrc6_registers: [3][3]u8 = @splat(@splat(0));
var vrc6_count: [3]i32 = @splat(0);
var vrc6_duty: [2]u32 = @splat(0);
var saw_accumulator: u32 = 0;
var saw_step: u32 = 0;

var mmc5_period: [2]u32 = @splat(0);
var mmc5_envelope: [2]u8 = @splat(0);
var mmc5_enable: u8 = 0;
var mmc5_raw: u8 = 0;
var mmc5_raw_control: u8 = 0;
var mmc5_duty: [2]u32 = @splat(0);
var mmc5_count: [2]i32 = @splat(0);

pub var namco_ram: *[128]u8 = undefined;
var namco_frequency: [8]u32 = @splat(0);
var namco_volume: [8]u32 = @splat(0);
var namco_length: [8]u32 = @splat(0);
var namco_position: [8]u32 = @splat(0);
var namco_count: [8]i32 = @splat(0);

var sunsoft_registers: [16]u8 = @splat(0xff);
var sunsoft_select: u8 = 0;
var sunsoft_count: [3]u32 = @splat(0);
var sunsoft_duty: [3]u32 = @splat(0);
const sunsoft_levels = [16]i32{ 0, 54, 77, 109, 154, 218, 309, 437, 618, 875, 1237, 1750, 2474, 3500, 4949, 7000 };

const duties = [4]u32{ 1, 2, 4, 6 };

pub fn power(which: Chip) void {
    chip = which;
    vrc6_registers = @splat(@splat(0));
    vrc6_count = @splat(0);
    vrc6_duty = @splat(0);
    saw_accumulator = 0;
    saw_step = 0;
    mmc5_period = @splat(0);
    mmc5_envelope = @splat(0);
    mmc5_enable = 0;
    mmc5_raw = 0;
    mmc5_raw_control = 0;
    mmc5_duty = @splat(0);
    mmc5_count = @splat(0);
    namco_frequency = @splat(0);
    namco_volume = @splat(0);
    namco_length = @splat(0);
    namco_position = @splat(0);
    namco_count = @splat(0);
    sunsoft_registers = @splat(0xff);
    sunsoft_select = 0;
    sunsoft_count = @splat(0);
    sunsoft_duty = @splat(0);
}

pub fn mmc5_write(register: u32, value: u8) void {
    switch (register & 0x1f) {
        0x00 => mmc5_envelope[0] = value,
        0x04 => mmc5_envelope[1] = value,
        0x02 => mmc5_period[0] = (mmc5_period[0] & 0x700) | value,
        0x06 => mmc5_period[1] = (mmc5_period[1] & 0x700) | value,
        0x03 => mmc5_period[0] = (mmc5_period[0] & 0xff) | (@as(u32, value & 7) << 8),
        0x07 => mmc5_period[1] = (mmc5_period[1] & 0xff) | (@as(u32, value & 7) << 8),
        0x10 => mmc5_raw_control = value,
        0x11 => mmc5_raw = value,
        0x15 => mmc5_enable = value,
        else => {},
    }
    if (register & 0x1f == 0x03) {
        mmc5_enable = mmc5_enable | 1;
    }
    if (register & 0x1f == 0x07) {
        mmc5_enable = mmc5_enable | 2;
    }
}

pub fn namco_write(register: u32, value: u8) void {
    const channel = (register >> 3) & 7;
    switch (register & 7) {
        0 => namco_frequency[channel] = (namco_frequency[channel] & ~@as(u32, 0xff)) | value,
        2 => namco_frequency[channel] = (namco_frequency[channel] & ~@as(u32, 0xff00)) | (@as(u32, value) << 8),
        4 => {
            namco_frequency[channel] = (namco_frequency[channel] & ~@as(u32, 0x30000)) | (@as(u32, value & 3) << 16);
            namco_length[channel] = 0x100 - @as(u32, value & 0xfc);
        },
        7 => namco_volume[channel] = @as(u32, value & 0xf) * 576716,
        else => {},
    }
}

pub fn sunsoft_address(value: u8) void {
    sunsoft_select = value & 0xf;
}

pub fn sunsoft_data(value: u8) void {
    sunsoft_registers[sunsoft_select] = value;
}

fn vrc6_square(channel: usize) i32 {
    const registers = vrc6_registers[channel];
    if (registers[2] & 0x80 == 0) {
        return 0;
    }
    const level = (@as(i32, registers[0] & 15) << 8) >> 1;
    if (registers[0] & 0x80 != 0) {
        return level;
    }
    const output = if (vrc6_duty[channel] > (registers[0] >> 4) & 7) level else 0;
    vrc6_count[channel] = vrc6_count[channel] - 1;
    if (vrc6_count[channel] <= 0) {
        vrc6_count[channel] = @intCast((@as(u32, registers[1]) | (@as(u32, registers[2] & 15) << 8)) + 1);
        vrc6_duty[channel] = (vrc6_duty[channel] + 1) & 15;
    }
    return output;
}

fn vrc6_saw() i32 {
    const registers = vrc6_registers[2];
    if (registers[2] & 0x80 == 0) {
        return 0;
    }
    const output: i32 = @intCast((((saw_accumulator >> 3) & 0x1f) << 8) >> 1);
    vrc6_count[2] = vrc6_count[2] - 1;
    if (vrc6_count[2] <= 0) {
        vrc6_count[2] = @intCast((@as(u32, registers[1]) + (@as(u32, registers[2] & 15) << 8) + 1) << 1);
        saw_accumulator = saw_accumulator +% (registers[0] & 0x3f);
        saw_step = saw_step + 1;
        if (saw_step == 7) {
            saw_step = 0;
            saw_accumulator = 0;
        }
    }
    return output;
}

fn mmc5_clock() i32 {
    var output: i32 = 0;
    for (0..2) |channel| {
        const period = mmc5_period[channel] + 1;
        if (period < 8 or mmc5_enable & (channel + 1) == 0) {
            continue;
        }
        if (mmc5_duty[channel] < duties[mmc5_envelope[channel] >> 6]) {
            output = output - (@as(i32, mmc5_envelope[channel] & 15) << 8);
        }
        mmc5_count[channel] = mmc5_count[channel] - 1;
        if (mmc5_count[channel] <= 0) {
            mmc5_count[channel] = @intCast(period * 2);
            mmc5_duty[channel] = (mmc5_duty[channel] + 1) & 7;
        }
    }
    if (mmc5_raw_control & 0x40 == 0) {
        output = output - (@as(i32, mmc5_raw) << 5);
    }
    return output;
}

fn namco_sample(channel: usize) i32 {
    const offset = (@as(u32, namco_ram[0x46 + channel * 8]) + (namco_position[channel] >> 17)) & 0xff;
    var value: u32 = namco_ram[offset >> 1];
    if (offset & 1 != 0) {
        value = value >> 4;
    }
    return @intCast(((value & 15) *% namco_volume[channel]) >> 16);
}

fn namco_clock() i32 {
    const active: u32 = (namco_ram[0x7f] >> 4) & 7;
    const reload: i32 = @intCast((active + 1) * 15);
    var output: i32 = 0;
    for (7 - active..8) |channel| {
        if (namco_ram[0x44 + channel * 8] & 0xe0 == 0 or namco_ram[0x47 + channel * 8] & 0xf == 0) {
            continue;
        }
        for (0..2) |half| {
            _ = half;
            output = output - (@divTrunc(namco_sample(channel), 2));
            if (namco_count[channel] == 0) {
                const length = namco_length[channel] << 17;
                namco_position[channel] = namco_position[channel] +% namco_frequency[channel];
                if (length != 0 and namco_position[channel] >= length) {
                    namco_position[channel] = namco_position[channel] % length;
                }
                namco_count[channel] = reload;
            }
            namco_count[channel] = namco_count[channel] - 1;
        }
    }
    return output;
}

fn sunsoft_clock() i32 {
    var output: i32 = 0;
    for (0..3) |channel| {
        if (sunsoft_registers[7] & (@as(u8, 1) << @intCast(channel)) != 0) {
            continue;
        }
        const period = @as(u32, sunsoft_registers[channel * 2]) | (@as(u32, sunsoft_registers[channel * 2 + 1] & 15) << 8);
        if (sunsoft_duty[channel] & 0x10 != 0) {
            output = output + (sunsoft_levels[sunsoft_registers[8 + channel] & 15]);
        }
        sunsoft_count[channel] = sunsoft_count[channel] + 1;
        if (sunsoft_count[channel] >= period) {
            sunsoft_duty[channel] = (sunsoft_duty[channel] + 1) & 0x1f;
            sunsoft_count[channel] = 0;
        }
    }
    return output;
}

pub fn clock() i32 {
    return switch (chip) {
        .none => 0,
        .vrc6 => vrc6_square(0) + vrc6_square(1) + vrc6_saw(),
        .mmc5 => mmc5_clock(),
        .namco => namco_clock(),
        .sunsoft => sunsoft_clock(),
    };
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &chip,
        &vrc6_registers,
        &vrc6_count,
        &vrc6_duty,
        &saw_accumulator,
        &saw_step,
        &mmc5_period,
        &mmc5_envelope,
        &mmc5_enable,
        &mmc5_raw,
        &mmc5_raw_control,
        &mmc5_duty,
        &mmc5_count,
        &namco_frequency,
        &namco_volume,
        &namco_length,
        &namco_position,
        &namco_count,
        &sunsoft_registers,
        &sunsoft_select,
        &sunsoft_count,
        &sunsoft_duty,
    });
}
