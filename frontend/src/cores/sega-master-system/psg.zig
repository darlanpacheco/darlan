pub const SAMPLE_RATE: u32 = 44100;
pub const CAPACITY: usize = 2048;

const UNIT: i64 = 27;
const volumes = [16]i32{ 64, 50, 39, 31, 24, 19, 15, 12, 9, 7, 5, 4, 3, 2, 1, 0 };
const noise_periods = [3]i64{ 0x100, 0x200, 0x400 };

pub var output: [CAPACITY * 2]i16 = @splat(0);
pub var output_frames: usize = 0;

var clock: i64 = 3579545;
var time: i64 = 0;
var latch: u32 = 0;
var square_period: [3]i64 = @splat(0);
var square_counter: [3]i64 = @splat(0);
var square_phase: [3]bool = @splat(false);
var volume: [4]i32 = @splat(0);
var noise_select: u32 = 0;
var noise_white = true;
var noise_shifter: u32 = 0x8000;
var noise_counter: i64 = 0;
var sample_fraction: i64 = 0;
var sample_left: i64 = 0;
var sample_span: i64 = 1;
var accumulator: i64 = 0;
var dc: i64 = 0;

pub fn reset(rate: i64) void {
    clock = rate;
    time = 0;
    latch = 0;
    square_period = @splat(0);
    square_counter = @splat(0);
    square_phase = @splat(false);
    volume = @splat(0);
    noise_select = 0;
    noise_white = true;
    noise_shifter = 0x8000;
    noise_counter = 0;
    sample_fraction = 0;
    accumulator = 0;
    dc = 0;
    output_frames = 0;
    next_sample();
}

fn next_sample() void {
    sample_fraction = sample_fraction + clock;
    sample_span = @divTrunc(sample_fraction, SAMPLE_RATE);
    sample_fraction = sample_fraction - sample_span * SAMPLE_RATE;
    sample_left = sample_span;
}

fn square(channel: usize, length: i64) void {
    const period = square_period[channel];
    const level: i64 = volume[channel];
    if (period <= 128) {
        accumulator = accumulator + level * length;
        return;
    }
    var left = length;
    for (0..256) |_| {
        const step = @min(left, square_counter[channel]);
        if (square_phase[channel]) {
            accumulator = accumulator + level * 2 * step;
        }
        square_counter[channel] = square_counter[channel] - step;
        left = left - step;
        if (square_counter[channel] <= 0) {
            square_phase[channel] = !square_phase[channel];
            square_counter[channel] = period;
        }
        if (left <= 0) {
            break;
        }
    }
}

fn noise(length: i64) void {
    const level: i64 = volume[3];
    const base = if (noise_select < 3) noise_periods[noise_select] else square_period[2];
    var period = base * 2;
    if (period == 0) {
        period = 16;
    }
    var left = length;
    for (0..256) |_| {
        const step = @min(left, noise_counter);
        if ((noise_shifter & 1) == 0) {
            accumulator = accumulator + level * 2 * step;
        }
        noise_counter = noise_counter - step;
        left = left - step;
        if (noise_counter <= 0) {
            const feedback: u32 = if (noise_white) 0x9000 else 0x8000;
            const tap: u32 = if ((noise_shifter & 1) != 0) feedback else 0;
            noise_shifter = tap ^ (noise_shifter >> 1);
            noise_counter = period;
        }
        if (left <= 0) {
            break;
        }
    }
}

pub fn run_until(target: i64) void {
    for (0..1000000) |_| {
        if (time >= target) {
            break;
        }
        const length = @min(target - time, sample_left);
        square(0, length);
        square(1, length);
        square(2, length);
        noise(length);
        time = time + length;
        sample_left = sample_left - length;
        if (sample_left == 0) {
            emit();
            next_sample();
        }
    }
}

fn emit() void {
    const level = @divTrunc(accumulator * UNIT * 256, sample_span);
    accumulator = 0;
    dc = dc + @divTrunc(level - dc, 256);
    const value = @divTrunc(level - dc, 256);
    const sample: i16 = @intCast(@max(-32768, @min(32767, value)));
    if (output_frames < CAPACITY) {
        output[output_frames * 2] = sample;
        output[output_frames * 2 + 1] = sample;
        output_frames = output_frames + 1;
    }
}

pub fn write(target: i64, value: u8) void {
    run_until(target);
    if ((value & 0x80) != 0) {
        latch = value;
    }
    const channel = (latch >> 5) & 3;
    if ((latch & 0x10) != 0) {
        volume[channel] = volumes[value & 15];
    } else if (channel < 3) {
        const data: i64 = value;
        if ((value & 0x80) != 0) {
            square_period[channel] = (square_period[channel] & 0xFF00) | ((data << 4) & 0x00FF);
        } else {
            square_period[channel] = (square_period[channel] & 0x00FF) | ((data << 8) & 0x3F00);
        }
    } else {
        noise_select = value & 3;
        noise_white = (value & 0x04) != 0;
        noise_shifter = 0x8000;
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &output_frames,
        &clock,
        &time,
        &latch,
        &square_period,
        &square_counter,
        &square_phase,
        &volume,
        &noise_select,
        &noise_white,
        &noise_shifter,
        &noise_counter,
        &sample_fraction,
        &sample_left,
        &sample_span,
        &accumulator,
        &dc,
    });
}
