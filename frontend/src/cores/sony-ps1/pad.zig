const events = @import("events.zig");
const irq = @import("irq.zig");
const card = @import("card.zig");
const Controller = @import("controller.zig").Controller;
const Multitap = @import("multitap.zig").Multitap;

const scale_shift = [4]u5{ 0, 0, 4, 6 };

pub const PLAYERS = 8;

pub var controllers: [PLAYERS]Controller = .{ .{ .connected = true }, .{}, .{}, .{}, .{}, .{}, .{}, .{} };

var taps: [2]Multitap = .{ .{ .pads = controllers[0..4], .has_card = true }, .{ .pads = controllers[4..8] } };
var tap_enabled: [2]bool = .{ false, false };

pub fn set_players(count: u32) void {
    const enabled = [2]bool{ count > 2, count > 5 };
    for (&tap_enabled, enabled, &taps) |*current, wanted, *tap| {
        if (current.* != wanted) {
            current.* = wanted;
            tap.power();
        }
    }
    for (&controllers, 0..) |*controller, index| {
        const connected = index == 0 or index < count;
        if (connected != controller.connected) {
            controller.* = .{ .connected = connected };
        }
    }
}

fn second_port() *Controller {
    if (tap_enabled[0]) {
        return &controllers[4];
    }
    return &controllers[1];
}

fn clock_port(port: u32, line: u32) u32 {
    if (tap_enabled[port]) {
        const result = taps[port].clock(line, &delays[port]);
        if (port == 0) {
            delays[2] = 0;
        }
        return result;
    }
    if (port == 0) {
        return controllers[0].clock(line, &delays[0]) & card.clock(line, &delays[2]);
    }
    return second_port().clock(line, &delays[1]);
}

var mode: u32 = 0;
var control: u32 = 0;
var baud: u32 = 0;
var clock_divider: i32 = 0;
var receive_pending = false;
var transmit_pending = false;
var receiving = false;
var transmitting = false;
var receive_available = false;
var receive_buffer: u32 = 0;
var transmit_buffer: u32 = 0;
var receive_bit: u32 = 0;
var transmit_bit: u32 = 0;
var interrupt = false;
var delays: [3]i32 = @splat(0);
var active_until: [3]i32 = @splat(-1);
var last_timestamp: i32 = 0;

pub fn power() void {
    for (&controllers) |*controller| {
        controller.power();
    }
    for (&taps) |*tap| {
        tap.power();
    }
    card.power();
    mode = 0;
    control = 0;
    baud = 0;
    clock_divider = 0;
    receive_pending = false;
    transmit_pending = false;
    receiving = false;
    transmitting = false;
    receive_available = false;
    receive_buffer = 0;
    transmit_buffer = 0;
    receive_bit = 0;
    transmit_bit = 0;
    interrupt = false;
    delays = @splat(0);
    active_until = @splat(-1);
    last_timestamp = 0;
}

pub fn reset_time() void {
    for (&active_until) |*time| {
        if (time.* >= 0) {
            time.* = time.* - last_timestamp;
        }
    }
    last_timestamp = 0;
}

fn next_event(timestamp: i32) i32 {
    var next: i32 = events.NEVER;
    if (clock_divider > 0) {
        next = @min(next, clock_divider);
    }
    for (delays) |delay| {
        if (delay > 0) {
            next = @min(next, delay);
        }
    }
    return timestamp + next;
}

fn period() i32 {
    const value = (baud << scale_shift[mode & 0x3]) & ~@as(u32, 1);
    return @intCast(@max(0x20, value));
}

fn check_start() void {
    if ((receive_pending and control & 0x4 != 0) or (transmit_pending and control & 0x1 != 0)) {
        if (receive_pending) {
            receive_pending = false;
            receiving = true;
            receive_available = false;
            receive_buffer = 0;
            receive_bit = 0;
        }
        if (transmit_pending) {
            transmit_pending = false;
            transmitting = true;
            transmit_bit = 0;
        }
        clock_divider = period();
    }
    if (control & 0x5 == 0) {
        receiving = false;
        transmitting = false;
    }
    if (!receiving and !transmitting) {
        clock_divider = 0;
    }
}

fn raise() void {
    interrupt = true;
    irq.set(irq.SIO, true);
}

fn exchange() bool {
    var line: u32 = 0;
    var finished = false;
    if (transmitting) {
        line = (transmit_buffer >> @intCast(transmit_bit)) & 1;
        transmit_bit = (transmit_bit + 1) & 0x7;
        if (transmit_bit == 0) {
            finished = true;
            transmitting = false;
            if (control & 0x400 != 0) {
                raise();
            }
        }
    }
    const port: u32 = (control >> 13) & 1;
    const result = clock_port(port, line);
    delays[port ^ 1] = 0;
    if (port != 0) {
        delays[2] = 0;
    }
    if (receiving) {
        receive_buffer = (receive_buffer & ~(@as(u32, 1) << @intCast(receive_bit))) | (result << @intCast(receive_bit));
        receive_bit = (receive_bit + 1) & 0x7;
        if (receive_bit == 0) {
            finished = true;
            receiving = false;
            receive_available = true;
            if (control & 0x800 != 0) {
                raise();
            }
        }
    }
    return finished;
}

pub fn update(timestamp: i32) i32 {
    const clocks = timestamp - last_timestamp;
    var check = false;
    for (&delays, &active_until) |*delay, *until| {
        if (delay.* > 0) {
            delay.* = delay.* - clocks;
            if (delay.* <= 0) {
                until.* = timestamp + 32 + delay.*;
                if (control & 0x1000 != 0) {
                    raise();
                }
            }
        }
    }
    if (clock_divider > 0) {
        clock_divider = clock_divider - clocks;
        for (0..4096) |_| {
            if (clock_divider > 0 or (!receiving and !transmitting)) {
                break;
            }
            if (exchange()) {
                check = true;
            }
            clock_divider = clock_divider + period();
        }
    }
    last_timestamp = timestamp;
    if (check) {
        check_start();
    }
    return next_event(timestamp);
}

fn select_devices() void {
    const enabled = control & 0x2 != 0;
    const second = control & 0x2000 != 0;
    if (tap_enabled[0]) {
        taps[0].select(enabled and !second);
    } else {
        controllers[0].select(enabled and !second);
        card.select(enabled and !second);
    }
    if (tap_enabled[1]) {
        taps[1].select(enabled and second);
    } else {
        second_port().select(enabled and second);
    }
    if (!(enabled and !second)) {
        delays[0] = 0;
        delays[2] = 0;
        active_until[0] = -1;
        active_until[2] = -1;
    }
    if (!(enabled and second)) {
        delays[1] = 0;
        active_until[1] = -1;
    }
}

fn reset_port() void {
    clock_divider = 0;
    receive_pending = false;
    transmit_pending = false;
    receiving = false;
    transmitting = false;
    receive_available = false;
    transmit_buffer = 0;
    receive_buffer = 0;
    receive_bit = 0;
    transmit_bit = 0;
    mode = 0;
    control = 0;
    baud = 0;
}

pub fn write(timestamp: i32, address: u32, value: u32) void {
    var shifted = value << @intCast((address & 1) * 8);
    _ = update(timestamp);
    switch (address & 0xe) {
        0x0, 0x2 => {
            shifted = shifted << @intCast((address & 2) * 8);
            transmit_buffer = shifted;
            transmit_pending = true;
            transmitting = false;
        },
        0x8 => mode = shifted & 0x013f,
        0xa => {
            control = shifted & 0x3f2f;
            if (shifted & 0x50 != 0) {
                interrupt = false;
                irq.set(irq.SIO, false);
            }
            if (shifted & 0x40 != 0) {
                reset_port();
            }
            select_devices();
        },
        0xe => baud = shifted & 0xffff,
        else => {},
    }
    check_start();
    events.set(events.PAD, next_event(timestamp));
}

pub fn read(timestamp: i32, address: u32) u32 {
    var value: u32 = 0;
    _ = update(timestamp);
    switch (address & 0xe) {
        0x0, 0x2 => {
            value = (receive_buffer & 0xff) * 0x01010101;
            receive_available = false;
            receive_pending = true;
            receiving = false;
            check_start();
            events.set(events.PAD, next_event(timestamp));
            value = value >> @intCast((address & 2) * 8);
        },
        0x4 => {
            if (!transmit_pending and !transmitting) {
                value = value | 0x1;
            }
            if (receive_available) {
                value = value | 0x2;
            }
            if (timestamp < active_until[0] or timestamp < active_until[1] or timestamp < active_until[2]) {
                value = value | 0x80;
            }
            if (interrupt) {
                value = value | 0x200;
            }
        },
        0x8 => value = mode,
        0xa => value = control,
        0xe => value = baud,
        else => {},
    }
    return value >> @intCast((address & 1) * 8);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &controllers,
        &tap_enabled,
        &mode,
        &control,
        &baud,
        &clock_divider,
        &receive_pending,
        &transmit_pending,
        &receiving,
        &transmitting,
        &receive_available,
        &receive_buffer,
        &transmit_buffer,
        &receive_bit,
        &transmit_bit,
        &interrupt,
        &delays,
        &active_until,
        &last_timestamp,
    });
}

// the multitaps point at their four controllers, which does not change
pub fn serialize_taps(stream: *Snapshot.Stream) void {
    for (&taps) |*tap| {
        stream.fields_except(tap, &.{"pads"});
    }
}
