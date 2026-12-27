const events = @import("events.zig");
const irq = @import("irq.zig");

const EVENT_CYCLES = 128;

const Timer = struct {
    mode: u32 = 0,
    counter: u32 = 0,
    target: u32 = 0,
    eighths: u32 = 0,
    fired: bool = false,
    counting: i32 = 0,
};

var timers: [3]Timer = @splat(.{});
var vblank = false;
var hretrace = false;
var last: i32 = 0;

pub fn power() void {
    timers = @splat(.{});
    vblank = false;
    hretrace = false;
    last = 0;
}

pub fn reset_time() void {
    last = 0;
}

fn next_event() i32 {
    var next: u32 = 8 * EVENT_CYCLES;
    for (&timers, 0..) |*t, i| {
        if (t.mode & 0x30 == 0) {
            continue;
        }
        if (t.mode & 0x8 != 0 and t.counter == 0 and t.target == 0 and !t.fired) {
            next = 1;
            continue;
        }
        if (i != 2 and t.mode & 0x100 != 0) {
            continue;
        }
        if (t.counting <= 0 or (i == 2 and t.mode & 1 != 0)) {
            continue;
        }
        const target: u32 = if (t.mode & 0x18 != 0 and t.counter < t.target) t.target else 0x10000;
        var clocks = target - t.counter;
        if (i == 2 and t.mode & 0x200 != 0) {
            clocks = clocks * 8 - t.eighths;
        }
        next = @min(next, clocks);
    }
    return @intCast(next);
}

fn fire(i: usize) void {
    const source: u4 = @intCast(irq.TIMER_0 + i);
    timers[i].fired = true;
    irq.pulse(source);
}

fn reach_target(i: usize) bool {
    const t = &timers[i];
    var exact = false;
    t.mode = t.mode | 0x0800;
    if (t.mode & 0x008 != 0) {
        t.counter = t.counter % @max(1, t.target);
    }
    if (t.mode & 0x10 != 0 and !t.fired) {
        exact = t.counter == 0 or t.counter == t.target;
        fire(i);
    }
    return exact;
}

fn overflow(i: usize) bool {
    const t = &timers[i];
    var exact = false;
    t.mode = t.mode | 0x1000;
    t.counter = t.counter & 0xffff;
    if (t.mode & 0x20 != 0 and !t.fired) {
        exact = t.counter == 0;
        fire(i);
    }
    return exact;
}

fn advance(i: usize, amount: u32) void {
    const t = &timers[i];
    var clocks = if (t.counting <= 0) 0 else amount;
    if (i == 2) {
        t.eighths = t.eighths +% clocks;
        const whole = t.eighths >> 3;
        t.eighths = t.eighths & 7;
        if (t.mode & 0x200 != 0) {
            clocks = whole;
        }
        if (t.mode & 1 != 0) {
            clocks = 0;
        }
    }
    if (t.mode & 0x008 != 0 and t.target == 0 and t.counter == 0) {
        _ = reach_target(i);
        return;
    }
    if (clocks == 0) {
        return;
    }
    const before = t.counter;
    var exact = false;
    t.counter = t.counter +% clocks;
    if (t.mode & 0x40 != 0) {
        t.fired = false;
    }
    if ((before < t.target and t.counter >= t.target) or t.counter >= t.target + 0x10000) {
        exact = reach_target(i);
    }
    if (t.counter >= 0x10000) {
        const wrapped = overflow(i);
        exact = exact or wrapped;
    }
    if (t.mode & 0x40 != 0 and !exact) {
        t.fired = false;
    }
}

fn restart(i: usize) void {
    timers[i].counter = 0;
    if (timers[i].target == 0) {
        _ = reach_target(i);
    }
}

pub fn set_vblank(status: bool) void {
    const t = &timers[1];
    switch (t.mode & 0x7) {
        0x1 => t.counting = @intFromBool(!status),
        0x3 => if (vblank and !status) {
            restart(1);
        },
        0x5 => {
            t.counting = @intFromBool(status);
            if (vblank and !status) {
                restart(1);
            }
        },
        0x7 => {
            if (t.counting == -1) {
                if (!vblank and status) {
                    t.counting = 0;
                }
            } else if (t.counting == 0) {
                if (vblank and !status) {
                    t.counting = 1;
                }
            }
        },
        else => {},
    }
    vblank = status;
}

pub fn set_hretrace(status: bool) void {
    if (hretrace and !status and timers[0].mode & 0x7 == 0x3) {
        restart(0);
    }
    hretrace = status;
}

pub fn dot_clock_active() bool {
    return timers[0].mode & 0x100 != 0;
}

pub fn add_dot_clocks(count: u32) void {
    if (timers[0].mode & 0x100 != 0) {
        advance(0, count);
    }
}

pub fn clock_hretrace() void {
    if (timers[1].mode & 0x100 != 0) {
        advance(1, 1);
    }
}

pub fn update(timestamp: i32) i32 {
    const clocks: u32 = @intCast(timestamp - last);
    for (0..3) |i| {
        if (timers[i].mode & 0x100 == 0) {
            advance(i, clocks);
        }
    }
    last = timestamp;
    return timestamp + next_event();
}

fn start_counting(i: usize) void {
    timers[i].counting = 1;
    if (i != 1) {
        return;
    }
    switch (timers[i].mode & 0x07) {
        0x1 => timers[i].counting = @intFromBool(!vblank),
        0x5 => timers[i].counting = @intFromBool(vblank),
        0x7 => timers[i].counting = -1,
        else => {},
    }
}

pub fn write(timestamp: i32, address: u32, value: u32) void {
    const which = (address >> 4) & 0x3;
    _ = update(timestamp);
    const data = (value << @intCast((address & 3) * 8)) & 0xffff;
    if (which >= 3) {
        return;
    }
    const t = &timers[which];
    switch (address & 0xc) {
        0x0 => {
            t.fired = false;
            t.counter = data;
        },
        0x4 => {
            t.mode = (data & 0x3ff) | (t.mode & 0x1c00);
            t.fired = false;
            t.counter = 0;
            start_counting(which);
        },
        0x8 => t.target = data,
        else => {},
    }
    if (t.counter == t.target) {
        _ = reach_target(which);
    }
    events.set(events.TIMER, timestamp + next_event());
}

pub fn read(timestamp: i32, address: u32) u32 {
    const which = (address >> 4) & 0x3;
    if (which >= 3) {
        return 0;
    }
    _ = update(timestamp);
    const t = &timers[which];
    var value: u32 = 0;
    switch (address & 0xc) {
        0x0 => value = t.counter,
        0x4 => {
            value = t.mode;
            t.mode = t.mode & ~@as(u32, 0x1000);
            if (t.counter != t.target) {
                t.mode = t.mode & ~@as(u32, 0x0800);
            }
        },
        0x8 => value = t.target,
        else => {},
    }
    return (value & 0xffff) >> @intCast((address & 3) * 8);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &timers,
        &vblank,
        &hretrace,
        &last,
    });
}
