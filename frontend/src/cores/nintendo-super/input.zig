const bus = @import("bus.zig");

const cpum = &bus.cpum;

const Pad = struct {
    buttons: u16 = 0,
    latched: u32 = 0xFFFFFFFF,
    pls: bool = false,

    fn read(self: *Pad) u8 {
        const result: u8 = @truncate(self.latched & 1);
        if (!self.pls) {
            self.latched = @bitCast(@as(i32, @bitCast(self.latched)) >> 1);
        }
        return result;
    }

    fn set_latch(self: *Pad, state: bool) void {
        if (self.pls and !state) {
            self.latched = @as(u32, self.buttons) | 0xFFFF0000;
        }
        self.pls = state;
    }

    fn update(self: *Pad, buttons: u16) void {
        self.buttons = buttons;
        if (self.pls) {
            self.latched = @as(u32, buttons) | 0xFFFF0000;
        }
    }

    fn power(self: *Pad) void {
        self.latched = 0xFFFFFFFF;
    }
};

const Tap = struct {
    enabled: bool = false,
    pls: bool = false,
    first: usize = 0,
};

pub const PLAYERS: usize = 8;

var pads: [PLAYERS]Pad = @splat(.{});
var pending: [PLAYERS]u16 = @splat(0);
var taps: [2]Tap = .{ .{ .first = 0 }, .{ .first = 1 } };
var wrio: u8 = 0xFF;
var joy_ls: bool = false;
var joy_auto_read: [8]u8 = @splat(0);

pub fn set_buttons(port: usize, buttons: u16) void {
    pending[port] = buttons;
}

pub fn set_players(count: u32) void {
    const enabled = [2]bool{ count > 5, count > 2 };
    var vport: usize = 0;
    for (&taps, enabled) |*tap, state| {
        const changed = tap.enabled != state;
        tap.enabled = state;
        tap.first = vport;
        vport = vport + @as(usize, if (state) 4 else 1);
        if (changed) {
            tap.pls = joy_ls;
        }
    }
}

fn set_port_latch(port: usize, state: bool) void {
    const tap = &taps[port];
    if (tap.enabled) {
        for (tap.first..tap.first + 4) |index| {
            pads[index].set_latch(state);
        }
        tap.pls = state;
        return;
    }
    pads[tap.first].set_latch(state);
}

fn read_port(port: usize) u8 {
    const tap = &taps[port];
    if (!tap.enabled) {
        return pads[tap.first].read();
    }
    const iob = wrio & (@as(u8, 0x40) << @intCast(port)) != 0;
    const pair = tap.first + @as(usize, if (iob) 0 else 2);
    const low = pads[pair].read() & 1;
    const high = pads[pair + 1].read() & 1;
    if (tap.pls) {
        return 0x2;
    }
    return low | (high << 1);
}

pub fn update_physical_state() void {
    for (&pads, pending) |*pad, buttons| {
        pad.update(buttons);
    }
}

fn read_joy_auto_read(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    return joy_auto_read[address & 7];
}

fn read_4016(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_XSLOW;
    return (cpum.mdr & 0xFC) | read_port(0);
}

fn write_4016(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_XSLOW;
    joy_ls = (value & 1) != 0;
    set_port_latch(0, joy_ls);
    set_port_latch(1, joy_ls);
}

fn read_4017(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_XSLOW;
    return (cpum.mdr & 0xE0) | 0x1C | read_port(1);
}

fn write_wrio(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    wrio = value;
}

pub fn auto_read() void {
    for (0..2) |port| {
        set_port_latch(port, true);
        set_port_latch(port, false);
        var first: u32 = 0;
        var second: u32 = 0;
        for (0..16) |_| {
            const value = read_port(port);
            first = (first << 1) | (value & 1);
            second = (second << 1) | ((value >> 1) & 1);
        }
        joy_auto_read[port * 2] = @truncate(first);
        joy_auto_read[port * 2 + 1] = @truncate(first >> 8);
        joy_auto_read[port * 2 + 4] = @truncate(second);
        joy_auto_read[port * 2 + 5] = @truncate(second >> 8);
    }
    joy_ls = false;
}

pub fn init() void {
    for (0..256) |bank| {
        if (bank <= 0x3F or (bank >= 0x80 and bank <= 0xBF)) {
            const base: u32 = @intCast(bank << 16);
            bus.set_a_handler(base | 0x4016, &read_4016, &write_4016);
            bus.set_a_handler(base | 0x4017, &read_4017, &bus.ob_write_xslow);
            bus.set_a_handler(base | 0x4201, &bus.ob_read_fast, &write_wrio);
            bus.set_a_handlers(base | 0x4218, base | 0x421F, &read_joy_auto_read, &bus.ob_write_fast);
        }
    }
}

pub fn reset(powering_up: bool) void {
    joy_ls = false;
    set_port_latch(0, joy_ls);
    set_port_latch(1, joy_ls);
    joy_auto_read = @splat(0);
    if (powering_up) {
        wrio = 0xFF;
        for (&pads) |*pad| {
            pad.power();
        }
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &pads,
        &pending,
        &taps,
        &wrio,
        &joy_ls,
        &joy_auto_read,
    });
}
