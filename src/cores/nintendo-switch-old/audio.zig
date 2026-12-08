const kernel = @import("kernel.zig");

pub const SAMPLE_RATE: u64 = 48000;
pub const TICKS_PER_SAMPLE: u64 = 400;

const RING_FRAMES: u64 = 1 << 17;
const OUT_FRAMES: usize = 8192;

var ring: [RING_FRAMES * 2]i16 = @splat(0);
var out: [OUT_FRAMES * 2]i16 = @splat(0);
var rendered: u64 = 0;
var write_end: u64 = 0;

pub fn now_sample() u64 {
    return kernel.ticks / TICKS_PER_SAMPLE;
}

pub fn add_frame(sample: u64, left: i32, right: i32) void {
    if (sample < rendered or sample >= rendered + RING_FRAMES) {
        return;
    }
    const index: usize = @intCast((sample % RING_FRAMES) * 2);
    const mixed_left = @as(i32, ring[index]) + left;
    const mixed_right = @as(i32, ring[index + 1]) + right;
    ring[index] = @intCast(@max(-32768, @min(32767, mixed_left)));
    ring[index + 1] = @intCast(@max(-32768, @min(32767, mixed_right)));
}

pub fn queue_pcm16(address: u64, size: u64) u64 {
    const start = @max(write_end, now_sample());
    const frames = size / 4;
    for (0..@intCast(frames)) |i| {
        const word = kernel.memory.read(address + i * 4, 4);
        const left: i16 = @bitCast(@as(u16, @truncate(word)));
        const right: i16 = @bitCast(@as(u16, @truncate(word >> 16)));
        add_frame(start + i, left, right);
    }
    write_end = start + frames;
    return write_end * TICKS_PER_SAMPLE;
}

pub fn take(frames: *usize) [*]const i16 {
    const now = now_sample();
    if (now > rendered + OUT_FRAMES) {
        const skip = @min(now - OUT_FRAMES - rendered, RING_FRAMES);
        for (0..@intCast(skip)) |i| {
            const index: usize = @intCast(((rendered + i) % RING_FRAMES) * 2);
            ring[index] = 0;
            ring[index + 1] = 0;
        }
        rendered = now - OUT_FRAMES;
    }
    const count: usize = @intCast(now - rendered);
    for (0..count) |i| {
        const index: usize = @intCast(((rendered + i) % RING_FRAMES) * 2);
        out[i * 2] = ring[index];
        out[i * 2 + 1] = ring[index + 1];
        ring[index] = 0;
        ring[index + 1] = 0;
    }
    rendered = now;
    frames.* = count;
    return &out;
}
