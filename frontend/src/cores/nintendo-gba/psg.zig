const io = @import("io.zig");

pub const TIMING_FACTOR: i32 = 4;
pub const FRAME_CYCLES: i32 = 0x400000 >> 9;

const square_duty = [4][8]i32{
    .{ 0, 0, 0, 0, 0, 0, 0, 1 },
    .{ 1, 0, 0, 0, 0, 0, 0, 1 },
    .{ 1, 0, 0, 0, 0, 1, 1, 1 },
    .{ 0, 1, 1, 1, 1, 1, 1, 0 },
};

const noise_mask = [64]u32{
    0x3f, 0x3e, 0x3c, 0x3d, 0x39, 0x38, 0x3a, 0x3b,
    0x33, 0x32, 0x30, 0x31, 0x35, 0x34, 0x36, 0x37,
    0x27, 0x26, 0x24, 0x25, 0x21, 0x20, 0x22, 0x23,
    0x2b, 0x2a, 0x28, 0x29, 0x2d, 0x2c, 0x2e, 0x2f,
    0x0f, 0x0e, 0x0c, 0x0d, 0x09, 0x08, 0x0a, 0x0b,
    0x03, 0x02, 0x00, 0x01, 0x05, 0x04, 0x06, 0x07,
    0x17, 0x16, 0x14, 0x15, 0x11, 0x10, 0x12, 0x13,
    0x1b, 0x1a, 0x18, 0x19, 0x1d, 0x1c, 0x1e, 0x1f,
};

const noise_population = [64]i32{
    6, 5, 4, 5, 4, 3, 4, 5, 4, 3, 2, 3, 4, 3, 4, 5,
    4, 3, 2, 3, 2, 1, 2, 3, 4, 3, 2, 3, 4, 3, 4, 5,
    4, 3, 2, 3, 2, 1, 2, 3, 2, 1, 0, 1, 2, 1, 2, 3,
    4, 3, 2, 3, 2, 1, 2, 3, 4, 3, 2, 3, 4, 3, 4, 5,
};

const Envelope = struct {
    length: i32 = 0,
    duty: usize = 0,
    step_time: i32 = 0,
    initial_volume: i32 = 0,
    current_volume: i32 = 0,
    direction: bool = false,
    dead: i32 = 2,
    next_step: i32 = 0,
};

const Sweep = struct {
    shift: u5 = 0,
    time: i32 = 0,
    step: i32 = 0,
    direction: bool = false,
    enable: bool = false,
    occurred: bool = false,
    real_frequency: i32 = 0,
};

const Square = struct {
    sweep: Sweep = .{},
    envelope: Envelope = .{},
    frequency: i32 = 0,
    length: i32 = 0,
    stop: bool = false,
    last_update: i32 = 0,
    index: usize = 0,
    sample: i32 = 0,
};

const Wave = struct {
    size: bool = false,
    bank: bool = false,
    enable: bool = false,
    sample: i32 = 0,
    length: i32 = 0,
    volume: u32 = 0,
    rate: i32 = 0,
    stop: bool = false,
    window: i32 = 0,
    data: [8]u32 = @splat(0),
    next_update: i32 = 0,
};

const Noise = struct {
    envelope: Envelope = .{},
    ratio: i32 = 0,
    frequency: u5 = 0,
    power: bool = false,
    stop: bool = false,
    length: i32 = 0,
    lfsr: u32 = 0,
    sample: i32 = 0,
    last_event: i32 = 0,
};

pub var channel_1: Square = .{};
pub var channel_2: Square = .{};
pub var channel_3: Wave = .{};
pub var channel_4: Noise = .{};

var volume_right: i32 = 0;
var volume_left: i32 = 0;
var routing: u32 = 0;
var playing: [4]bool = @splat(false);
var frame: u32 = 0;
var skip_frame: bool = false;
pub var enabled: bool = false;

pub fn reset() void {
    channel_1 = .{ .sweep = .{ .time = 8 } };
    channel_2 = .{};
    channel_3 = .{};
    channel_4 = .{};
    frame = 0;
    skip_frame = false;
    playing = @splat(false);
    volume_right = 0;
    volume_left = 0;
    routing = 0;
    enabled = false;
}

fn set_status(index: u5, value: bool) void {
    const register = io.REG_SOUNDCNT_X;
    const bit = @as(u32, 1) << index;
    io.registers[register] = io.registers[register] & ~bit;
    if (value) {
        io.registers[register] = io.registers[register] | bit;
    }
}

fn reset_envelope(envelope: *Envelope) bool {
    envelope.current_volume = envelope.initial_volume;
    envelope.next_step = envelope.step_time;
    update_envelope_dead(envelope);
    return envelope.initial_volume != 0 or envelope.direction;
}

fn reset_sweep(sweep: *Sweep) void {
    sweep.step = sweep.time;
    sweep.enable = sweep.step != 8 or sweep.shift != 0;
    sweep.occurred = false;
}

fn write_sweep(sweep: *Sweep, value: u32) bool {
    sweep.shift = @intCast(value & 7);
    const old_direction = sweep.direction;
    sweep.direction = value & 8 != 0;

    var on = true;
    if (sweep.occurred and old_direction and !sweep.direction) {
        on = false;
    }

    sweep.occurred = false;
    sweep.time = @intCast((value >> 4) & 7);
    if (sweep.time == 0) {
        sweep.time = 8;
    }

    return on;
}

fn write_duty(envelope: *Envelope, value: u32) void {
    envelope.length = @intCast(value & 0x3F);
    envelope.duty = (value >> 6) & 3;
}

fn write_envelope(envelope: *Envelope, value: u32) bool {
    envelope.step_time = @intCast(value & 7);
    envelope.direction = value & 8 != 0;
    envelope.initial_volume = @intCast((value >> 4) & 0xF);

    if (envelope.step_time == 0) {
        envelope.current_volume = envelope.current_volume & 0xF;
    }

    update_envelope_dead(envelope);
    return envelope.initial_volume != 0 or envelope.direction;
}

fn update_square_sample(channel: *Square) void {
    channel.sample = square_duty[channel.envelope.duty][channel.index] * channel.envelope.current_volume;
}

fn update_envelope(envelope: *Envelope) void {
    if (envelope.direction) {
        envelope.current_volume = envelope.current_volume + 1;
    } else {
        envelope.current_volume = envelope.current_volume - 1;
    }

    if (envelope.current_volume >= 15) {
        envelope.current_volume = 15;
        envelope.dead = 1;
    } else if (envelope.current_volume <= 0) {
        envelope.current_volume = 0;
        envelope.dead = 2;
    } else {
        envelope.next_step = envelope.step_time;
    }
}

fn update_envelope_dead(envelope: *Envelope) void {
    if (envelope.step_time == 0) {
        if (envelope.current_volume != 0) {
            envelope.dead = 1;
        } else {
            envelope.dead = 2;
        }
    } else if (!envelope.direction and envelope.current_volume == 0) {
        envelope.dead = 2;
    } else if (envelope.direction and envelope.current_volume == 0xF) {
        envelope.dead = 1;
    } else if (envelope.dead != 0) {
        envelope.next_step = envelope.step_time;
        envelope.dead = 0;
    }
}

fn update_sweep(channel: *Square, initial: bool) bool {
    if (initial or channel.sweep.time != 8) {
        var frequency = channel.sweep.real_frequency;

        if (channel.sweep.direction) {
            frequency = frequency - (frequency >> channel.sweep.shift);
            if (!initial and frequency >= 0) {
                channel.frequency = frequency;
                channel.sweep.real_frequency = frequency;
            }
        } else {
            frequency = frequency + (frequency >> channel.sweep.shift);
            if (frequency < 2048) {
                if (!initial and channel.sweep.shift != 0) {
                    channel.frequency = frequency;
                    channel.sweep.real_frequency = frequency;
                    if (!update_sweep(channel, true)) {
                        return false;
                    }
                }
            } else {
                return false;
            }
        }

        channel.sweep.occurred = true;
    }

    channel.sweep.step = channel.sweep.time;
    return true;
}

fn length_on_stop_write(was_stop: bool, stop: bool, length: *i32, index: u5) void {
    if (!was_stop and stop and length.* != 0 and frame & 1 == 0) {
        length.* = length.* - 1;
        if (length.* == 0) {
            playing[index] = false;
        }
    }
}

fn reload_length(length: *i32, maximum: i32, stop: bool) void {
    if (length.* == 0) {
        length.* = maximum;
        if (stop and frame & 1 == 0) {
            length.* = length.* - 1;
        }
    }
}

pub fn write_nr10(now: i32, value: u32) void {
    run(now, 0x1);
    if (!write_sweep(&channel_1.sweep, value)) {
        playing[0] = false;
        set_status(0, false);
    }
}

pub fn write_nr11(now: i32, value: u32) void {
    run(now, 0x1);
    write_duty(&channel_1.envelope, value);
    channel_1.length = 64 - channel_1.envelope.length;
}

pub fn write_nr12(now: i32, value: u32) void {
    run(now, 0x1);
    if (!write_envelope(&channel_1.envelope, value)) {
        playing[0] = false;
        set_status(0, false);
    }
}

pub fn write_nr13(now: i32, value: u32) void {
    run(now, 0x1);
    channel_1.frequency = (channel_1.frequency & 0x700) | @as(i32, @intCast(value & 0xFF));
}

pub fn write_nr14(now: i32, value: u32) void {
    run(now, 0x1);
    channel_1.frequency = (channel_1.frequency & 0xFF) | @as(i32, @intCast((value & 7) << 8));

    const was_stop = channel_1.stop;
    channel_1.stop = value & 0x40 != 0;
    length_on_stop_write(was_stop, channel_1.stop, &channel_1.length, 0);

    if (value & 0x80 != 0) {
        playing[0] = reset_envelope(&channel_1.envelope);
        channel_1.sweep.real_frequency = channel_1.frequency;
        reset_sweep(&channel_1.sweep);
        if (playing[0] and channel_1.sweep.shift != 0) {
            playing[0] = update_sweep(&channel_1, true);
        }
        reload_length(&channel_1.length, 64, channel_1.stop);
        update_square_sample(&channel_1);
    }

    set_status(0, playing[0]);
}

pub fn write_nr21(now: i32, value: u32) void {
    run(now, 0x2);
    write_duty(&channel_2.envelope, value);
    channel_2.length = 64 - channel_2.envelope.length;
}

pub fn write_nr22(now: i32, value: u32) void {
    run(now, 0x2);
    if (!write_envelope(&channel_2.envelope, value)) {
        playing[1] = false;
        set_status(1, false);
    }
}

pub fn write_nr23(now: i32, value: u32) void {
    run(now, 0x2);
    channel_2.frequency = (channel_2.frequency & 0x700) | @as(i32, @intCast(value & 0xFF));
}

pub fn write_nr24(now: i32, value: u32) void {
    run(now, 0x2);
    channel_2.frequency = (channel_2.frequency & 0xFF) | @as(i32, @intCast((value & 7) << 8));

    const was_stop = channel_2.stop;
    channel_2.stop = value & 0x40 != 0;
    length_on_stop_write(was_stop, channel_2.stop, &channel_2.length, 1);

    if (value & 0x80 != 0) {
        playing[1] = reset_envelope(&channel_2.envelope);
        reload_length(&channel_2.length, 64, channel_2.stop);
        update_square_sample(&channel_2);
    }

    set_status(1, playing[1]);
}

pub fn write_nr30(now: i32, value: u32) void {
    run(now, 0x4);
    channel_3.enable = value & 0x80 != 0;
    if (!channel_3.enable) {
        playing[2] = false;
        set_status(2, false);
    }
}

pub fn write_nr31(now: i32, value: u32) void {
    run(now, 0x4);
    channel_3.length = 256 - @as(i32, @intCast(value & 0xFF));
}

pub fn write_nr33(now: i32, value: u32) void {
    run(now, 0x4);
    channel_3.rate = (channel_3.rate & 0x700) | @as(i32, @intCast(value & 0xFF));
}

pub fn write_nr34(now: i32, value: u32) void {
    run(now, 0x4);
    channel_3.rate = (channel_3.rate & 0xFF) | @as(i32, @intCast((value & 7) << 8));

    const was_stop = channel_3.stop;
    channel_3.stop = value & 0x40 != 0;
    length_on_stop_write(was_stop, channel_3.stop, &channel_3.length, 2);

    if (value & 0x80 != 0) {
        playing[2] = channel_3.enable;
        reload_length(&channel_3.length, 256, channel_3.stop);
        channel_3.window = 0;
    }

    if (playing[2]) {
        channel_3.next_update = now +% (6 + 2 * (2048 - channel_3.rate)) * TIMING_FACTOR;
    }

    set_status(2, playing[2]);
}

pub fn write_nr41(now: i32, value: u32) void {
    run(now, 0x8);
    write_duty(&channel_4.envelope, value);
    channel_4.length = 64 - channel_4.envelope.length;
}

pub fn write_nr42(now: i32, value: u32) void {
    run(now, 0x8);
    if (!write_envelope(&channel_4.envelope, value)) {
        playing[3] = false;
        set_status(3, false);
    }
}

pub fn write_nr43(now: i32, value: u32) void {
    run(now, 0x8);
    channel_4.ratio = @intCast(value & 7);
    channel_4.frequency = @intCast((value >> 4) & 0xF);
    channel_4.power = value & 8 != 0;
}

pub fn write_nr44(now: i32, value: u32) void {
    run(now, 0x8);

    const was_stop = channel_4.stop;
    channel_4.stop = value & 0x40 != 0;
    length_on_stop_write(was_stop, channel_4.stop, &channel_4.length, 3);

    if (value & 0x80 != 0) {
        playing[3] = reset_envelope(&channel_4.envelope);
        channel_4.lfsr = 0;
        reload_length(&channel_4.length, 64, channel_4.stop);
        if (playing[3]) {
            channel_4.last_event = now;
        }
    }

    set_status(3, playing[3]);
}

pub fn write_nr50(now: i32, value: u32) void {
    run(now, 0xF);
    volume_right = @intCast(value & 7);
    volume_left = @intCast((value >> 4) & 7);
}

pub fn write_nr51(now: i32, value: u32) void {
    run(now, 0xF);
    routing = value & 0xFF;
}

pub fn write_nr52(now: i32, value: u32) void {
    const was_enabled = enabled;
    enabled = value & 0x80 != 0;

    if (!enabled) {
        playing = @splat(false);
        write_nr10(now, 0);
        write_nr12(now, 0);
        write_nr13(now, 0);
        write_nr14(now, 0);
        write_nr22(now, 0);
        write_nr23(now, 0);
        write_nr24(now, 0);
        write_nr30(now, 0);
        channel_3.volume = 0;
        write_nr33(now, 0);
        write_nr34(now, 0);
        write_nr42(now, 0);
        write_nr43(now, 0);
        write_nr44(now, 0);
        write_nr50(now, 0);
        write_nr51(now, 0);
        write_nr11(now, 0);
        write_nr21(now, 0);
        write_nr31(now, 0);
        write_nr41(now, 0);
        io.registers[io.REG_SOUNDCNT_X] = io.registers[io.REG_SOUNDCNT_X] & ~@as(u32, 0xF);
    } else if (!was_enabled) {
        skip_frame = false;
        frame = 7;
    }
}

fn get_wave_volume_shift() u5 {
    return switch (channel_3.volume) {
        0 => 4,
        1 => 0,
        2 => 1,
        else => 2,
    };
}

pub fn run(now: i32, channels: u32) void {
    if (!enabled) {
        return;
    }

    if (channels & 0x1 != 0 and ((playing[0] and channel_1.envelope.dead != 2) or now -% channel_1.last_update > 0x40000000 or channels == 0x1)) {
        run_square(&channel_1, now);
    }
    if (channels & 0x2 != 0 and ((playing[1] and channel_2.envelope.dead != 2) or now -% channel_2.last_update > 0x40000000 or channels == 0x2)) {
        run_square(&channel_2, now);
    }
    if (playing[2] and channels & 0x4 != 0) {
        run_wave(now);
    }
    if (playing[3] and channels & 0x8 != 0) {
        run_noise(now);
    }
}

fn run_square(channel: *Square, now: i32) void {
    const period = 4 * (2048 - channel.frequency) * TIMING_FACTOR;
    var difference = now -% channel.last_update;

    if (difference >= period) {
        difference = @divTrunc(difference, period);
        channel.index = (channel.index + @as(usize, @intCast(difference & 7))) & 7;
        channel.last_update = channel.last_update +% difference *% period;
        update_square_sample(channel);
    }
}

fn run_wave(now: i32) void {
    const cycles = 2 * (2048 - channel_3.rate) * TIMING_FACTOR;
    var difference = now -% channel_3.next_update;

    if (difference < 0) {
        return;
    }

    difference = @divTrunc(difference, cycles) + 1;

    var start: usize = 7;
    var end: usize = 0;
    var mask: i32 = 0x1F;

    if (channel_3.size) {
        mask = 0x3F;
    } else if (channel_3.bank) {
        end = 4;
    } else {
        start = 3;
    }

    const iterations: usize = @intCast(difference & mask);
    for (0..iterations) |_| {
        var carry = channel_3.data[end] & 0x000000F0;

        var index = start;
        for (0..8) |_| {
            const bits = channel_3.data[index] & 0x000000F0;
            channel_3.data[index] = ((channel_3.data[index] & 0x0F0F0F0F) << 4) | ((channel_3.data[index] & 0xF0F0F000) >> 12);
            channel_3.data[index] = channel_3.data[index] | (carry << 20);
            carry = bits;

            if (index == end) {
                break;
            }
            index = index - 1;
        }

        channel_3.sample = @intCast(carry >> 4);
    }

    if (channel_3.volume > 3) {
        channel_3.sample = channel_3.sample + (channel_3.sample << 1);
    }
    channel_3.sample = channel_3.sample >> get_wave_volume_shift();
    channel_3.next_update = channel_3.next_update +% difference *% cycles;
}

fn run_noise(now: i32) void {
    var cycles: i32 = 1;
    if (channel_4.ratio != 0) {
        cycles = 2 * channel_4.ratio;
    }
    cycles = cycles << channel_4.frequency;
    cycles = cycles *% (8 * TIMING_FACTOR);

    const difference = now -% channel_4.last_event;
    if (difference < cycles) {
        return;
    }

    var last: i32 = 0;
    var lsb: u32 = 0;
    var coefficient: u32 = 0x4000;

    if (channel_4.power) {
        coefficient = 0x4040;
    } else {
        var bits: u32 = 0;
        for (0..0x100000) |_| {
            if (last +% cycles *% 5 > difference) {
                break;
            }
            bits = channel_4.lfsr & 0x3F;
            channel_4.lfsr = channel_4.lfsr >> 5;
            channel_4.lfsr = channel_4.lfsr | ((0x4000 * noise_mask[bits]) >> 4);
            channel_4.lfsr = channel_4.lfsr & 0x7FFF;
            last = last +% cycles *% 5;
        }
        lsb = noise_mask[bits] & 1;
    }

    for (0..0x100000) |_| {
        if (last +% cycles > difference) {
            break;
        }
        lsb = (channel_4.lfsr ^ (channel_4.lfsr >> 1) ^ 1) & 1;
        channel_4.lfsr = channel_4.lfsr >> 1;
        if (lsb != 0) {
            channel_4.lfsr = channel_4.lfsr | coefficient;
        } else {
            channel_4.lfsr = channel_4.lfsr & ~coefficient;
        }
        last = last +% cycles;
    }

    channel_4.sample = @as(i32, @intCast(lsb)) * channel_4.envelope.current_volume;
    channel_4.last_event = channel_4.last_event +% last;
}

pub fn update_frame(now: i32) void {
    if (!enabled) {
        return;
    }
    if (skip_frame) {
        skip_frame = false;
        return;
    }

    run(now, 0x7);

    frame = (frame + 1) & 7;

    if (frame == 2 or frame == 6) {
        if (channel_1.sweep.enable) {
            channel_1.sweep.step = channel_1.sweep.step - 1;
            if (channel_1.sweep.step == 0) {
                if (!update_sweep(&channel_1, false)) {
                    playing[0] = false;
                }
                set_status(0, playing[0]);
            }
        }
    }

    if (frame == 0 or frame == 2 or frame == 4 or frame == 6) {
        clock_length(&channel_1.length, channel_1.stop, 0);
        clock_length(&channel_2.length, channel_2.stop, 1);
        clock_length(&channel_3.length, channel_3.stop, 2);
        clock_length(&channel_4.length, channel_4.stop, 3);
    } else if (frame == 7) {
        if (playing[0] and channel_1.envelope.dead == 0) {
            channel_1.envelope.next_step = channel_1.envelope.next_step - 1;
            if (channel_1.envelope.next_step == 0) {
                update_envelope(&channel_1.envelope);
                update_square_sample(&channel_1);
            }
        }

        if (playing[1] and channel_2.envelope.dead == 0) {
            channel_2.envelope.next_step = channel_2.envelope.next_step - 1;
            if (channel_2.envelope.next_step == 0) {
                update_envelope(&channel_2.envelope);
                update_square_sample(&channel_2);
            }
        }

        if (playing[3] and channel_4.envelope.dead == 0) {
            channel_4.envelope.next_step = channel_4.envelope.next_step - 1;
            if (channel_4.envelope.next_step == 0) {
                const sample = channel_4.sample;
                update_envelope(&channel_4.envelope);
                if (sample > 0) {
                    channel_4.sample = channel_4.envelope.current_volume;
                } else {
                    channel_4.sample = 0;
                }
            }
        }
    }
}

fn clock_length(length: *i32, stop: bool, index: u5) void {
    if (length.* != 0 and stop) {
        length.* = length.* - 1;
        if (length.* == 0) {
            playing[index] = false;
            set_status(index, false);
        }
    }
}

pub fn sample_output() [2]i32 {
    var left: i32 = 0;
    var right: i32 = 0;

    if (routing & 0x10 != 0) {
        left = left + channel_1.sample;
    }
    if (routing & 0x01 != 0) {
        right = right + channel_1.sample;
    }
    if (routing & 0x20 != 0) {
        left = left + channel_2.sample;
    }
    if (routing & 0x02 != 0) {
        right = right + channel_2.sample;
    }
    if (routing & 0x40 != 0) {
        left = left + channel_3.sample;
    }
    if (routing & 0x04 != 0) {
        right = right + channel_3.sample;
    }

    left = left << 3;
    right = right << 3;

    const noise = channel_4.sample << 3;
    if (routing & 0x80 != 0) {
        left = left + noise;
    }
    if (routing & 0x08 != 0) {
        right = right + noise;
    }

    const output_left: i16 = @truncate(left * (1 + volume_left));
    const output_right: i16 = @truncate(right * (1 + volume_right));

    return .{ output_left, output_right };
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &channel_1,
        &channel_2,
        &channel_3,
        &channel_4,
        &volume_right,
        &volume_left,
        &routing,
        &playing,
        &frame,
        &skip_frame,
        &enabled,
    });
}
