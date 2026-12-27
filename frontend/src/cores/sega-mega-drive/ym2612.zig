const std = @import("std");
const envelope = @import("envelope.zig");

const Envelope = envelope.Envelope;

const SINE_LENGTH: usize = 1024;
const TOTAL_LENGTH: u32 = 4096 * 3;
const LFO_LENGTH: usize = 1024;

const detune_base = [4][32]u8{
    .{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    .{ 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 8, 8 },
    .{ 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 16, 16, 16 },
    .{ 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 20, 22, 22, 22, 22 },
};

const key_table = [16]u32{ 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 3, 3, 3, 3, 3, 3 };
const ams_table = [4]u5{ 31, 3, 1, 0 };
const lfo_frequencies = [8]f64{ 3.98, 5.56, 6.02, 6.37, 6.88, 9.63, 48.1, 72.2 };

const phase_modulation = [8][8]u32{
    .{ 0, 0, 0, 0, 0, 0, 0, 0 },
    .{ 0, 0, 0, 0, 1, 1, 1, 1 },
    .{ 0, 0, 0, 1, 1, 1, 2, 2 },
    .{ 0, 0, 1, 1, 2, 2, 3, 3 },
    .{ 0, 0, 1, 2, 2, 2, 3, 4 },
    .{ 0, 0, 2, 3, 4, 4, 5, 6 },
    .{ 0, 0, 4, 6, 8, 8, 10, 12 },
    .{ 0, 0, 8, 12, 16, 16, 20, 24 },
};

const Slot = struct {
    detune: u32 = 0,
    multiple: i32 = 1,
    key_scale_shift: u5 = 3,
    counter: u32 = 0,
    am_shift: u5 = 31,
    am_enabled: bool = false,
    envelope: Envelope = .{},
};

const Channel = struct {
    feedback_out: [2]i32 = .{ 0, 0 },
    left: i32 = -1,
    right: i32 = -1,
    algorithm: u32 = 0,
    feedback: u5 = 31,
    fms: u32 = 0,
    ams: u5 = 0,
    fnum: [4]u32 = @splat(0),
    octave: [4]u32 = @splat(0),
    key_code: [4]u32 = @splat(0),
    slots: [4]Slot = @splat(.{}),
};

var channels: [6]Channel = @splat(.{});
var registers: [2][0x100]u8 = @splat(@splat(0));
pub var status: u32 = 0;
var timer_a: i32 = 0;
var timer_a_load: i32 = 0;
var timer_a_count: i32 = 0;
var timer_b: i32 = 0;
var timer_b_load: i32 = 0;
var timer_b_count: i32 = 0;
var mode: u32 = 0;
var dac_enabled = false;
var dac_data: i32 = 0;
var envelope_counter: u32 = 0;
var envelope_divider: u32 = 0;
var lfo_count: u32 = 0;
var lfo_step: u32 = 0;

var sine_table: [SINE_LENGTH]u32 = undefined;
var level_table: [TOTAL_LENGTH * 2]i32 = undefined;
var lfo_am_table: [LFO_LENGTH]u32 = undefined;
var detune_table: [8][32]i32 = undefined;
var lfo_step_table: [8]u32 = undefined;
var tables_ready = false;

fn build_tables() void {
    const maximum: f64 = @floatFromInt((1 << 22) - 1);
    for (0..TOTAL_LENGTH) |index| {
        const position: f64 = @floatFromInt(index);
        var value = maximum / std.math.pow(f64, 2.0, 16.0 * position / 4096.0);
        if (index >= 4096) {
            value = 0;
        }
        level_table[index] = @intFromFloat(value);
        level_table[TOTAL_LENGTH + index] = -level_table[index];
    }
    for (0..256) |x| {
        const position: f64 = @floatFromInt(x);
        const value = @floor(0.5 + -std.math.log2(@sin((position + 0.5) * std.math.pi / 256.0 / 2.0)) * 256.0);
        const y: u32 = @intFromFloat(value);
        sine_table[x] = y;
        sine_table[SINE_LENGTH / 2 - x - 1] = y;
        sine_table[SINE_LENGTH / 2 + x] = TOTAL_LENGTH + y;
        sine_table[SINE_LENGTH - x - 1] = TOTAL_LENGTH + y;
    }
    const environment_step: f64 = 96.0 / 4096.0;
    for (0..LFO_LENGTH) |index| {
        const position: f64 = @floatFromInt(index);
        var x = @sin(std.math.pi + std.math.pi / 2.0 + 2.0 * std.math.pi * position / 1024.0);
        x = (x + 1.0) / 2.0 * (11.8 / environment_step);
        lfo_am_table[index] = @intFromFloat(x);
    }
    for (0..4) |group| {
        for (0..32) |code| {
            detune_table[group][code] = detune_base[group][code];
            detune_table[group + 4][code] = -detune_table[group][code];
        }
    }
    for (0..8) |index| {
        lfo_step_table[index] = @intFromFloat(lfo_frequencies[index] * 268435456.0 / 53267.0);
    }
    tables_ready = true;
}

pub fn reset() void {
    if (!tables_ready) {
        build_tables();
    }
    lfo_count = 0;
    lfo_step = 0;
    timer_a = 0;
    timer_a_load = 0;
    timer_a_count = 0;
    timer_b = 0;
    timer_b_load = 0;
    timer_b_count = 0;
    dac_enabled = false;
    dac_data = 0;
    status = 0;
    mode = 0;
    envelope_divider = 0;
    envelope_counter = 0;
    channels = @splat(.{});
    registers = @splat(@splat(0xFF));
    for (0..3) |index| {
        const register: u32 = 0xB6 - @as(u32, @intCast(index));
        write(0, register, 0xC0);
        write(1, register, 0xC0);
    }
    for (0..0xB2 - 0x22 + 1) |index| {
        const register: u32 = 0xB2 - @as(u32, @intCast(index));
        write(0, register, 0);
        write(1, register, 0);
    }
    write(0, 0x2A, 0x80);
}

pub fn write(part: u32, register: u32, value: u32) void {
    if (register < 0x30) {
        if (part == 0) {
            registers[0][register] = @truncate(value);
            set_global(register, value);
        }
        return;
    }
    registers[part][register] = @truncate(value);
    if (register < 0xA0) {
        set_slot(part, register, value);
    } else {
        set_channel(part, register, value);
    }
}

fn set_slot(part: u32, register: u32, value: u32) void {
    const number = register & 3;
    if (number == 3) {
        return;
    }
    const channel = &channels[number + part * 3];
    const slot = &channel.slots[(register >> 2) & 3];
    switch (register & 0xF0) {
        0x30 => {
            const multiple: i32 = @intCast(value & 0x0F);
            slot.multiple = if (multiple != 0) multiple << 1 else 1;
            slot.detune = (value >> 4) & 7;
        },
        0x40 => slot.envelope.total_level = value & 0x7F,
        0x50 => {
            slot.envelope.rates[0] = value & 0x1F;
            slot.key_scale_shift = @intCast(3 - (value >> 6));
        },
        0x60 => {
            slot.envelope.rates[1] = value & 0x1F;
            slot.am_enabled = (value & 0x80) != 0;
            slot.am_shift = if (slot.am_enabled) channel.ams else 31;
        },
        0x70 => slot.envelope.rates[2] = value & 0x1F,
        0x80 => {
            slot.envelope.sustain_level = (value >> 4) & 0x0F;
            slot.envelope.rates[3] = ((value & 0x0F) << 1) | 1;
        },
        0x90 => slot.envelope.ssg = value & 0x0F,
        else => {},
    }
}

fn set_frequency(channel: *Channel, index: usize, part: u32, register: u32, value: u32) void {
    const high: u32 = registers[part][(register & 0xFF) | 0x04];
    channel.fnum[index] = ((high & 0x07) << 8) | value;
    channel.octave[index] = (high & 0x38) >> 3;
    channel.key_code[index] = (channel.octave[index] << 2) | key_table[(channel.fnum[index] >> 7) & 15];
}

fn set_channel(part: u32, register: u32, value: u32) void {
    const number = register & 3;
    if (number == 3) {
        return;
    }
    const channel = &channels[number + part * 3];
    switch (register & 0xFC) {
        0xA0 => set_frequency(channel, 0, part, register, value),
        0xA8 => {
            if (part == 0) {
                set_frequency(&channels[2], number + 1, part, register, value);
            }
        },
        0xB0 => {
            if (channel.algorithm != (value & 7)) {
                channel.algorithm = value & 7;
                for (&channel.slots) |*slot| {
                    slot.envelope.full_key_on = true;
                }
            }
            channel.feedback = @intCast(9 - ((value >> 3) & 7));
        },
        0xB4 => {
            channel.left = if ((value & 0x80) != 0) -1 else 0;
            channel.right = if ((value & 0x40) != 0) -1 else 0;
            channel.ams = ams_table[(value >> 4) & 3];
            channel.fms = value & 7;
            for (&channel.slots) |*slot| {
                slot.am_shift = if (slot.am_enabled) channel.ams else 31;
            }
        },
        else => {},
    }
}

fn set_global(register: u32, value: u32) void {
    switch (register) {
        0x22 => {
            if ((value & 8) != 0) {
                if (lfo_step == 0) {
                    lfo_count = 0;
                }
                lfo_step = lfo_step_table[value & 7];
            } else {
                lfo_step = 0;
            }
        },
        0x24, 0x25 => {
            if (register == 0x24) {
                timer_a = (timer_a & 0x003) | @as(i32, @intCast(value << 2));
            } else {
                timer_a = (timer_a & 0x3FC) | @as(i32, @intCast(value & 3));
            }
            if (timer_a_load != 1024 - timer_a) {
                timer_a_load = 1024 - timer_a;
                timer_a_count = timer_a_load;
            }
        },
        0x26 => {
            timer_b = @intCast(value);
            if (timer_b_load != (256 - timer_b) << 4) {
                timer_b_load = (256 - timer_b) << 4;
                timer_b_count = timer_b_load;
            }
        },
        0x27 => {
            status = status & (~value >> 4) & (value >> 2);
            mode = value;
        },
        0x28 => {
            var number = value & 3;
            if (number == 3) {
                return;
            }
            if ((value & 4) != 0) {
                number = number + 3;
            }
            const channel = &channels[number];
            const order = [4]usize{ 0, 2, 1, 3 };
            for (order, 0..) |slot, bit| {
                channel.slots[slot].envelope.key = (value & (@as(u32, 0x10) << @as(u5, @intCast(bit)))) != 0;
            }
        },
        0x2A => dac_data = (@as(i32, @intCast(value)) - 0x80) << 5,
        0x2B => dac_enabled = (value & 0x80) != 0,
        else => {},
    }
}

fn set_csm(on: bool) void {
    for (&channels[2].slots) |*slot| {
        slot.envelope.csm_key = on;
    }
}

fn run_timers() void {
    set_csm(false);
    if ((mode & 1) != 0) {
        timer_a_count = timer_a_count - 1;
        if (timer_a_count <= 0) {
            status = status | ((mode & 0x04) >> 2);
            timer_a_count = timer_a_count + timer_a_load;
            if ((mode & 0xC0) == 0x80) {
                set_csm(true);
            }
        }
    }
    if ((mode & 2) != 0) {
        timer_b_count = timer_b_count - 1;
        if (timer_b_count <= 0) {
            status = status | ((mode & 0x08) >> 2);
            timer_b_count = timer_b_count + timer_b_load;
        }
    }
}

fn lookup(phase: i32, level: u32) i32 {
    const index: u32 = (@as(u32, @bitCast(phase)) >> 10) & 1023;
    return level_table[sine_table[index] + level];
}

fn channel_output(channel: *Channel) i32 {
    const am: u32 = lfo_am_table[(lfo_count >> 18) & 1023];
    var level: [4]u32 = undefined;
    for (&channel.slots, 0..) |*slot, index| {
        const value = (slot.envelope.output() << 2) + (am >> slot.am_shift);
        level[index] = @min(value, 0xFFF);
    }
    const in0: i32 = @bitCast(channel.slots[0].counter);
    const in1: i32 = @bitCast(channel.slots[2].counter);
    const in2: i32 = @bitCast(channel.slots[1].counter);
    const in3: i32 = @bitCast(channel.slots[3].counter);
    const en0 = level[0];
    const en1 = level[2];
    const en2 = level[1];
    const en3 = level[3];
    const previous = channel.feedback_out[0];
    const one = previous;
    const feedback = in0 +% ((previous +% channel.feedback_out[1]) >> channel.feedback);
    channel.feedback_out[1] = previous;
    channel.feedback_out[0] = lookup(feedback, en0);
    var out: i32 = 0;
    switch (channel.algorithm) {
        0 => {
            var value = in2 +% lookup(in1 +% one, en1);
            value = in3 +% lookup(value, en2);
            out = lookup(value, en3);
        },
        1 => {
            const value = in2 +% one +% lookup(in1, en1);
            out = lookup(in3 +% lookup(value, en2), en3);
        },
        2 => {
            const value = in2 +% lookup(in1, en1);
            out = lookup(in3 +% one +% lookup(value, en2), en3);
        },
        3 => {
            const value = in3 +% lookup(in1 +% one, en1) +% lookup(in2, en2);
            out = lookup(value, en3);
        },
        4 => out = lookup(in3 +% lookup(in2, en2), en3) +% lookup(in1 +% one, en1),
        5 => out = lookup(in3 +% one, en3) +% lookup(in1 +% one, en1) +% lookup(in2 +% one, en2),
        6 => out = lookup(in3, en3) +% lookup(in1 +% one, en1) +% lookup(in2, en2),
        else => out = lookup(in3, en3) +% lookup(in1, en1) +% lookup(in2, en2) +% one,
    }
    return out >> 10;
}

fn advance(channel: *Channel, special: bool, position: u32, table_position: u32) void {
    var frequency: u32 = if (special) 2 else 0;
    for (&channel.slots) |*slot| {
        const fnum = channel.fnum[frequency];
        var delta: i32 = 0;
        if (fnum != 0) {
            const amplitude = phase_modulation[channel.fms][table_position];
            const log: u5 = @intCast(31 - @clz(fnum));
            delta = @intCast((amplitude << log) >> 9);
            if ((position & 0x10) != 0) {
                delta = -delta;
            }
        }
        const shifted: u32 = @bitCast((@as(i32, @intCast(fnum)) + delta) & 0x7FF);
        const base: i32 = @intCast((shifted << @as(u5, @intCast(channel.octave[frequency]))) >> 1);
        const detuned: i32 = (base + detune_table[slot.detune][channel.key_code[frequency]]) & 0x1FFFF;
        const increment: u32 = @intCast(((detuned * slot.multiple) >> 1) & 0xFFFFF);
        const ksr = channel.key_code[frequency] >> slot.key_scale_shift;
        if (slot.envelope.run(envelope_divider == 0, envelope_counter, ksr)) {
            slot.counter = slot.counter +% increment;
        } else {
            slot.counter = 0;
        }
        if (frequency != 0) {
            frequency = (frequency ^ 2) ^ (frequency >> 1);
        }
    }
}

pub fn run(out: *[2]i32) void {
    if ((mode & 3) != 0) {
        run_timers();
    }
    out.* = .{ 0, 0 };
    for (&channels, 0..) |*channel, index| {
        var value = channel_output(channel);
        if (index == 5 and dac_enabled) {
            value = dac_data;
        }
        out[0] = out[0] + (value & channel.left);
        out[1] = out[1] + (value & channel.right);
    }
    const position = ((lfo_count >> 18) & 1023) >> 5;
    const table_position = if ((position & 8) != 0) 7 - (position & 7) else position & 7;
    for (&channels, 0..) |*channel, index| {
        advance(channel, index == 2 and (mode & 0x40) != 0, position, table_position);
    }
    envelope_divider = envelope_divider + 1;
    if (envelope_divider == 3) {
        envelope_divider = 0;
        envelope_counter = envelope_counter +% 1;
    }
    lfo_count = lfo_count +% lfo_step;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &channels,
        &registers,
        &status,
        &timer_a,
        &timer_a_load,
        &timer_a_count,
        &timer_b,
        &timer_b_load,
        &timer_b_count,
        &mode,
        &dac_enabled,
        &dac_data,
        &envelope_counter,
        &envelope_divider,
        &lfo_count,
        &lfo_step,
    });
}
