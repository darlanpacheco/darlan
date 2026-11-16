const std = @import("std");
const frontend = @import("frontend");

pub fn main(init: std.process.Init.Minimal) void {
    frontend.runtime.main(init.args);
}
