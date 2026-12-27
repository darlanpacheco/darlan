const ym2612 = @import("ym2612.zig");
const psg = @import("psg.zig");

pub const SAMPLE_RATE: u32 = 44100;
pub const CAPACITY: usize = 2048;
const FM_PERIOD: i64 = 72 * 7 * 2;

pub var output: [CAPACITY * 2]i16 = @splat(0);
pub var output_frames: usize = 0;

var clock: i64 = 53693175;
var time: i64 = 0;
var fm_next: i64 = 1;
var fm_values: [2]i32 = .{ 0, 0 };
var fm_held = false;
var latch: u32 = 0;
var sample_fraction: i64 = 0;
var sample_left: i64 = 0;
var sample_span: i64 = 1;
var accumulator: [2]i64 = .{ 0, 0 };
var dc: [2]i64 = .{ 0, 0 };

pub fn reset(rate: i64) void {
    clock = rate;
    time = 0;
    fm_next = 1;
    fm_values = .{ 0, 0 };
    fm_held = false;
    latch = 0;
    sample_fraction = 0;
    accumulator = .{ 0, 0 };
    dc = .{ 0, 0 };
    output_frames = 0;
    ym2612.reset();
    psg.reset();
    next_sample();
}

pub fn end_frame(length: i64) void {
    run_until(length);
    time = time - length;
    fm_next = fm_next - length;
}

fn next_sample() void {
    sample_fraction = sample_fraction + clock;
    sample_span = @divTrunc(sample_fraction, SAMPLE_RATE);
    sample_fraction = sample_fraction - sample_span * SAMPLE_RATE;
    sample_left = sample_span;
}

fn emit_channel(side: usize) i16 {
    const level = @divTrunc(accumulator[side] * 256, sample_span);
    accumulator[side] = 0;
    dc[side] = dc[side] + @divTrunc(level - dc[side], 256);
    const value = @divTrunc(level - dc[side], 256);
    return @intCast(@max(-32768, @min(32767, value)));
}

fn emit() void {
    const left = emit_channel(0);
    const right = emit_channel(1);
    if (output_frames < CAPACITY) {
        output[output_frames * 2] = left;
        output[output_frames * 2 + 1] = right;
        output_frames = output_frames + 1;
    }
}

pub fn run_until(target: i64) void {
    for (0..1 << 20) |_| {
        if (time >= target) {
            break;
        }
        if (time >= fm_next) {
            fm_values = .{ 0, 0 };
            if (!fm_held) {
                ym2612.run(&fm_values);
            }
            fm_next = fm_next + FM_PERIOD;
        }
        var length = @min(target - time, sample_left);
        length = @min(length, fm_next - time);
        const shared = psg.run(length);
        accumulator[0] = accumulator[0] + shared + fm_values[0] * length;
        accumulator[1] = accumulator[1] + shared + fm_values[1] * length;
        time = time + length;
        sample_left = sample_left - length;
        if (sample_left == 0) {
            emit();
            next_sample();
        }
    }
}

pub fn write_psg(now: i64, value: u8) void {
    run_until(now);
    psg.write(value);
}

pub fn write_fm(now: i64, port: u32, value: u32) void {
    if (fm_held) {
        return;
    }
    if ((port & 1) != 0) {
        run_until(now);
        ym2612.write(latch >> 8, latch & 0xFF, value);
    } else {
        latch = value | (if ((port & 2) != 0) @as(u32, 0x100) else 0);
    }
}

pub fn read_fm(now: i64) u32 {
    if (fm_held) {
        return 0;
    }
    run_until(now);
    return ym2612.status;
}

pub fn set_fm_reset(now: i64, held: bool) void {
    if (held and !fm_held) {
        run_until(now);
        ym2612.reset();
    }
    fm_held = held;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &output_frames,
        &clock,
        &time,
        &fm_next,
        &fm_values,
        &fm_held,
        &latch,
        &sample_fraction,
        &sample_left,
        &sample_span,
        &accumulator,
        &dc,
    });
}
