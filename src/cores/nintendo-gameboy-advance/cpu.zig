const builtin = @import("builtin");

const is_x86_64 = builtin.target.cpu.arch == .x86_64;

pub const arm7 = if (is_x86_64)
    @import("cpu/x86_64/arm7.zig")
else
    void;
