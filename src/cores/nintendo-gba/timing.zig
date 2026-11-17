const std = @import("std");

const events_maximum = 64;

pub const Callback = *const fn (*Timing, ?*anyopaque, u32) void;

pub const Event = struct {
    context: ?*anyopaque = null,
    callback: Callback,
    when: u32 = 0,
    priority: u32 = 0,
    next: ?*Event = null,
};

pub const Timing = struct {
    root: ?*Event = null,
    reroot: ?*Event = null,
    master_cycles: u32 = 0,
    relative_cycles: *i32,
    next_event: *i32,
};

pub fn clear(timing: *Timing) void {
    timing.root = null;
    timing.reroot = null;
    timing.master_cycles = 0;
}

pub fn interrupt(timing: *Timing) void {
    if (timing.root == null) {
        return;
    }

    timing.reroot = timing.root;
    timing.root = null;
}

fn get_list(timing: *Timing) *?*Event {
    if (timing.reroot != null) {
        return &timing.reroot;
    }

    return &timing.root;
}

fn get_relative_when(timing: *const Timing, event: *const Event) i32 {
    return @bitCast(event.when -% timing.master_cycles);
}

pub fn schedule(timing: *Timing, event: *Event, when: i32) void {
    const next_event = when + timing.relative_cycles.*;
    event.when = @as(u32, @bitCast(next_event)) +% timing.master_cycles;

    if (next_event < timing.next_event.*) {
        timing.next_event.* = next_event;
    }

    var previous = get_list(timing);

    for (0..events_maximum) |_| {
        const next = if (previous.*) |unwrapped| unwrapped else break;

        const next_when = get_relative_when(timing, next);
        if (next_when > next_event or (next_when == next_event and next.priority > event.priority)) {
            break;
        }

        previous = &next.next;
    }

    event.next = previous.*;
    previous.* = event;
}

pub fn schedule_absolute(timing: *Timing, event: *Event, when: i32) void {
    schedule(timing, event, when - get_current_time(timing));
}

pub fn deschedule(timing: *Timing, event: *Event) void {
    var previous = get_list(timing);

    for (0..events_maximum) |_| {
        const next = if (previous.*) |unwrapped| unwrapped else return;

        if (next == event) {
            previous.* = next.next;
            return;
        }

        previous = &next.next;
    }
}

pub fn is_scheduled(timing: *const Timing, event: *const Event) bool {
    var next = timing.root;
    if (next == null) {
        next = timing.reroot;
    }

    for (0..events_maximum) |_| {
        const current = if (next) |unwrapped| unwrapped else return false;

        if (current == event) {
            return true;
        }

        next = current.next;
    }

    return false;
}

pub fn tick(timing: *Timing, cycles: i32) i32 {
    timing.master_cycles = timing.master_cycles +% @as(u32, @bitCast(cycles));
    const master_cycles = timing.master_cycles;

    for (0..std.math.maxInt(usize)) |_| {
        const next = if (timing.root) |unwrapped| unwrapped else break;

        const next_when: i32 = @bitCast(next.when -% master_cycles);
        if (next_when > 0) {
            return next_when;
        }

        timing.root = next.next;
        next.callback(timing, next.context, @bitCast(-next_when));
    }

    if (timing.reroot != null) {
        timing.root = timing.reroot;
        timing.reroot = null;
        timing.next_event.* = get_next_event(timing);
    }

    return timing.next_event.*;
}

pub fn get_current_time(timing: *const Timing) i32 {
    return @as(i32, @bitCast(timing.master_cycles)) +% timing.relative_cycles.*;
}

pub fn get_next_event(timing: *const Timing) i32 {
    const next = if (timing.root) |unwrapped| unwrapped else return std.math.maxInt(i32);

    return get_relative_when(timing, next) - timing.relative_cycles.*;
}

pub fn get_until(timing: *const Timing, event: *const Event) i32 {
    return get_relative_when(timing, event) - timing.relative_cycles.*;
}
