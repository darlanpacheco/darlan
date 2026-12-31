const builtin = @import("builtin");

const is_x86_64 = builtin.target.cpu.arch == .x86_64;

pub const w65816 = if (is_x86_64)
    @import("cpu/x86_64/w65816.zig")
else
    void;

pub const spc700 = if (is_x86_64)
    @import("cpu/x86_64/spc700.zig")
else
    void;
