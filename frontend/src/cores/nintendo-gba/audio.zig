const gba = @import("gba.zig");
const io = @import("io.zig");
const dma = @import("dma.zig");
const psg = @import("psg.zig");
const timing = @import("timing.zig");

pub const SAMPLE_RATE: u32 = 0x8000;

const FIFO_SIZE: u32 = 8;
const MAX_SAMPLES: usize = 16;
const FIFO_A_ADDRESS: u32 = 0x040000A0;
const FIFO_B_ADDRESS: u32 = 0x040000A4;
const SAMPLE_INTERVAL: i32 = 0x1000000 / 0x4000;
const OUTPUT_MAXIMUM: usize = 8192;
const MASTER_VOLUME: i32 = 0x100;

const Fifo = struct {
    fifo: [8]u32 = @splat(0),
    write_index: u32 = 0,
    read_index: u32 = 0,
    internal_sample: u32 = 0,
    internal_remaining: u32 = 0,
    dma_source: u32 = 0,
    samples: [MAX_SAMPLES]i8 = @splat(0),
};

pub var enabled: bool = false;

var channel_a: Fifo = .{};
var channel_b: Fifo = .{};
var channel_a_left: bool = false;
var channel_a_right: bool = false;
var channel_a_timer: u32 = 0;
var channel_b_left: bool = false;
var channel_b_right: bool = false;
var channel_b_timer: u32 = 0;
var volume: u32 = 0;
var volume_a: bool = false;
var volume_b: bool = false;
var soundbias: u32 = 0x200;
var sample_interval: i32 = 0x200;
var last_sample: i32 = 0;
var sample_index: usize = 0;
var current: [MAX_SAMPLES][2]i32 = @splat(.{ 0, 0 });

var output: [OUTPUT_MAXIMUM * 2]i16 = @splat(0);
var output_count: usize = 0;

var sample_event: timing.Event = .{ .callback = &on_sample, .priority = 0x18 };
var frame_event: timing.Event = .{ .callback = &on_frame, .priority = 0x10 };

fn now() i32 {
    return timing.get_current_time(&gba.timing_state);
}

fn get_resolution() u5 {
    return @intCast((soundbias >> 14) & 3);
}

pub fn start() void {}

pub fn reset() void {
    psg.reset();

    timing.deschedule(&gba.timing_state, &frame_event);
    timing.schedule(&gba.timing_state, &frame_event, 0);
    timing.deschedule(&gba.timing_state, &sample_event);
    timing.schedule(&gba.timing_state, &sample_event, 0);

    channel_a = .{ .dma_source = 1 };
    channel_b = .{ .dma_source = 2 };
    soundbias = 0x200;
    volume = 0;
    volume_a = false;
    volume_b = false;
    last_sample = 0;
    sample_index = 0;
    channel_a_left = false;
    channel_a_right = false;
    channel_a_timer = 0;
    channel_b_left = false;
    channel_b_right = false;
    channel_b_timer = 0;
    enabled = false;
    sample_interval = 0x200;
    output_count = 0;
}

pub fn take_samples() []const i16 {
    const result = output[0 .. output_count * 2];
    output_count = 0;
    return result;
}

fn apply_bias(input: i32) i32 {
    const bias: i32 = @intCast(soundbias & 0x3FF);
    var biased = input + bias;

    if (biased >= 0x400) {
        biased = 0x3FF;
    } else if (biased < 0) {
        biased = 0;
    }

    return ((biased - bias) * MASTER_VOLUME * 3) >> 4;
}

fn direct_sound(channel: *const Fifo, index: usize, full_volume: bool) i32 {
    const value: i32 = @as(i32, channel.samples[index]) << 2;

    if (full_volume) {
        return value;
    }

    return value >> 1;
}

pub fn sample(timestamp: i32) void {
    var elapsed = timestamp -% last_sample;
    elapsed = elapsed -% @as(i32, @intCast(sample_index)) * sample_interval;

    const maximum = @as(usize, 2) << get_resolution();
    var index = sample_index;

    for (0..MAX_SAMPLES) |_| {
        if (elapsed < sample_interval or index >= maximum) {
            break;
        }

        const psg_shift: u5 = @intCast(4 - volume);
        psg.run(@as(i32, @intCast(index)) * sample_interval +% last_sample, 0xF);
        const psg_output = psg.sample_output();
        var left = psg_output[0] >> psg_shift;
        var right = psg_output[1] >> psg_shift;

        if (channel_a_left) {
            left = left + direct_sound(&channel_a, index, volume_a);
        }
        if (channel_a_right) {
            right = right + direct_sound(&channel_a, index, volume_a);
        }
        if (channel_b_left) {
            left = left + direct_sound(&channel_b, index, volume_b);
        }
        if (channel_b_right) {
            right = right + direct_sound(&channel_b, index, volume_b);
        }

        current[index] = .{ apply_bias(@as(i16, @truncate(left))), apply_bias(@as(i16, @truncate(right))) };

        index = index + 1;
        elapsed = elapsed - sample_interval;
    }

    sample_index = index;
    if (index == maximum) {
        last_sample = last_sample +% SAMPLE_INTERVAL;
        sample_index = 0;
    }
}

fn push_output(left: i32, right: i32) void {
    if (output_count >= OUTPUT_MAXIMUM) {
        return;
    }

    output[output_count * 2] = @truncate(clamp_16(left));
    output[output_count * 2 + 1] = @truncate(clamp_16(right));
    output_count = output_count + 1;
}

fn clamp_16(value: i32) i32 {
    if (value > 32767) {
        return 32767;
    }
    if (value < -32768) {
        return -32768;
    }
    return value;
}

fn on_sample(target: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    const late: i32 = @bitCast(cycles_late);
    sample(now() -% late);

    const count = @as(usize, 2) << get_resolution();
    const group = count / 2;

    for (0..2) |half| {
        var left: i32 = 0;
        var right: i32 = 0;
        for (0..group) |offset| {
            left = left + current[half * group + offset][0];
            right = right + current[half * group + offset][1];
        }
        const divisor: i32 = @intCast(group);
        push_output(@divTrunc(left, divisor), @divTrunc(right, divisor));
    }

    @memset(&channel_a.samples, channel_a.samples[count - 1]);
    @memset(&channel_b.samples, channel_b.samples[count - 1]);

    timing.schedule(target, &sample_event, SAMPLE_INTERVAL - late);
}

fn on_frame(target: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    sample(now());
    timing.schedule(target, &frame_event, psg.TIMING_FACTOR * psg.FRAME_CYCLES - @as(i32, @bitCast(cycles_late)));
    psg.update_frame(now());
}

pub fn write_sound1cnt_lo(value: u32) void {
    sample(now());
    psg.write_nr10(now(), value & 0xFF);
}

pub fn write_sound1cnt_hi(value: u32) void {
    sample(now());
    psg.write_nr11(now(), value & 0xFF);
    psg.write_nr12(now(), (value >> 8) & 0xFF);
}

pub fn write_sound1cnt_x(value: u32) void {
    sample(now());
    psg.write_nr13(now(), value & 0xFF);
    psg.write_nr14(now(), (value >> 8) & 0xFF);
}

pub fn write_sound2cnt_lo(value: u32) void {
    sample(now());
    psg.write_nr21(now(), value & 0xFF);
    psg.write_nr22(now(), (value >> 8) & 0xFF);
}

pub fn write_sound2cnt_hi(value: u32) void {
    sample(now());
    psg.write_nr23(now(), value & 0xFF);
    psg.write_nr24(now(), (value >> 8) & 0xFF);
}

pub fn write_sound3cnt_lo(value: u32) void {
    sample(now());
    psg.channel_3.size = value & 0x20 != 0;
    psg.channel_3.bank = value & 0x40 != 0;
    psg.write_nr30(now(), value & 0xFF);
}

pub fn write_sound3cnt_hi(value: u32) void {
    sample(now());
    psg.write_nr31(now(), value & 0xFF);
    psg.channel_3.volume = ((value >> 8) >> 5) & 7;
}

pub fn write_sound3cnt_x(value: u32) void {
    sample(now());
    psg.write_nr33(now(), value & 0xFF);
    psg.write_nr34(now(), (value >> 8) & 0xFF);
}

pub fn write_sound4cnt_lo(value: u32) void {
    sample(now());
    psg.write_nr41(now(), value & 0xFF);
    psg.write_nr42(now(), (value >> 8) & 0xFF);
}

pub fn write_sound4cnt_hi(value: u32) void {
    sample(now());
    psg.write_nr43(now(), value & 0xFF);
    psg.write_nr44(now(), (value >> 8) & 0xFF);
}

pub fn write_soundcnt_lo(value: u32) void {
    sample(now());
    psg.write_nr50(now(), value & 0xFF);
    psg.write_nr51(now(), (value >> 8) & 0xFF);
}

pub fn write_soundcnt_hi(value: u32) void {
    volume = value & 3;
    volume_a = value & 0x0004 != 0;
    volume_b = value & 0x0008 != 0;
    channel_a_right = value & 0x0100 != 0;
    channel_a_left = value & 0x0200 != 0;
    channel_a_timer = (value >> 10) & 1;
    channel_b_right = value & 0x1000 != 0;
    channel_b_left = value & 0x2000 != 0;
    channel_b_timer = (value >> 14) & 1;

    if (value & 0x0800 != 0) {
        channel_a.write_index = 0;
        channel_a.read_index = 0;
    }
    if (value & 0x8000 != 0) {
        channel_b.write_index = 0;
        channel_b.read_index = 0;
    }
}

pub fn write_soundcnt_x(value: u32) void {
    sample(now());
    enabled = value & 0x80 != 0;
    psg.write_nr52(now(), value & 0xFF);

    if (!enabled) {
        var address: u32 = io.ADDRESS_SOUND1CNT_LO;
        for (0..16) |_| {
            if (address >= io.ADDRESS_SOUNDCNT_HI) {
                break;
            }
            io.registers[address >> 1] = 0;
            address = address + 2;
        }

        psg.channel_3.size = false;
        psg.channel_3.bank = false;
        psg.channel_3.volume = 0;
        volume = 0;
        volume_a = false;
        volume_b = false;
        io.registers[io.ADDRESS_SOUNDCNT_HI >> 1] = io.registers[io.ADDRESS_SOUNDCNT_HI >> 1] & 0xFF00;
    }
}

pub fn write_soundbias(value: u32) void {
    const timestamp = now();
    sample(timestamp);

    soundbias = value;
    const old_interval = sample_interval;
    sample_interval = @as(i32, 0x200) >> get_resolution();

    if (old_interval != sample_interval) {
        const elapsed = timestamp -% last_sample;
        const shift: u5 = @intCast(9 - @as(u32, get_resolution()));
        const index = elapsed >> shift;
        if (index < 0 or index >= MAX_SAMPLES) {
            sample_index = 0;
        } else {
            sample_index = @intCast(index);
        }
    }
}

pub fn write_psg_byte(address: u32, value: u32) bool {
    const handled = switch (address) {
        0x062, 0x063, 0x064, 0x065, 0x068, 0x069, 0x06C, 0x06D, 0x072, 0x073, 0x074, 0x075, 0x078, 0x079, 0x07C, 0x07D => true,
        else => false,
    };

    if (!handled) {
        return false;
    }

    sample(now());
    const time = now();

    switch (address) {
        0x062 => psg.write_nr11(time, value),
        0x063 => psg.write_nr12(time, value),
        0x064 => psg.write_nr13(time, value),
        0x065 => psg.write_nr14(time, value),
        0x068 => psg.write_nr21(time, value),
        0x069 => psg.write_nr22(time, value),
        0x06C => psg.write_nr23(time, value),
        0x06D => psg.write_nr24(time, value),
        0x072 => psg.write_nr31(time, value),
        0x073 => psg.channel_3.volume = (value >> 5) & 7,
        0x074 => psg.write_nr33(time, value),
        0x075 => psg.write_nr34(time, value),
        0x078 => psg.write_nr41(time, value),
        0x079 => psg.write_nr42(time, value),
        0x07C => psg.write_nr43(time, value),
        else => psg.write_nr44(time, value),
    }

    return true;
}

fn get_wave_bank() usize {
    if (!enabled) {
        return 1;
    }
    if (psg.channel_3.bank) {
        return 0;
    }
    return 1;
}

pub fn write_wave_ram(index: u32, value: u32) void {
    const bank = get_wave_bank();
    psg.run(now(), 0x4);
    psg.channel_3.data[(index & 3) | (bank * 4)] = value;
}

pub fn read_wave_ram(index: u32) u32 {
    const bank = get_wave_bank();
    psg.run(now(), 0x4);
    return psg.channel_3.data[(index & 3) | (bank * 4)];
}

pub fn clear_wave_ram() void {
    psg.channel_3.data = @splat(0);
}

pub fn write_fifo(address: u32, value: u32) u32 {
    var channel = &channel_a;
    if (address == io.ADDRESS_FIFO_B_LO) {
        channel = &channel_b;
    } else if (address != io.ADDRESS_FIFO_A_LO) {
        return value;
    }

    channel.fifo[channel.write_index] = value;
    channel.write_index = channel.write_index + 1;
    if (channel.write_index == FIFO_SIZE) {
        channel.write_index = 0;
    }

    return channel.fifo[channel.write_index];
}

pub fn on_timer_overflow(timer_index: u32, cycles_late: u32) void {
    if (!enabled) {
        return;
    }

    if ((channel_a_left or channel_a_right) and channel_a_timer == timer_index) {
        sample_fifo(&channel_a, cycles_late);
    }
    if ((channel_b_left or channel_b_right) and channel_b_timer == timer_index) {
        sample_fifo(&channel_b, cycles_late);
    }
}

fn schedule_fifo_dma(number: u32) void {
    const info = &dma.channels[number];

    info.control = (info.control & ~@as(u32, 0x0060)) | (2 << 5);
    info.control = info.control | 0x0400;
    info.destination_offset = 0;

    if (info.source_offset > 0) {
        info.source_offset = 4;
    } else if (info.source_offset < 0) {
        info.source_offset = -4;
    }

    if (info.destination == FIFO_A_ADDRESS) {
        channel_a.dma_source = number;
    } else if (info.destination == FIFO_B_ADDRESS) {
        channel_b.dma_source = number;
    }
}

fn sample_fifo(channel: *Fifo, cycles_late: u32) void {
    var size: u32 = 0;
    if (channel.write_index >= channel.read_index) {
        size = channel.write_index - channel.read_index;
    } else {
        size = FIFO_SIZE - channel.read_index + channel.write_index;
    }

    if (FIFO_SIZE - size > 4 and channel.dma_source > 0) {
        const info = &dma.channels[channel.dma_source];
        if (dma.get_timing(info) == dma.TIMING_CUSTOM) {
            info.when = @as(u32, @bitCast(now())) -% cycles_late;
            info.next_count = 4;
            dma.recalculate_cycles();
            schedule_fifo_dma(channel.dma_source);
            dma.update();
        }
    }

    if (channel.internal_remaining == 0 and size != 0) {
        channel.internal_sample = channel.fifo[channel.read_index];
        channel.internal_remaining = 4;
        channel.read_index = channel.read_index + 1;
        if (channel.read_index == FIFO_SIZE) {
            channel.read_index = 0;
        }
    }

    const resolution = get_resolution();
    const bits: i32 = @as(i32, 2) << resolution;
    const shift: u5 = @intCast(9 - @as(u32, resolution));
    var until = timing.get_until(&gba.timing_state, &sample_event) - 1;
    until = until + (@as(i32, 1) << shift);
    until = until >> shift;
    if (bits < until) {
        until = bits;
    }

    const value: i8 = @bitCast(@as(u8, @truncate(channel.internal_sample)));
    var index = bits - until;
    for (0..MAX_SAMPLES) |_| {
        if (index >= bits) {
            break;
        }
        if (index >= 0) {
            channel.samples[@intCast(index)] = value;
        }
        index = index + 1;
    }

    if (channel.internal_remaining != 0) {
        channel.internal_sample = channel.internal_sample >> 8;
        channel.internal_remaining = channel.internal_remaining - 1;
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &enabled,
        &channel_a,
        &channel_b,
        &channel_a_left,
        &channel_a_right,
        &channel_a_timer,
        &channel_b_left,
        &channel_b_right,
        &channel_b_timer,
        &volume,
        &volume_a,
        &volume_b,
        &soundbias,
        &sample_interval,
        &last_sample,
        &sample_index,
        &current,
        &output_count,
    });
}

pub fn events() [2]*timing.Event {
    return .{ &sample_event, &frame_event };
}
