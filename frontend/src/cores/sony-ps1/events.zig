const cdc = @import("cdc.zig");
const cpu = @import("cpu/x86_64/r3000.zig");
const dma = @import("dma.zig");
const gpu = @import("gpu.zig");
const pad = @import("pad.zig");
const sio = @import("sio.zig");
const timer = @import("timer.zig");

pub const GPU = 0;
pub const CDC = 1;
pub const TIMER = 2;
pub const DMA = 3;
pub const PAD = 4;
pub const SIO = 5;
const COUNT = 6;

pub const NEVER: i32 = 0x20000000;

var times: [COUNT]i32 = @splat(NEVER);
var running = true;
var busy = false;

pub fn reset() void {
    times = @splat(NEVER);
    running = true;
    busy = false;
    publish();
}

fn earliest() usize {
    var best: usize = 0;
    for (1..COUNT) |i| {
        if (times[i] < times[best]) {
            best = i;
        }
    }
    return best;
}

fn publish() void {
    cpu.next_event_ts = if (running) times[earliest()] else 0;
}

pub fn set(which: usize, time: i32) void {
    times[which] = time;
    if (!busy) {
        publish();
    }
}

fn update(which: usize, time: i32) i32 {
    return switch (which) {
        GPU => gpu.update(time),
        CDC => cdc.update(time),
        TIMER => timer.update(time),
        DMA => dma.update(time),
        PAD => pad.update(time),
        else => sio.update(time),
    };
}

pub fn handle(timestamp: i32) bool {
    busy = true;
    for (0..1 << 20) |_| {
        const which = earliest();
        if (timestamp < times[which]) {
            break;
        }
        times[which] = update(which, times[which]);
    }
    busy = false;
    publish();
    return running;
}

pub fn force(timestamp: i32) void {
    for (0..COUNT) |which| {
        set(which, update(which, timestamp));
    }
}

pub fn catch_up(timestamp: i32) void {
    if (timestamp >= times[earliest()]) {
        _ = handle(timestamp);
    }
}

pub fn start_frame() void {
    running = true;
    publish();
}

pub fn stop_frame() void {
    running = false;
    cpu.next_event_ts = 0;
}

pub fn rebase(timestamp: i32) void {
    for (&times) |*time| {
        time.* = time.* - timestamp;
    }
    publish();
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &times,
        &running,
        &busy,
    });
}
