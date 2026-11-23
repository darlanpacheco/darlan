const builtin = @import("builtin");

const is_x86_64 = builtin.target.cpu.arch == .x86_64;

pub const r4300 = if (is_x86_64)
    @import("cpu/x86_64/r4300.zig")
else
    void;
