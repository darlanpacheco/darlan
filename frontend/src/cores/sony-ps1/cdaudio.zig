const BUFFER = 0x2000;

pub var samples: [2][BUFFER]i16 = @splat(@splat(0));
pub var size: u32 = 0;
pub var frequency: u32 = 0;
pub var position: u32 = 0;
pub var volume: [2][2]u8 = .{ .{ 0x80, 0 }, .{ 0, 0x80 } };
pub var muted = false;

var previous: [2][2]i32 = @splat(@splat(0));
var ring: [2][64]i16 = @splat(@splat(0));
var ring_position: u32 = 0;
var phase: u32 = 0;

const impulse = [7][25]i32{
    .{ 0, -5, 17, -35, 70, -23, -68, 347, -839, 2062, -4681, 15367, 21472, -5882, 2810, -1352, 635, -235, 26, 43, -35, 16, -8, 2, 0 },
    .{ 0, -2, 10, -34, 65, -84, 52, 9, -266, 1024, -2680, 9036, 26516, -6016, 3021, -1571, 848, -365, 107, 10, -16, 17, -8, 3, -1 },
    .{ -2, 0, 3, -19, 60, -75, 162, -227, 306, -67, -615, 3229, 29883, -4532, 2488, -1471, 882, -424, 166, -27, 5, 6, -8, 3, -1 },
    .{ -1, 3, -2, -5, 31, -74, 179, -402, 689, -926, 1272, -1446, 31033, -1446, 1272, -926, 689, -402, 179, -74, 31, -5, -2, 3, -1 },
    .{ -1, 3, -8, 6, 5, -27, 166, -424, 882, -1471, 2488, -4532, 29883, 3229, -615, -67, 306, -227, 162, -75, 60, -19, 3, 0, -2 },
    .{ -1, 3, -8, 17, -16, 10, 107, -365, 848, -1571, 3021, -6016, 26516, 9036, -2680, 1024, -266, 9, 52, -84, 65, -34, 10, -2, 0 },
    .{ 0, 2, -8, 16, -35, 43, 26, -235, 635, -1352, 2810, -5882, 21472, 15367, -4681, 2062, -839, 347, -68, -23, 70, -35, 17, -5, 0 },
};

const weights = [16][2]i32{
    .{ 0, 0 }, .{ 60, 0 }, .{ 115, -52 }, .{ 98, -55 }, .{ 122, -60 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 },
    .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 },     .{ 0, 0 },    .{ 0, 0 },      .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 },
};

pub fn clear() void {
    samples = @splat(@splat(0));
    size = 0;
    frequency = 0;
    position = 0;
    previous = @splat(@splat(0));
    ring = @splat(@splat(0));
    ring_position = 0;
    phase = 0;
}

pub fn busy() bool {
    return position < size;
}

fn clamp(value: i32) i32 {
    return @max(-32768, @min(32767, value));
}

fn take() [2]i32 {
    const result = [2]i32{ samples[0][position], samples[1][position] };
    position = position + 1;
    return result;
}

pub fn next() [2]i32 {
    var result: [2]i32 = @splat(0);
    const rate = if (position < size) frequency else 0;
    if (rate == 0) {
        return result;
    }
    if (rate == 7 or rate == 14) {
        result = take();
        if (rate == 14) {
            result = take();
        }
    } else {
        for (0..2) |i| {
            const start = (ring_position + 32 - 25) & 0x1f;
            var sum: i32 = 0;
            for (0..25) |s| {
                sum = sum + impulse[phase][s] * ring[i][start + s];
            }
            result[i] = clamp(sum >> 15);
        }
        phase = phase + rate;
        if (phase >= 7) {
            phase = phase - 7;
            const raw = take();
            for (0..2) |i| {
                ring[i][ring_position] = @intCast(raw[i]);
                ring[i][ring_position + 32] = @intCast(raw[i]);
            }
            ring_position = (ring_position + 1) & 0x1f;
        }
    }
    const left = clamp(((result[0] * volume[0][0]) >> 7) + ((result[1] * volume[1][0]) >> 7));
    const right = clamp(((result[0] * volume[0][1]) >> 7) + ((result[1] * volume[1][1]) >> 7));
    return if (muted) .{ 0, 0 } else .{ left, right };
}

pub fn cdda(sector: *const [2352]u8, silent: bool, speed: u32) void {
    frequency = 7 * speed;
    size = 588;
    position = 0;
    for (0..588) |i| {
        for (0..2) |channel| {
            const at = i * 4 + channel * 2;
            const raw = @as(u16, sector[at]) | (@as(u16, sector[at + 1]) << 8);
            samples[channel][i] = if (silent) 0 else @bitCast(raw);
        }
    }
}

fn adpcm(input: *const [28]u8, output: *[30]i16, shift: u32, weight: u32) void {
    for (0..28) |i| {
        var sample: i32 = @as(i16, @bitCast(@as(u16, input[i]) << 8));
        sample = sample >> @intCast(shift);
        sample = sample + ((@as(i32, output[i + 1]) * weights[weight][0]) >> 6) + ((@as(i32, output[i]) * weights[weight][1]) >> 6);
        output[i + 2] = @intCast(clamp(sample));
    }
}

pub fn xa(sector: *const [2352]u8) void {
    const coding = sector[19];
    const shift_unit: u32 = if (coding & 0x10 != 0) 0 else 1;
    const stereo = coding & 0x01 != 0;
    const units: u32 = @as(u32, 4) << @intCast(shift_unit);
    position = 0;
    size = 18 * units * 28;
    if (stereo) {
        size = size >> 1;
    }
    frequency = if (coding & 0x04 != 0) 3 else 6;
    for (0..18) |group| {
        const base = 24 + group * 128;
        for (0..units) |index| {
            const unit: u32 = @intCast(index);
            const slot = (unit & 3) | ((unit & 4) << 1);
            const parameter = sector[base + slot];
            const copy = sector[base + (slot | 4)];
            var input: [28]u8 = undefined;
            var output: [30]i16 = undefined;
            for (0..28) |i| {
                var value = sector[base + 16 + i * 4 + (unit >> @intCast(shift_unit))];
                if (shift_unit != 0) {
                    if (unit & 1 == 0) {
                        value = value << 4;
                    }
                    value = value & 0xf0;
                }
                input[i] = value;
            }
            const side: u32 = if (stereo) unit & 1 else 0;
            output[0] = @intCast(previous[side][1]);
            output[1] = @intCast(previous[side][0]);
            adpcm(&input, &output, parameter & 0x0f, parameter >> 4);
            previous[side][0] = output[29];
            previous[side][1] = output[28];
            if (parameter != copy) {
                output = @splat(0);
            }
            const at = if (stereo)
                group * (@as(u32, 2) << @intCast(shift_unit)) * 28 + (unit >> 1) * 28
            else
                group * units * 28 + unit * 28;
            for (0..28) |s| {
                if (stereo) {
                    samples[side][at + s] = output[2 + s];
                } else {
                    samples[0][at + s] = output[2 + s];
                    samples[1][at + s] = output[2 + s];
                }
            }
        }
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &samples,
        &size,
        &frequency,
        &position,
        &volume,
        &muted,
        &previous,
        &ring,
        &ring_position,
        &phase,
    });
}
