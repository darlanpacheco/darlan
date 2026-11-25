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

var pads: [2]Pad = @splat(.{});
var pending: [2]u16 = @splat(0);
var wrio: u8 = 0xFF;
var joy_ls: bool = false;
var joy_auto_read: [8]u8 = @splat(0);

pub fn set_buttons(port: usize, buttons: u16) void {
    pending[port] = buttons;
}

pub fn update_physical_state() void {
    pads[0].update(pending[0]);
    pads[1].update(pending[1]);
}

fn read_joy_auto_read(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    return joy_auto_read[address & 7];
}

fn read_4016(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_XSLOW;
    return (cpum.mdr & 0xFC) | pads[0].read();
}

fn write_4016(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_XSLOW;
    joy_ls = (value & 1) != 0;
    pads[0].set_latch(joy_ls);
    pads[1].set_latch(joy_ls);
}

fn read_4017(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_XSLOW;
    return (cpum.mdr & 0xE0) | 0x1C | pads[1].read();
}

fn write_wrio(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    wrio = value;
}

pub fn auto_read() void {
    for (0..2) |port| {
        pads[port].set_latch(true);
        pads[port].set_latch(false);
        var first: u32 = 0;
        var second: u32 = 0;
        for (0..16) |_| {
            const value = pads[port].read();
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
    pads[0].set_latch(joy_ls);
    pads[1].set_latch(joy_ls);
    joy_auto_read = @splat(0);
    if (powering_up) {
        wrio = 0xFF;
        pads[0].power();
        pads[1].power();
    }
}
