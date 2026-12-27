const events = @import("events.zig");

var data: u32 = 0;
var mode: u32 = 0;
var control: u32 = 0;
var baud: u32 = 0;

pub fn power() void {
    data = 0;
    mode = 0;
    control = 0;
    baud = 0;
}

pub fn update(timestamp: i32) i32 {
    return timestamp + events.NEVER;
}

pub fn read(address: u32) u32 {
    const value = switch (address & 0xe) {
        0x0 => data >> @intCast((address & 2) * 8),
        0x8 => mode,
        0xa => control,
        0xe => baud,
        else => 0,
    };
    return value >> @intCast((address & 1) * 8);
}

pub fn write(address: u32, value: u32) void {
    var shifted = value << @intCast((address & 1) * 8);
    switch (address & 0xe) {
        0x0 => {
            shifted = shifted << @intCast((address & 2) * 8);
            data = shifted;
        },
        0x8 => mode = shifted,
        0xa => control = shifted,
        0xe => baud = shifted,
        else => {},
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &data,
        &mode,
        &control,
        &baud,
    });
}
