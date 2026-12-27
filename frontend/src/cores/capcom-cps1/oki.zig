const rom = @import("rom.zig");

const Channel = struct {
    playing: bool = false,
    position: u32 = 0,
    remaining: i32 = 0,
    sample: i32 = 0,
    step: i32 = 0,
    volume: i32 = 0,
    delta: u32 = 0,
};

const step_shift = [8]i32{ -1, -1, -1, -1, 2, 4, 6, 8 };
const volumes = [16]i32{ 256, 181, 128, 91, 64, 46, 32, 23, 16, 11, 8, 6, 4, 3, 2, 1 };
const steps = [49]i32{ 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552 };

var channels: [4]Channel = @splat(.{});
var command_pending: bool = false;
var sample_info: u32 = 0;
var fraction: u32 = 0;
var step_size: u32 = 0;
var previous: i32 = 0;
var current: i32 = 0;

pub fn reset(rate: u32, output_rate: u32) void {
    channels = @splat(.{});
    command_pending = false;
    sample_info = 0;
    fraction = 0;
    step_size = (rate << 12) / output_rate;
    previous = 0;
    current = 0;
}

pub fn status() u32 {
    var bits: u32 = 0;
    for (0..4) |index| {
        if (channels[index].playing) {
            bits = bits | (@as(u32, 1) << @as(u5, @intCast(index)));
        }
    }
    return bits;
}

fn data(address: u32) u32 {
    return rom.oki[address & 0x3FFFF];
}

fn read_address(offset: u32) u32 {
    return (data(offset) << 17) | (data(offset + 1) << 9) | (data(offset + 2) << 1);
}

pub fn write(value: u32) void {
    if (command_pending) {
        command_pending = false;
        const volume = volumes[value & 0x0F];
        const selected = value >> 4;
        for (0..4) |index| {
            const channel = &channels[index];
            if ((selected & (@as(u32, 1) << @as(u5, @intCast(index)))) == 0 or channel.playing) {
                continue;
            }
            const start = read_address(sample_info & 0x3FF);
            const end = read_address((sample_info & 0x3FF) + 3);
            sample_info = sample_info & 0xFF;
            const count = @as(i32, @intCast(end)) - @as(i32, @intCast(start));
            if (count < 0x80000) {
                channel.volume = volume;
                channel.position = start;
                channel.remaining = count;
                channel.step = 0;
                channel.sample = -1;
                channel.playing = true;
            }
        }
        return;
    }
    if ((value & 0x80) != 0) {
        sample_info = (value & 0x7F) << 3;
        command_pending = true;
        return;
    }
    const selected = value >> 3;
    for (0..4) |index| {
        if ((selected & (@as(u32, 1) << @as(u5, @intCast(index)))) != 0) {
            channels[index].playing = false;
        }
    }
}

fn clock_channel(channel: *Channel) void {
    if (!channel.playing) {
        return;
    }
    if (channel.remaining <= 0) {
        channel.playing = false;
        return;
    }
    channel.remaining = channel.remaining - 1;
    var nibble: u32 = 0;
    if ((channel.position & 1) != 0) {
        nibble = channel.delta & 0x0F;
    } else {
        channel.delta = data(channel.position >> 1);
        nibble = channel.delta >> 4;
    }
    const size = steps[@intCast(channel.step)];
    var delta = size >> 3;
    if ((nibble & 1) != 0) {
        delta = delta + (size >> 2);
    }
    if ((nibble & 2) != 0) {
        delta = delta + (size >> 1);
    }
    if ((nibble & 4) != 0) {
        delta = delta + size;
    }
    if ((nibble & 8) != 0) {
        delta = -delta;
    }
    channel.sample = @max(-2048, @min(2047, channel.sample + delta));
    channel.step = @max(0, @min(48, channel.step + step_shift[nibble & 7]));
    current = current + @divTrunc(channel.sample * channel.volume, 16);
    channel.position = channel.position + 1;
}

pub fn render() i32 {
    for (0..8) |_| {
        if (fraction < 0x1000) {
            break;
        }
        previous = current;
        current = 0;
        for (0..4) |index| {
            clock_channel(&channels[index]);
        }
        fraction = fraction - 0x1000;
    }
    const sample = previous + @as(i32, @intCast((@as(i64, current - previous) * fraction) >> 12));
    fraction = fraction + step_size;
    return sample;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &channels,
        &command_pending,
        &sample_info,
        &fraction,
        &step_size,
        &previous,
        &current,
    });
}
