const builtin = @import("builtin");

const is_x86_64 = builtin.target.cpu.arch == .x86_64;

pub const a64 = if (is_x86_64)
    @import("cpu/x86_64/a64.zig")
else
    void;
