const api = @import("platform");

pub const runtime = @import("./modules/runtime.zig");
pub const core = @import("./modules/core.zig");
pub const options = @import("./modules/options.zig");
pub const reader = @import("./modules/reader.zig");

pub const print = api.global.print;
