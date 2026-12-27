const cart = @import("cart.zig");
const counters = @import("counters.zig");
const discrete = @import("discrete.zig");
const konami = @import("konami.zig");
const mmc1 = @import("mmc1.zig");
const mmc3 = @import("mmc3.zig");
const mmc5 = @import("mmc5.zig");

pub const Family = enum { discrete, mmc1, mmc3, mmc5, konami, counters };

pub var family: Family = .discrete;

pub fn family_of(mapper: u16) ?Family {
    return switch (mapper) {
        0, 2, 3, 7, 8, 11, 13, 15, 30, 34, 38, 41, 46, 51, 66, 70, 71, 72, 76, 77, 78, 79, 86, 87, 88, 89 => .discrete,
        92, 93, 94, 95, 96, 97, 99, 101, 107, 112, 113, 133, 134, 135, 140, 144, 150, 151, 152, 154, 156 => .discrete,
        180, 184, 185, 193, 206, 228, 232, 234, 240, 241, 242, 243, 244, 246 => .discrete,
        1, 9, 10, 105, 155 => .mmc1,
        4, 12, 37, 44, 45, 47, 49, 52, 74, 115, 116, 118, 119, 215, 217, 245, 249, 250 => .mmc3,
        5 => .mmc5,
        21, 22, 23, 24, 25, 26, 73, 75, 85 => .konami,
        6, 16, 17, 18, 19, 32, 33, 40, 42, 48, 64, 65, 67, 68, 69, 80, 82, 90, 114, 117, 153, 158, 159 => .counters,
        160, 163, 182, 187, 189, 190, 207, 208, 209, 210, 222, 248 => .counters,
        else => null,
    };
}

pub fn power() void {
    switch (family) {
        .discrete => discrete.power(),
        .mmc1 => mmc1.power(),
        .mmc3 => mmc3.power(),
        .mmc5 => mmc5.power(),
        .konami => konami.power(),
        .counters => counters.power(),
    }
}

pub fn write(addr: u16, value: u8) bool {
    return switch (family) {
        .discrete => discrete.write(addr, value),
        .mmc1 => mmc1.write(addr, value),
        .mmc3 => mmc3.write(addr, value),
        .mmc5 => mmc5.write(addr, value),
        .konami => konami.write(addr, value),
        .counters => counters.write(addr, value),
    };
}

pub fn read(addr: u16) ?u8 {
    return switch (family) {
        .discrete => discrete.read(addr),
        .mmc1 => mmc1.read(addr),
        .mmc5 => mmc5.read(addr),
        .counters => counters.read(addr),
        .mmc3, .konami => null,
    };
}

pub fn clock(cycles: u32) void {
    switch (family) {
        .mmc1 => mmc1.clock(cycles),
        .konami => konami.clock(cycles),
        .counters => counters.clock(cycles),
        else => {},
    }
}

pub fn hblank() void {
    switch (family) {
        .mmc3 => mmc3.hblank(),
        .counters => counters.hblank(),
        else => {},
    }
}

pub fn hblank_late() void {
    if (family == .counters) {
        counters.hblank_late();
    }
}

pub fn ppu_fetch(addr: u32) void {
    switch (family) {
        .discrete => discrete.ppu_fetch(addr),
        .mmc1 => mmc1.ppu_fetch(addr),
        .mmc3 => mmc3.ppu_fetch(addr),
        .counters => counters.ppu_fetch(addr),
        else => {},
    }
}

pub fn choose(mapper: u16) bool {
    const found = family_of(mapper);
    if (found) |value| {
        family = value;
        cart.mapper = mapper;
        return true;
    }
    return false;
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &family,
    });
}
