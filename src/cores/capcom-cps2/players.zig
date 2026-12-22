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

const armwar: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x10 }, .{ .port = 0x20, .mask = 0x01 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x20 }, .{ .port = 0x20, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x11, .mask = 0x08 }, .{ .port = 0x11, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x02 }, .{ .port = 0x11, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x40 }, .{ .port = 0x20, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x10 }, .{ .port = 0x11, .mask = 0x20 }, .{ .port = 0x11, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const avsp: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x10 }, .{ .port = 0x20, .mask = 0x01 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x20 }, .{ .port = 0x20, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x11, .mask = 0x08 }, .{ .port = 0x11, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x02 }, .{ .port = 0x11, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x40 }, .{ .port = 0x20, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x10 }, .{ .port = 0x11, .mask = 0x20 }, .{ .port = 0x11, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const batcir: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x10 }, .{ .port = 0x20, .mask = 0x01 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x20 }, .{ .port = 0x20, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x11, .mask = 0x08 }, .{ .port = 0x11, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x02 }, .{ .port = 0x11, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x40 }, .{ .port = 0x20, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x10 }, .{ .port = 0x11, .mask = 0x20 }, .{}, .{}, .{}, .{} },
    .{ .{ .port = 0x10, .mask = 0x08 }, .{ .port = 0x10, .mask = 0x04 }, .{ .port = 0x10, .mask = 0x02 }, .{ .port = 0x10, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x80 }, .{ .port = 0x20, .mask = 0x08 }, .{ .port = 0x10, .mask = 0x10 }, .{ .port = 0x10, .mask = 0x20 }, .{}, .{}, .{}, .{} },
};

const ddsom: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x10 }, .{ .port = 0x20, .mask = 0x01 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x80 }, .{ .port = 0x1, .mask = 0x40 }, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x20 }, .{ .port = 0x20, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x80 }, .{ .port = 0x0, .mask = 0x40 }, .{}, .{} },
    .{ .{ .port = 0x11, .mask = 0x08 }, .{ .port = 0x11, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x02 }, .{ .port = 0x11, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x40 }, .{ .port = 0x20, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x10 }, .{ .port = 0x11, .mask = 0x20 }, .{ .port = 0x11, .mask = 0x80 }, .{ .port = 0x11, .mask = 0x40 }, .{}, .{} },
    .{ .{ .port = 0x10, .mask = 0x08 }, .{ .port = 0x10, .mask = 0x04 }, .{ .port = 0x10, .mask = 0x02 }, .{ .port = 0x10, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x80 }, .{ .port = 0x20, .mask = 0x08 }, .{ .port = 0x10, .mask = 0x10 }, .{ .port = 0x10, .mask = 0x20 }, .{ .port = 0x10, .mask = 0x80 }, .{ .port = 0x10, .mask = 0x40 }, .{}, .{} },
};

const ddtod: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x10 }, .{ .port = 0x20, .mask = 0x01 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x40 }, .{ .port = 0x1, .mask = 0x80 }, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x20 }, .{ .port = 0x20, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x40 }, .{ .port = 0x0, .mask = 0x80 }, .{}, .{} },
    .{ .{ .port = 0x11, .mask = 0x08 }, .{ .port = 0x11, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x02 }, .{ .port = 0x11, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x40 }, .{ .port = 0x20, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x10 }, .{ .port = 0x11, .mask = 0x20 }, .{ .port = 0x11, .mask = 0x40 }, .{ .port = 0x11, .mask = 0x80 }, .{}, .{} },
    .{ .{ .port = 0x10, .mask = 0x08 }, .{ .port = 0x10, .mask = 0x04 }, .{ .port = 0x10, .mask = 0x02 }, .{ .port = 0x10, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x80 }, .{ .port = 0x20, .mask = 0x08 }, .{ .port = 0x10, .mask = 0x10 }, .{ .port = 0x10, .mask = 0x20 }, .{ .port = 0x10, .mask = 0x40 }, .{ .port = 0x10, .mask = 0x80 }, .{}, .{} },
};

const ffightaec2: Layout = .{
    .{ .{ .port = 0x1, .mask = 0x08 }, .{ .port = 0x1, .mask = 0x04 }, .{ .port = 0x1, .mask = 0x02 }, .{ .port = 0x1, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x10 }, .{ .port = 0x20, .mask = 0x01 }, .{ .port = 0x1, .mask = 0x10 }, .{ .port = 0x1, .mask = 0x20 }, .{ .port = 0x1, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x0, .mask = 0x08 }, .{ .port = 0x0, .mask = 0x04 }, .{ .port = 0x0, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x20 }, .{ .port = 0x20, .mask = 0x02 }, .{ .port = 0x0, .mask = 0x10 }, .{ .port = 0x0, .mask = 0x20 }, .{ .port = 0x0, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{ .port = 0x11, .mask = 0x08 }, .{ .port = 0x11, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x02 }, .{ .port = 0x11, .mask = 0x01 }, .{ .port = 0x20, .mask = 0x40 }, .{ .port = 0x20, .mask = 0x04 }, .{ .port = 0x11, .mask = 0x10 }, .{ .port = 0x11, .mask = 0x20 }, .{ .port = 0x11, .mask = 0x40 }, .{}, .{}, .{} },
    .{ .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{}, .{} },
};

const sets = [_]Set{
    .{ .name = "armwar", .layout = &armwar },
    .{ .name = "armwar1d", .layout = &armwar },
    .{ .name = "armwara", .layout = &armwar },
    .{ .name = "armwarar1", .layout = &armwar },
    .{ .name = "armwarb", .layout = &armwar },
    .{ .name = "armwarr1", .layout = &armwar },
    .{ .name = "armwaru", .layout = &armwar },
    .{ .name = "armwaru1", .layout = &armwar },
    .{ .name = "avsp", .layout = &avsp },
    .{ .name = "avspa", .layout = &avsp },
    .{ .name = "avspd", .layout = &avsp },
    .{ .name = "avsph", .layout = &avsp },
    .{ .name = "avspj", .layout = &avsp },
    .{ .name = "avspu", .layout = &avsp },
    .{ .name = "batcir", .layout = &batcir },
    .{ .name = "batcira", .layout = &batcir },
    .{ .name = "batcird", .layout = &batcir },
    .{ .name = "batcirj", .layout = &batcir },
    .{ .name = "ddsom", .layout = &ddsom },
    .{ .name = "ddsom1v4", .layout = &ddsom },
    .{ .name = "ddsoma", .layout = &ddsom },
    .{ .name = "ddsomar1", .layout = &ddsom },
    .{ .name = "ddsomb", .layout = &ddsom },
    .{ .name = "ddsomcfs", .layout = &ddsom },
    .{ .name = "ddsomh", .layout = &ddsom },
    .{ .name = "ddsomj", .layout = &ddsom },
    .{ .name = "ddsomjc", .layout = &ddsom },
    .{ .name = "ddsomjr1", .layout = &ddsom },
    .{ .name = "ddsomjr2", .layout = &ddsom },
    .{ .name = "ddsomr1", .layout = &ddsom },
    .{ .name = "ddsomr2", .layout = &ddsom },
    .{ .name = "ddsomr3", .layout = &ddsom },
    .{ .name = "ddsomu", .layout = &ddsom },
    .{ .name = "ddsomud", .layout = &ddsom },
    .{ .name = "ddsomudp", .layout = &ddsom },
    .{ .name = "ddsomur1", .layout = &ddsom },
    .{ .name = "ddtod", .layout = &ddtod },
    .{ .name = "ddtoda", .layout = &ddtod },
    .{ .name = "ddtodar1", .layout = &ddtod },
    .{ .name = "ddtodd", .layout = &ddtod },
    .{ .name = "ddtoddp", .layout = &ddtod },
    .{ .name = "ddtodh", .layout = &ddtod },
    .{ .name = "ddtodhr1", .layout = &ddtod },
    .{ .name = "ddtodhr2", .layout = &ddtod },
    .{ .name = "ddtodj", .layout = &ddtod },
    .{ .name = "ddtodjr1", .layout = &ddtod },
    .{ .name = "ddtodjr2", .layout = &ddtod },
    .{ .name = "ddtodr1", .layout = &ddtod },
    .{ .name = "ddtodu", .layout = &ddtod },
    .{ .name = "ddtodur1", .layout = &ddtod },
    .{ .name = "ffightaec2", .layout = &ffightaec2 },
    .{ .name = "ffightaec2ds", .layout = &ffightaec2 },
    .{ .name = "pgear", .layout = &armwar },
    .{ .name = "pgearr1", .layout = &armwar },
};

pub fn find(name: []const u8) ?*const Set {
    for (&sets) |*set| {
        if (std.mem.eql(u8, set.name, name)) {
            return set;
        }
    }

    return null;
}
