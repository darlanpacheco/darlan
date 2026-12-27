const cpu = @import("cpu/x86_64/r3000.zig");

pub const VBLANK: u4 = 0;
pub const GPU: u4 = 1;
pub const CD: u4 = 2;
pub const DMA: u4 = 3;
pub const TIMER_0: u4 = 4;
pub const SIO: u4 = 7;
pub const SERIAL: u4 = 8;
pub const SPU: u4 = 9;

var asserted: u32 = 0;
var mask: u32 = 0;
var status: u32 = 0;

fn signal() void {
    cpu.assert_irq(0, status & mask != 0);
}

pub fn power() void {
    asserted = 0;
    status = 0;
    mask = 0;
    signal();
}

pub fn set(which: u4, level: bool) void {
    const old = asserted;
    const bit = @as(u32, 1) << which;
    asserted = asserted & ~bit;
    if (level) {
        asserted = asserted | bit;
        status = status | ((old ^ asserted) & asserted);
    }
    signal();
}

pub fn pulse(which: u4) void {
    set(which, true);
    set(which, false);
}

pub fn write(address: u32, value: u32) void {
    const shifted = value << @intCast((address & 3) * 8);
    if (address & 4 != 0) {
        mask = shifted & 0xffff;
    } else {
        status = status & shifted;
    }
    signal();
}

pub fn read(address: u32) u32 {
    const value = if (address & 4 != 0) mask else status;
    return (value | 0x1f800000) >> @intCast((address & 3) * 8);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &asserted,
        &mask,
        &status,
    });
}
