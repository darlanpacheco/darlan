const std = @import("std");

pub const Line = struct {
    port: u16 = 0,
    mask: u8 = 0,
};

pub const Dip = struct {
    players: u32 = 0,
    index: usize = 0,
    mask: u8 = 0,
    value: u8 = 0,
};

pub const PLAYERS: usize = 4;
pub const BUTTONS: usize = 12;

pub const Layout = [PLAYERS][BUTTONS]Line;

pub const Set = struct {
    name: []const u8,
    layout: *const Layout,
    dips: []const Dip = &.{},
};

const captcomm: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x177, .mask = 0x08 }, .{ .port = 0x177, .mask = 0x04 }, .{ .port = 0x177, .mask = 0x02 }, .{ .port = 0x177, .mask = 0x01 }, .{ .port = 0x177, .mask = 0x40 }, .{ .port = 0x177, .mask = 0x80 }, .{ .port = 0x177, .mask = 0x10 }, .{ .port = 0x177, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x179, .mask = 0x08 }, .{ .port = 0x179, .mask = 0x04 }, .{ .port = 0x179, .mask = 0x02 }, .{ .port = 0x179, .mask = 0x01 }, .{ .port = 0x179, .mask = 0x40 }, .{ .port = 0x179, .mask = 0x80 }, .{ .port = 0x179, .mask = 0x10 }, .{ .port = 0x179, .mask = 0x20 }, .{}, .{}, .{}, .{} },
};

const dino: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0xc001, .mask = 0x08 }, .{ .port = 0xc001, .mask = 0x04 }, .{ .port = 0xc001, .mask = 0x02 }, .{ .port = 0xc001, .mask = 0x01 }, .{ .port = 0xc001, .mask = 0x40 }, .{ .port = 0xc001, .mask = 0x80 }, .{ .port = 0xc001, .mask = 0x10 }, .{ .port = 0xc001, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const knights: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x177, .mask = 0x08 }, .{ .port = 0x177, .mask = 0x04 }, .{ .port = 0x177, .mask = 0x02 }, .{ .port = 0x177, .mask = 0x01 }, .{ .port = 0x177, .mask = 0x40 }, .{ .port = 0x177, .mask = 0x80 }, .{ .port = 0x177, .mask = 0x10 }, .{ .port = 0x177, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const kod: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x177, .mask = 0x08 }, .{ .port = 0x177, .mask = 0x04 }, .{ .port = 0x177, .mask = 0x02 }, .{ .port = 0x177, .mask = 0x01 }, .{ .port = 0x177, .mask = 0x40 }, .{ .port = 0x177, .mask = 0x80 }, .{ .port = 0x177, .mask = 0x10 }, .{ .port = 0x177, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const mbombrd: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x40 }, .{ .port = 0x1, .mask = 0x10 }, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x40 }, .{ .port = 0x0, .mask = 0x10 }, .{}, .{}, .{} },
    .{ .{ .port = 0xc001, .mask = 0x08 }, .{ .port = 0xc001, .mask = 0x04 }, .{ .port = 0xc001, .mask = 0x02 }, .{ .port = 0xc001, .mask = 0x01 }, .{ .port = 0xc001, .mask = 0x40 }, .{ .port = 0xc001, .mask = 0x80 }, .{ .port = 0xc001, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x80 }, .{ .port = 0xc001, .mask = 0x10 }, .{}, .{}, .{} },
    .{ .{ .port = 0xc003, .mask = 0x08 }, .{ .port = 0xc003, .mask = 0x04 }, .{ .port = 0xc003, .mask = 0x02 }, .{ .port = 0xc003, .mask = 0x01 }, .{ .port = 0xc003, .mask = 0x40 }, .{ .port = 0xc003, .mask = 0x80 }, .{ .port = 0xc003, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x80 }, .{ .port = 0xc003, .mask = 0x10 }, .{}, .{}, .{} },
};

const mercs: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x177, .mask = 0x08 }, .{ .port = 0x177, .mask = 0x04 }, .{ .port = 0x177, .mask = 0x02 }, .{ .port = 0x177, .mask = 0x01 }, .{ .port = 0x177, .mask = 0x40 }, .{ .port = 0x177, .mask = 0x80 }, .{ .port = 0x177, .mask = 0x10 }, .{ .port = 0x177, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const slammast: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0xc001, .mask = 0x08 }, .{ .port = 0xc001, .mask = 0x04 }, .{ .port = 0xc001, .mask = 0x02 }, .{ .port = 0xc001, .mask = 0x01 }, .{ .port = 0xc001, .mask = 0x40 }, .{ .port = 0xc001, .mask = 0x80 }, .{ .port = 0xc001, .mask = 0x10 }, .{ .port = 0xc001, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x80 }, .{}, .{}, .{} },
    .{ .{ .port = 0xc003, .mask = 0x08 }, .{ .port = 0xc003, .mask = 0x04 }, .{ .port = 0xc003, .mask = 0x02 }, .{ .port = 0xc003, .mask = 0x01 }, .{ .port = 0xc003, .mask = 0x40 }, .{ .port = 0xc003, .mask = 0x80 }, .{ .port = 0xc003, .mask = 0x10 }, .{ .port = 0xc003, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x80 }, .{}, .{}, .{} },
};

const wof: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x18, .mask = 0x02 }, .{ .port = 0x18, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0xc001, .mask = 0x08 }, .{ .port = 0xc001, .mask = 0x04 }, .{ .port = 0xc001, .mask = 0x02 }, .{ .port = 0xc001, .mask = 0x01 }, .{ .port = 0xc001, .mask = 0x40 }, .{ .port = 0xc001, .mask = 0x80 }, .{ .port = 0xc001, .mask = 0x10 }, .{ .port = 0xc001, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const sets = [_]Set{
    .{ .name = "captcomm", .layout = &captcomm, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0xc0, .value = 0x40 }, .{ .players = 4, .index = 1, .mask = 0xc0, .value = 0xc0 } } },
    .{ .name = "captcommj", .layout = &captcomm, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0xc0, .value = 0x40 }, .{ .players = 4, .index = 1, .mask = 0xc0, .value = 0xc0 } } },
    .{ .name = "captcommjr1", .layout = &captcomm, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0xc0, .value = 0x40 }, .{ .players = 4, .index = 1, .mask = 0xc0, .value = 0xc0 } } },
    .{ .name = "captcommr1", .layout = &captcomm, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0xc0, .value = 0x40 }, .{ .players = 4, .index = 1, .mask = 0xc0, .value = 0xc0 } } },
    .{ .name = "captcommu", .layout = &captcomm, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0xc0, .value = 0x40 }, .{ .players = 4, .index = 1, .mask = 0xc0, .value = 0xc0 } } },
    .{ .name = "dino", .layout = &dino },
    .{ .name = "dinoa", .layout = &dino },
    .{ .name = "dinoj", .layout = &dino },
    .{ .name = "dinou", .layout = &dino },
    .{ .name = "knights", .layout = &knights, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x80, .value = 0x00 } } },
    .{ .name = "knightsj", .layout = &knights, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x80, .value = 0x00 } } },
    .{ .name = "knightsja", .layout = &knights, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x80, .value = 0x00 } } },
    .{ .name = "knightsu", .layout = &knights, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x80, .value = 0x00 } } },
    .{ .name = "kod", .layout = &kod, .dips = &.{ .{ .players = 3, .index = 0, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "kodj", .layout = &kod, .dips = &.{ .{ .players = 3, .index = 0, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "kodja", .layout = &kod, .dips = &.{ .{ .players = 3, .index = 0, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "kodr1", .layout = &kod, .dips = &.{ .{ .players = 3, .index = 0, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "kodr2", .layout = &kod, .dips = &.{ .{ .players = 3, .index = 0, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "kodu", .layout = &kod, .dips = &.{ .{ .players = 3, .index = 0, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "mbomberj", .layout = &slammast },
    .{ .name = "mbombrd", .layout = &mbombrd },
    .{ .name = "mbombrdj", .layout = &mbombrd },
    .{ .name = "mercs", .layout = &mercs, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "mercsj", .layout = &mercs, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "mercsu", .layout = &mercs, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "mercsur1", .layout = &mercs, .dips = &.{ .{ .players = 3, .index = 1, .mask = 0x10, .value = 0x00 } } },
    .{ .name = "slammast", .layout = &slammast },
    .{ .name = "slammastu", .layout = &slammast },
    .{ .name = "wof", .layout = &wof },
    .{ .name = "wofa", .layout = &wof },
    .{ .name = "wofj", .layout = &wof },
    .{ .name = "wofr1", .layout = &wof },
    .{ .name = "wofu", .layout = &wof },
};

pub fn find(name: []const u8) ?*const Set {
    for (&sets) |*set| {
        if (std.mem.eql(u8, set.name, name)) {
            return set;
        }
    }

    return null;
}
